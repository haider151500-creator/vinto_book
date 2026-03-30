import 'dart:typed_data';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:path_provider/path_provider.dart';
import 'root_shell.dart';
import '../services/offline_cache.dart'; // ✅ استيراد OfflineCache

class ProfileSetupScreen extends StatefulWidget {
  const ProfileSetupScreen({super.key});

  @override
  State<ProfileSetupScreen> createState() => _ProfileSetupScreenState();
}

class _ProfileSetupScreenState extends State<ProfileSetupScreen> {
  final _formKey = GlobalKey<FormState>();

  // الحقول الموجودة مسبقاً
  final _nameCtrl = TextEditingController();
  final _bioCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  String? _gender;

  // الحقول الجديدة (إجباري)
  final _emailCtrl = TextEditingController();
  final _passCtrl  = TextEditingController();

  // الصورة من الكاميرا/الاستوديو
  final ImagePicker _picker = ImagePicker();
  XFile? _pickedFile; // للعرض والرفع

  bool _busy = false;
  String? _error;
  
  // ✅ متغير لتتبع حالة الاتصال
  bool _hasConnection = true;

  @override
  void initState() {
    super.initState();
    _checkConnectionAndLoadData();
  }

  // ✅ التحقق من الاتصال وتحميل البيانات المحفوظة
  Future<void> _checkConnectionAndLoadData() async {
    try {
      // تحقق من الاتصال بالإنترنت
      final response = await Supabase.instance.client.from('profiles')
          .select('count')
          .limit(1)
          .maybeSingle()
          .timeout(const Duration(seconds: 3));
      
      setState(() {
        _hasConnection = true;
      });
      
      // تحميل البيانات المحفوظة محلياً
      await _loadLocalProfile();
      
    } catch (e) {
      // لا يوجد اتصال
      setState(() {
        _hasConnection = false;
      });
      
      // في وضع Offline، استخدم البيانات المحلية
      await _loadLocalProfile();
    }
    
    // تعبئة البريد الحالي إن وجد
    final u = Supabase.instance.client.auth.currentUser;
    if (u != null && _emailCtrl.text.isEmpty) {
      _emailCtrl.text = u.email ?? '';
    }
  }

  // ✅ تحميل البيانات من التخزين المحلي
  Future<void> _loadLocalProfile() async {
    try {
      final uid = Supabase.instance.client.auth.currentUser?.id;
      if (uid == null) return;
      
      final profile = await OfflineCache.I.getProfile(uid);
      if (profile != null) {
        _nameCtrl.text = profile.name;
        // يمكن إضافة المزيد من الحقول هنا إذا كانت مخزنة
      }
      
      // تحميل البيانات الإضافية من SharedPreferences
      final prefs = await SharedPreferences.getInstance();
      final savedPhone = prefs.getString('local_phone');
      final savedBio = prefs.getString('local_bio');
      final savedGender = prefs.getString('local_gender');
      
      if (savedPhone != null) _phoneCtrl.text = savedPhone;
      if (savedBio != null) _bioCtrl.text = savedBio;
      if (savedGender != null) _gender = savedGender;
      
    } catch (e) {
      print('⚠️ Error loading local profile: $e');
    }
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _bioCtrl.dispose();
    _phoneCtrl.dispose();
    _emailCtrl.dispose();
    _passCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickImage(ImageSource src) async {
    try {
      final file = await _picker.pickImage(source: src, imageQuality: 85);
      if (file != null) {
        setState(() => _pickedFile = file);
      }
    } catch (e) {
      setState(() => _error = e.toString());
    }
  }

  Future<String?> _uploadAvatar(String uid) async {
    if (_pickedFile == null) return null;

    // اسم ثابت لكل مستخدم لعمل upsert للصورة
    final path = 'avatars/$uid.jpg';
    final bytes = await _pickedFile!.readAsBytes();

    await Supabase.instance.client.storage
        .from('avatars')
        .uploadBinary(
          path,
          bytes as Uint8List,
          fileOptions: FileOptions(
            upsert: true,
            contentType: 'image/jpeg',
          ),
        );

    // اجلب رابط عام
    final publicUrl =
        Supabase.instance.client.storage.from('avatars').getPublicUrl(path);
    return publicUrl;
  }

  // ✅ حفظ البيانات محلياً (للاستخدام في وضع Offline)
  Future<void> _saveLocalProfile(String uid, {String? avatarUrl}) async {
    try {
      await OfflineCache.I.upsertProfile(
        userId: uid,
        name: _nameCtrl.text.trim().isEmpty ? 'مستخدم' : _nameCtrl.text.trim(),
        avatarUrl: avatarUrl,
        prefetchAvatar: true,
      );
      
      // ✅ حفظ بيانات إضافية في SharedPreferences
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('local_email', _emailCtrl.text.trim());
      await prefs.setString('local_phone', _phoneCtrl.text.trim());
      await prefs.setString('local_bio', _bioCtrl.text.trim());
      if (_gender != null) {
        await prefs.setString('local_gender', _gender!);
      }
      
      // ✅ تخزين الصورة محلياً إذا وجدت
      if (_pickedFile != null) {
        try {
          final bytes = await _pickedFile!.readAsBytes();
          final tempDir = await getTemporaryDirectory();
          final localImagePath = '${tempDir.path}/avatar_$uid.jpg';
          final localFile = File(localImagePath);
          await localFile.writeAsBytes(bytes);
          await prefs.setString('local_avatar_path', localImagePath);
        } catch (e) {
          print('⚠️ Error saving local image: $e');
        }
      }
      
      print('✅ Profile saved locally for offline use');
    } catch (e) {
      print('⚠️ Error saving local profile: $e');
    }
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;

    setState(() {
      _busy = true;
      _error = null;
    });

    final client = Supabase.instance.client;
    final uid = client.auth.currentUser?.id;
    if (uid == null) {
      setState(() {
        _busy = false;
        _error = 'لم يتم العثور على جلسة مستخدم';
      });
      return;
    }

    try {
      String? avatarUrl;
      
      // ✅ إذا كان هناك اتصال، حاول حفظ البيانات على الخادم
      if (_hasConnection) {
        try {
          // ✅ 1) حدّث حساب Supabase Auth بالبريد والرمز - تم إصلاح الخطأ هنا
          if (_emailCtrl.text.trim().isNotEmpty) {
            await client.auth.updateUser(
              UserAttributes(email: _emailCtrl.text.trim())
            );
          }
          
          if (_passCtrl.text.isNotEmpty) {
            await client.auth.updateUser(
              UserAttributes(password: _passCtrl.text)
            );
          }

          // 2) جهّز قيمة الجنس بشكل آمن
          String? genderSanitized;
          final g = _gender?.trim();
          if (g != null && g.isNotEmpty) {
            if (g == 'ذكر' || g == 'أنثى') {
              genderSanitized = g;
            }
          }

          // 3) ارفع الصورة إن تم اختيارها
          avatarUrl = await _uploadAvatar(uid);

          // 4) upsert على جدول profiles
          await client.from('profiles').upsert({
            'id': uid,
            'name': _nameCtrl.text.trim().isEmpty ? 'مستخدم' : _nameCtrl.text.trim(),
            'gender': genderSanitized,
            'bio': _bioCtrl.text.trim().isEmpty ? null : _bioCtrl.text.trim(),
            'phone': _phoneCtrl.text.trim().isEmpty ? null : _phoneCtrl.text.trim(),
            if (avatarUrl != null) 'avatar_url': avatarUrl,
          });
          
          print('✅ Profile saved to server');
        } catch (e) {
          print('⚠️ Error saving to server: $e');
          // استمر في الحفظ المحلي حتى لو فشل الخادم
        }
      } else {
        // ✅ وضع Offline: أظهر رسالة للمستخدم
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('⚡ وضع عدم الاتصال: سيتم حفظ البيانات محلياً'),
            backgroundColor: Colors.orange,
          ),
        );
      }
      
      // ✅ دائماً احفظ البيانات محلياً (للاستخدام في وضع Offline)
      await _saveLocalProfile(uid, avatarUrl: avatarUrl);

      if (!mounted) return;
      
      // ✅ انتقل إلى الشاشة الرئيسية
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const RootShell()),
        (_) => false,
      );
      
    } on AuthException catch (e) {
      setState(() => _error = e.message);
    } catch (e) {
      setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: const Text('إكمال الملف الشخصي'),
        // ✅ إظهار حالة الاتصال
        actions: [
          if (!_hasConnection)
            Padding(
              padding: const EdgeInsets.all(8.0),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.orange,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Row(
                  children: [
                    Icon(Icons.wifi_off, size: 16, color: Colors.white),
                    SizedBox(width: 4),
                    Text('Offline', style: TextStyle(color: Colors.white, fontSize: 12)),
                  ],
                ),
              ),
            ),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Form(
          key: _formKey,
          child: ListView(
            children: [
              // ✅ رسالة تحذير في وضع Offline
              if (!_hasConnection)
                Container(
                  padding: const EdgeInsets.all(12),
                  margin: const EdgeInsets.only(bottom: 16),
                  decoration: BoxDecoration(
                    color: Colors.orange.shade50,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.orange),
                  ),
                  child: const Row(
                    children: [
                      Icon(Icons.info_outline, color: Colors.orange),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'أنت في وضع عدم الاتصال. سيتم حفظ البيانات محلياً ورفعها تلقائياً عند توفر الاتصال.',
                          style: TextStyle(color: Colors.orange),
                        ),
                      ),
                    ],
                  ),
                ),
              
              // البريد (إجباري)
              TextFormField(
                controller: _emailCtrl,
                decoration: const InputDecoration(labelText: 'البريد الإلكتروني'),
                keyboardType: TextInputType.emailAddress,
                enabled: _hasConnection, // ✅ تعطيل في وضع Offline
                validator: (v) {
                  final txt = v?.trim() ?? '';
                  if (txt.isEmpty) return 'البريد الإلكتروني مطلوب';
                  if (!txt.contains('@') || !txt.contains('.')) {
                    return 'صيغة البريد غير صحيحة';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 12),

              // كلمة المرور (إجباري)
              TextFormField(
                controller: _passCtrl,
                decoration: const InputDecoration(labelText: 'كلمة المرور'),
                obscureText: true,
                enabled: _hasConnection, // ✅ تعطيل في وضع Offline
                validator: (v) {
                  final txt = v ?? '';
                  if (txt.isEmpty) return 'كلمة المرور مطلوبة';
                  if (txt.length < 6) return 'كلمة المرور قصيرة جداً (6+ أحرف)';
                  return null;
                },
              ),
              const SizedBox(height: 16),

              // الاسم
              TextFormField(
                controller: _nameCtrl,
                decoration: const InputDecoration(labelText: 'الاسم'),
                validator: (v) =>
                    v == null || v.trim().isEmpty ? 'الاسم مطلوب' : null,
              ),
              const SizedBox(height: 16),

              // الجنس
              DropdownButtonFormField<String>(
                value: _gender,
                items: const [
                  DropdownMenuItem(value: 'ذكر', child: Text('ذكر')),
                  DropdownMenuItem(value: 'أنثى', child: Text('أنثى')),
                ],
                onChanged: (val) => setState(() => _gender = val),
                decoration:
                    const InputDecoration(labelText: 'الجنس (اختياري)'),
              ),
              const SizedBox(height: 16),

              // الوصف
              TextFormField(
                controller: _bioCtrl,
                decoration:
                    const InputDecoration(labelText: 'الوصف (اختياري)'),
                maxLines: 3,
              ),
              const SizedBox(height: 16),

              // رقم الهاتف
              TextFormField(
                controller: _phoneCtrl,
                decoration: const InputDecoration(
                    labelText: 'رقم الهاتف (اختياري)'),
                keyboardType: TextInputType.phone,
              ),
              const SizedBox(height: 16),

              // اختيار الصورة
              Row(
                children: [
                  Expanded(
                    child: ElevatedButton.icon(
                      onPressed: () => _pickImage(ImageSource.gallery),
                      icon: const Icon(Icons.photo_library),
                      label: const Text('من الاستوديو'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: ElevatedButton.icon(
                      onPressed: () => _pickImage(ImageSource.camera),
                      icon: const Icon(Icons.photo_camera),
                      label: const Text('من الكاميرا'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),

              if (_pickedFile != null)
                Center(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Image.file(
                      File(_pickedFile!.path),
                      height: 120,
                      fit: BoxFit.cover,
                    ),
                  ),
                ),
              const SizedBox(height: 24),

              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    _error!,
                    style: theme.textTheme.bodyMedium
                        ?.copyWith(color: Colors.red),
                  ),
                ),

              ElevatedButton(
                onPressed: _busy ? null : _save,
                style: ElevatedButton.styleFrom(
                  minimumSize: const Size(double.infinity, 48),
                ),
                child: _busy
                    ? const SizedBox(
                        height: 20,
                        width: 20,
                        child: CircularProgressIndicator(strokeWidth: 2))
                    : Text(_hasConnection ? 'حفظ' : 'حفظ محلياً'),
              ),
              
              if (!_hasConnection)
                Padding(
                  padding: const EdgeInsets.only(top: 16),
                  child: Text(
                    '⚡ سيتم مزامنة البيانات تلقائياً عند عودة الاتصال',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: Colors.grey,
                      fontStyle: FontStyle.italic,
                    ),
                    textAlign: TextAlign.center,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}