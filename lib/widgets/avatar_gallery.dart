// avatar_gallery.dart
// معرض صور الملف الشخصي: عرض/تمرير/تعيين الحالية/تعديل الكابشن/حذف/رفع صورة جديدة
// + خيار إنشاء نسخة مع كتابة مدمجة على الصورة ورفعها وتعيينها كحالية
// يعمل مع Supabase: جداول profile_photos, profiles, posts + تخزين avatars/
// RTL بالكامل

import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// API بسيط لفتح المعرض كـ BottomSheet
Future<void> showAvatarGallery(
  BuildContext context, {
  required String userId,
  required bool isOwner,
}) async {
  await showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: Theme.of(context).scaffoldBackgroundColor,
    builder: (_) => Directionality(
      textDirection: TextDirection.rtl,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: AvatarGallery(userId: userId, isOwner: isOwner),
        ),
      ),
    ),
  );
}

class AvatarGallery extends StatefulWidget {
  final String userId;
  final bool isOwner;
  const AvatarGallery({super.key, required this.userId, required this.isOwner});

  @override
  State<AvatarGallery> createState() => _AvatarGalleryState();
}

class _AvatarGalleryState extends State<AvatarGallery> {
  final _sb = Supabase.instance.client;
  final _picker = ImagePicker();

  bool _loading = true;
  String? _error;

  /// rows: [{id,url,caption,created_at}]
  List<Map<String, dynamic>> _rows = [];
  int _index = 0;

  /// نحتاج أحيانًا نعرف الصورة الحالية المخزنة بملف البروفايل
  String? _currentAvatarUrl;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      // حمّل صف البروفايل لجلب الصورة الحالية
      final prof = await _sb
          .from('profiles')
          .select('id, avatar_url, name, friends_only_profile')
          .eq('id', widget.userId)
          .maybeSingle();

      _currentAvatarUrl = (prof?['avatar_url'] as String?);

      // حمّل السجل من profile_photos
      final rows = await _sb
          .from('profile_photos')
          .select('id, url, caption, created_at')
          .eq('user_id', widget.userId)
          .order('created_at', ascending: false);

      final list = (rows as List?)?.cast<Map<String, dynamic>>() ?? [];

      // لو السجل فاضي، لكن عندنا avatar_url حالي، أعرضه لكي لا يكون العرض فارغ.
      if (list.isEmpty && _currentAvatarUrl != null) {
        _rows = [
          {
            'id': 'current',
            'url': _currentAvatarUrl!,
            'caption': null,
            'created_at': DateTime.now().toIso8601String(),
          }
        ];
      } else {
        _rows = list;
      }

      if (_index >= _rows.length) _index = _rows.isEmpty ? 0 : _rows.length - 1;

      setState(() => _loading = false);
    } catch (e) {
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Map<String, dynamic>? get _currentRow =>
      _rows.isEmpty ? null : _rows[_index];

  // ========== أفعال الصور ==========

  Future<void> _pickAndUploadNew() async {
    if (!widget.isOwner) return;
    try {
      final img = await _picker.pickImage(source: ImageSource.gallery, imageQuality: 90);
      if (img == null) return;

      final caption = await _promptForCaption('أضف كتابة/وصف للصورة (اختياري)');
      await _uploadNewAvatar(img, caption: caption, setAsCurrent: true, createUpdatePost: true);
    } catch (e) {
      _snack('تعذّر رفع الصورة: $e');
    }
  }

  Future<void> _setAsCurrent() async {
    if (!widget.isOwner) return;
    final row = _currentRow;
    if (row == null) return;
    final url = row['url'] as String?;

    if (url == null || url.isEmpty) return;

    try {
      await _sb.from('profiles').update({'avatar_url': url}).eq('id', widget.userId);
      _currentAvatarUrl = url;

      // إنشاء منشور "تحديث صورة الملف" عند التعيين (حتى لو كانت قديمة)
      await _createUpdatePost(img: url);

      _snack('تم تعيين الصورة الحالية');
      setState(() {}); // لتحديث الشارة البسيطة إن أردت
    } catch (e) {
      _snack('تعذّر التعيين: $e');
    }
  }

  Future<void> _editCaption() async {
    if (!widget.isOwner) return;
    final row = _currentRow;
    if (row == null) return;
    if (row['id'] == 'current') {
      _snack('هذه الصورة ليست في سجل الصور—ارفع صورة جديدة لإضافة وصف لها.');
      return;
    }
    final newCap = await _promptForCaption('تعديل الكتابة/الوصف');
    if (newCap == null) return;
    try {
      await _sb
          .from('profile_photos')
          .update({'caption': newCap})
          .eq('id', row['id']);
      setState(() {
        _rows[_index] = {
          ..._rows[_index],
          'caption': newCap,
        };
      });
    } catch (e) {
      _snack('تعذّر التعديل: $e');
    }
  }

  Future<void> _deleteCurrent() async {
    if (!widget.isOwner) return;
    final row = _currentRow;
    if (row == null) return;
    if (row['id'] == 'current') {
      _snack('لا يمكن حذف الصورة الحالية من السجل لأنّها ليست مدخلة في قاعدة البيانات.');
      return;
    }

    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('حذف الصورة'),
        content: const Text('هل تريد حذف هذه الصورة من سجل صور الملف؟'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('حذف')),
        ],
      ),
    );
    if (ok != true) return;

    try {
      await _sb.from('profile_photos').delete().eq('id', row['id']);
      _rows.removeAt(_index);
      if (_rows.isEmpty) {
        Navigator.pop(context);
      } else {
        if (_index >= _rows.length) _index = _rows.length - 1;
        setState(() {});
      }
      _snack('تم حذف الصورة من السجل');
    } catch (e) {
      _snack('تعذّر الحذف: $e');
    }
  }

  // ========== نسخة مع كتابة مرسومة على الصورة ==========
  Future<void> _makeCopyWithText() async {
    if (!widget.isOwner) return;
    final row = _currentRow;
    if (row == null) return;

    final url = row['url'] as String?;
    if (url == null || url.isEmpty) return;

    final text = await _promptForCaption('اكتب النص الذي تريد دمجه على الصورة');
    if (text == null || text.trim().isEmpty) return;

    try {
      final bytes = await _loadBytesFromNetwork(url);
      final withText = await _drawTextOnImage(bytes, text.trim());

      // ارفع النسخة الجديدة كملف جديد
      final path = 'avatars/${widget.userId}/${DateTime.now().microsecondsSinceEpoch}_txt.png';
      await _sb.storage.from('avatars').uploadBinary(
        path,
        withText,
        fileOptions: const FileOptions(upsert: false, contentType: 'image/png'),
      );
      final newUrl = _sb.storage.from('avatars').getPublicUrl(path);

      // أدخلها في السجل + عيّنها كحالية + منشور تحديث
      await _sb.from('profile_photos').insert({
        'user_id': widget.userId,
        'url': newUrl,
        'caption': text,
        'created_at': DateTime.now().toUtc().toIso8601String(),
      });

      await _sb.from('profiles').update({'avatar_url': newUrl}).eq('id', widget.userId);
      _currentAvatarUrl = newUrl;

      await _createUpdatePost(img: newUrl);

      // حدّث الواجهة
      setState(() {
        _rows.insert(0, {
          'id': 'new_${DateTime.now().millisecondsSinceEpoch}',
          'url': newUrl,
          'caption': text,
          'created_at': DateTime.now().toIso8601String(),
        });
        _index = 0;
      });

      _snack('تم إنشاء نسخة مع كتابة ورفعها وتعيينها كصورة حالية');
    } catch (e) {
      _snack('تعذّر إنشاء نسخة مع كتابة: $e');
    }
  }

  // ========== أدوات رفع وإنشاء منشور ==========
  Future<void> _uploadNewAvatar(
    XFile file, {
    String? caption,
    bool setAsCurrent = true,
    bool createUpdatePost = true,
  }) async {
    final path = 'avatars/${widget.userId}/${DateTime.now().microsecondsSinceEpoch}.jpg';
    final bytes = await file.readAsBytes();

    await _sb.storage.from('avatars').uploadBinary(
      path,
      bytes as Uint8List,
      fileOptions: const FileOptions(upsert: false, contentType: 'image/jpeg'),
    );
    final url = _sb.storage.from('avatars').getPublicUrl(path);

    // أدخل في السجل
    await _sb.from('profile_photos').insert({
      'user_id': widget.userId,
      'url': url,
      'caption': caption,
      'created_at': DateTime.now().toUtc().toIso8601String(),
    });

    if (setAsCurrent) {
      await _sb.from('profiles').update({'avatar_url': url}).eq('id', widget.userId);
      _currentAvatarUrl = url;
    }

    if (createUpdatePost) {
      await _createUpdatePost(img: url);
    }

    // حدّث الواجهة
    setState(() {
      _rows.insert(0, {
        'id': 'new_${DateTime.now().millisecondsSinceEpoch}',
        'url': url,
        'caption': caption,
        'created_at': DateTime.now().toIso8601String(),
      });
      _index = 0;
    });
  }

  Future<void> _createUpdatePost({required String img}) async {
    try {
      final me = _sb.auth.currentUser?.id;
      if (me == null || me != widget.userId) return;

      // اجلب الاسم
      String displayName = 'المستخدم';
      try {
        final r = await _sb
            .from('profiles')
            .select('name, friends_only_profile')
            .eq('id', widget.userId)
            .maybeSingle();
        final nm = (r?['name'] as String?)?.trim();
        if (nm != null && nm.isNotEmpty) displayName = nm;
        final friendsOnly = (r?['friends_only_profile'] as bool?) ?? false;

        await _sb.from('posts').insert({
          'author_id': widget.userId,
          'content': 'قام $displayName بتحديث صورة ملفه الشخصي',
          'image_url': img,
          'media_urls': [img],
          'privacy': friendsOnly ? 'friends' : 'public',
          'created_at': DateTime.now().toUtc().toIso8601String(),
        });
      } catch (_) {
        // تجاهل
      }
    } catch (_) {
      // تجاهل
    }
  }

  // ========== أدوات إدخال/رسم ==========
  Future<String?> _promptForCaption(String label) async {
    final ctrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(label),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'نص قصير…'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('حفظ')),
        ],
      ),
    );
    final text = ok == true ? ctrl.text.trim() : null;
    return (text == null || text.isEmpty) ? null : text;
  }

  Future<Uint8List> _loadBytesFromNetwork(String url) async {
    final bd = await NetworkAssetBundle(Uri.parse(url)).load(url);
    return bd.buffer.asUint8List();
  }

  Future<Uint8List> _drawTextOnImage(Uint8List bytes, String text) async {
    // فك ترميز الصورة
    final codec = await ui.instantiateImageCodec(bytes);
    final frame = await codec.getNextFrame();
    final base = frame.image;

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    final paint = Paint();

    // أرسم الصورة الأساسية
    canvas.drawImage(base, Offset.zero, paint);

    // أنشئ فقرة نصية (RTL)
    final pb = ui.ParagraphBuilder(
      ui.ParagraphStyle(
        textDirection: TextDirection.rtl,
        maxLines: 3,
        fontSize: (base.width / 20).clamp(20, 48).toDouble(),
      ),
    )
      ..pushStyle(ui.TextStyle(color: const Color(0xFFFFFFFF)))
      ..addText(text);

    final paragraph = pb.build()
      ..layout(ui.ParagraphConstraints(width: base.width.toDouble() - 40));

    final textHeight = paragraph.height + 24;
    final rect = Rect.fromLTWH(
      0,
      base.height - textHeight,
      base.width.toDouble(),
      textHeight,
    );

    // خلفية شبه شفافة أسفل الصورة
    final bg = Paint()..color = const Color(0x80000000);
    canvas.drawRect(rect, bg);

    // أرسم النص فوق الخلفية
    canvas.drawParagraph(paragraph, Offset(20, base.height - textHeight + 12));

    // إخراج الصورة النهائية PNG
    final pic = recorder.endRecording();
    final img = await pic.toImage(base.width, base.height);
    final data = await img.toByteData(format: ui.ImageByteFormat.png);
    return data!.buffer.asUint8List();
  }

  // ========== الواجهة ==========

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.of(context).viewInsets.bottom;

    return Padding(
      padding: EdgeInsets.only(bottom: bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // رأس
          Row(
            children: [
              const SizedBox(width: 8),
              Text('صور الملف الشخصي',
                  style: Theme.of(context).textTheme.titleMedium),
              const Spacer(),
              if (widget.isOwner)
                IconButton(
                  tooltip: 'رفع صورة جديدة',
                  onPressed: _pickAndUploadNew,
                  icon: const Icon(Icons.add_a_photo_outlined),
                ),
              IconButton(
                tooltip: 'إغلاق',
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.close),
              ),
            ],
          ),
          const SizedBox(height: 8),

          // عارض الصور
          if (_loading)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_error != null)
            Padding(
              padding: const EdgeInsets.all(24),
              child: Text('خطأ: $_error'),
            )
          else if (_rows.isEmpty)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Text('لا توجد صور محفوظة بعد'),
            )
          else
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                AspectRatio(
                  aspectRatio: 1,
                  child: PageView.builder(
                    itemCount: _rows.length,
                    onPageChanged: (i) => setState(() => _index = i),
                    itemBuilder: (_, i) {
                      final url = _rows[i]['url'] as String?;
                      return InteractiveViewer(
                        minScale: .8,
                        maxScale: 4,
                        child: url != null
                            ? Image.network(url, fit: BoxFit.contain)
                            : const Center(child: Icon(Icons.broken_image)),
                      );
                    },
                  ),
                ),
                const SizedBox(height: 8),
                // مؤشر بسيط
                if (_rows.length > 1)
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: List.generate(
                      _rows.length,
                      (i) => Container(
                        margin: const EdgeInsets.symmetric(horizontal: 3, vertical: 6),
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: i == _index
                              ? Theme.of(context).colorScheme.primary
                              : Theme.of(context).dividerColor,
                        ),
                      ),
                    ),
                  ),
                // الكابشن
                Align(
                  alignment: Alignment.centerRight,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Text(
                      (_currentRow?['caption'] as String?)?.trim().isNotEmpty == true
                          ? _currentRow!['caption'] as String
                          : 'بدون كتابة',
                      style: Theme.of(context).textTheme.bodyMedium,
                      textAlign: TextAlign.right,
                    ),
                  ),
                ),
                const SizedBox(height: 8),

                // أزرار الإجراءات (للأونر فقط)
                if (widget.isOwner)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        FilledButton.icon(
                          onPressed: _setAsCurrent,
                          icon: const Icon(Icons.check_circle_outline),
                          label: const Text('تعيين كالحالية'),
                        ),
                        OutlinedButton.icon(
                          onPressed: _editCaption,
                          icon: const Icon(Icons.edit),
                          label: const Text('تعديل الكتابة'),
                        ),
                        OutlinedButton.icon(
                          onPressed: _makeCopyWithText,
                          icon: const Icon(Icons.text_fields),
                          label: const Text('نسخة بنص على الصورة'),
                        ),
                        TextButton.icon(
                          onPressed: _deleteCurrent,
                          icon: const Icon(Icons.delete_outline, color: Colors.red),
                          label: const Text('حذف', style: TextStyle(color: Colors.red)),
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: 8),
              ],
            ),
        ],
      ),
    );
  }
}
