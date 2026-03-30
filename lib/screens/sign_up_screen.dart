import 'dart:io' show File;
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:image_picker/image_picker.dart';
import '../services/auth_profile_service.dart';

class SignUpScreen extends StatefulWidget {
  const SignUpScreen({super.key});
  @override
  State<SignUpScreen> createState() => _SignUpScreenState();
}

class _SignUpScreenState extends State<SignUpScreen> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _pass = TextEditingController();
  final _bio  = TextEditingController();
  String _gender = 'male';

  File? _avatarFile;         // للجوال
  XFile? _avatarX;           // للويب (عرض فقط)

  bool _loading = false;

  ImageProvider? _avatarProvider() {
    if (kIsWeb) {
      return _avatarX != null ? NetworkImage(_avatarX!.path) : null;
    } else {
      return _avatarFile != null ? FileImage(_avatarFile!) : null;
    }
  }

  Future<void> _pickAvatar() async {
    final x = await ImagePicker().pickImage(source: ImageSource.gallery, imageQuality: 85);
    if (x != null) {
      if (kIsWeb) {
        _avatarX = x;               // للويب: نحتفظ بـ XFile فقط
      } else {
        _avatarFile = File(x.path);
      }
      setState(() {});
    }
  }

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _loading = true);
    try {
      await AuthProfileService().signUpWithEmail(
        email: _email.text.trim(),
        password: _pass.text,
        fullName: _name.text.trim(),
        gender: _gender,
        bio: _bio.text.trim().isEmpty ? null : _bio.text.trim(),
        avatarFile: kIsWeb ? null : _avatarFile,   // على الويب لا نمرر File
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('تم إنشاء الحساب بنجاح'))
      );
      Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      // ✓ ملاحظة: السلسلة فقط
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('فشل التسجيل: '))
      );
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('إنشاء حساب')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Form(
          key: _form,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: InkWell(
                  onTap: _pickAvatar,
                  child: CircleAvatar(
                    radius: 44,
                    backgroundImage: _avatarProvider(),
                    child: _avatarProvider() == null ? const Icon(Icons.camera_alt) : null,
                  ),
                ),
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _name,
                decoration: const InputDecoration(labelText: 'الاسم الكامل'),
                validator: (v) => (v==null || v.trim().isEmpty) ? 'الاسم مطلوب' : null,
              ),
              TextFormField(
                controller: _email,
                decoration: const InputDecoration(labelText: 'البريد الإلكتروني'),
                keyboardType: TextInputType.emailAddress,
                validator: (v) => (v==null || !v.contains('@')) ? 'بريد غير صالح' : null,
              ),
              TextFormField(
                controller: _pass,
                decoration: const InputDecoration(labelText: 'كلمة المرور'),
                obscureText: true,
                validator: (v) => (v==null || v.length<6) ? '6 أحرف على الأقل' : null,
              ),
              const SizedBox(height: 8),
              const Text('الجنس *'),
              DropdownButtonFormField<String>(
                value: _gender,
                items: const [
                  DropdownMenuItem(value: 'male',   child: Text('ذكر')),
                  DropdownMenuItem(value: 'female', child: Text('أنثى')),
                  DropdownMenuItem(value: 'other',  child: Text('آخر')),
                ],
                onChanged: (v) => setState(() => _gender = v ?? 'other'),
              ),
              TextFormField(
                controller: _bio,
                decoration: const InputDecoration(labelText: 'الوصف (اختياري)'),
                maxLines: 3,
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: _loading ? null : _submit,
                  child: _loading ? const CircularProgressIndicator() : const Text('إنشاء الحساب'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
