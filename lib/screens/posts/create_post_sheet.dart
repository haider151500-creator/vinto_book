// lib/screens/posts/create_post_sheet.dart
//
// شيت إنشاء منشور (واجهة احترافية بيضاء بحواف سوداء)
// - يرفع الصور إلى Storage/bucket: posts
// - يكتب الحقول: id, author_id, content, image_url, media_urls(List<String>), media_url(String JSON)
// - يستدعي onPosted() بعد النجاح (لو مرّرت كولباك)
// - معاينة صور قبل النشر + حذف أي صورة من المعاينة
// - هيدر علوي (إغلاق / عنوان / نشر) + عدّاد أحرف + حدود سوداء أنيقة
// - أزرار مخرّطة بأسود (Outlined) + تنبيه عند الإرسال
// - يدعم اختيار صور متعددة من المعرض أو صورة من الكاميرا
// - ✅ منشن @ أدق: يعمل من موضع المؤشر، ويقترح عند مجرد كتابة @
// - ✅ ترتيب المنشن: الأصدقاء ثم الصفحات ثم غير الأصدقاء
// - ✅ شريط تقدّم علوي للنشر حتى 100 ثم يغلق الشيت
// - ✅ حد النص 15000 حرف

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

class CreatePostSheet extends StatefulWidget {
  final VoidCallback? onPosted;

  const CreatePostSheet({super.key, this.onPosted});

  @override
  State<CreatePostSheet> createState() => _CreatePostSheetState();
}

// ===== نموذج مرشح منشن =====
class _MentionCandidate {
  final String id;
  final String username;
  final String name;
  final String? avatarUrl;
  /// 'friend' | 'user' | 'page'
  final String type;

  _MentionCandidate({
    required this.id,
    required this.username,
    required this.name,
    required this.avatarUrl,
    required this.type,
  });
}

class _CreatePostSheetState extends State<CreatePostSheet> {
  final _sb = Supabase.instance.client;
  final _txt = TextEditingController();
  final _picker = ImagePicker();
  final _uuid = const Uuid();

  static const int _maxChars = 15000;
  static const int _maxImages = 10;

  final List<XFile> _picked = [];
  final List<Uint8List> _pickedBytes = [];
  bool _sending = false;

  // ===== شريط التقدّم =====
  double _progress = 0; // 0..100
  Timer? _progressSmoother;

  // ===== منشن (@) - أوفرلاي واقتراحات =====
  final _focus = FocusNode();
  OverlayEntry? _mentionsOverlay;
  final Duration _mentionsDebounce = const Duration(milliseconds: 140);
  Timer? _mentionsTimer;
  String _mentionsQuery = '';
  List<_MentionCandidate> _mentionResults = [];

  @override
  void initState() {
    super.initState();
    _txt.addListener(_onComposerChanged);
    _focus.addListener(() {
      if (!_focus.hasFocus) _removeMentionsOverlay();
    });
  }

  @override
  void dispose() {
    _txt.removeListener(_onComposerChanged);
    _mentionsTimer?.cancel();
    _progressSmoother?.cancel();
    _removeMentionsOverlay();
    _focus.dispose();
    _txt.dispose();
    super.dispose();
  }

  bool get _canSubmit =>
      _sending == false && (_txt.text.trim().isNotEmpty || _picked.isNotEmpty);

  ButtonStyle get _outlinedBlack => OutlinedButton.styleFrom(
        side: const BorderSide(color: Colors.black, width: 1.4),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      );

  ButtonStyle get _filledBlack =>
      FilledButton.styleFrom(shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)));

  InputBorder get _blackBorder =>
      OutlineInputBorder(borderSide: const BorderSide(color: Colors.black, width: 1.4), borderRadius: BorderRadius.circular(12));

  // ====== منشن: مراقبة محرر النص بدقة اعتمادًا على موضع المؤشر ======
  void _onComposerChanged() {
    final text = _txt.text;
    final caret = _txt.selection.baseOffset;
    final caretPos = (caret < 0 || caret > text.length) ? text.length : caret;

    // نأخذ الجزء حتى المؤشر
    final before = text.substring(0, caretPos);
    final at = before.lastIndexOf('@');

    if (at >= 0) {
      // حرف قبل @ يجب أن يكون بداية أو فاصل
      final prevOk = (at == 0) ||
          RegExp(r'[\s\(\[\{>/]+').hasMatch(before[at - 1]);

      if (!prevOk) {
        _mentionsQuery = '';
        _removeMentionsOverlay();
      } else {
        // التوكن الحالي بعد @ إلى الموضع الحالي
        final token = before.substring(at + 1);
        // لو احتوى مسافة/سطر/فاصل غير صالح نغلق
        final allowed = RegExp(r'^[A-Za-z0-9_\.\u0600-\u06FF]*$');
        if (token.isEmpty || allowed.hasMatch(token)) {
          _mentionsQuery = token; // قد تكون فارغة — نعرض اقتراحات
          _debouncedFetchMentions();
        } else {
          _mentionsQuery = '';
          _removeMentionsOverlay();
        }
      }
    } else {
      _mentionsQuery = '';
      _removeMentionsOverlay();
    }

    if (mounted) setState(() {}); // لتحديث العدّاد والأزرار
  }

  void _debouncedFetchMentions() {
    _mentionsTimer?.cancel();
    _mentionsTimer = Timer(_mentionsDebounce, () async {
      if (!_focus.hasFocus) {
        _removeMentionsOverlay();
        return;
      }
      final results = await _searchMentions(_mentionsQuery);
      _mentionResults = results;
      if (!mounted) return;
      if (_mentionResults.isEmpty) {
        _removeMentionsOverlay();
      } else {
        _showMentionsOverlay();
      }
    });
  }

  void _showMentionsOverlay() {
    _removeMentionsOverlay();
    final overlay = Overlay.of(context);
    if (overlay == null) return;

    _mentionsOverlay = OverlayEntry(
      builder: (ctx) => Positioned(
        left: 24,
        right: 24,
        bottom: 180,
        child: Material(
          elevation: 10,
          borderRadius: BorderRadius.circular(12),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 320),
            child: ListView.separated(
              padding: const EdgeInsets.all(8),
              shrinkWrap: true,
              itemCount: _mentionResults.length,
              separatorBuilder: (_, __) => const Divider(height: 1),
              itemBuilder: (_, i) {
                final m = _mentionResults[i];
                final badgeColor = m.type == 'friend'
                    ? Colors.green
                    : m.type == 'page'
                        ? Colors.deepPurple
                        : Colors.blueGrey;
                final badgeText = m.type == 'friend'
                    ? 'صديق'
                    : m.type == 'page'
                        ? 'صفحة'
                        : 'مستخدم';
                return ListTile(
                  dense: true,
                  leading: CircleAvatar(
                    backgroundImage: (m.avatarUrl != null && m.avatarUrl!.trim().isNotEmpty)
                        ? NetworkImage(m.avatarUrl!)
                        : null,
                    child: (m.avatarUrl == null || m.avatarUrl!.trim().isEmpty)
                        ? const Icon(Icons.person, size: 18)
                        : null,
                  ),
                  title: Text(
                    m.name.isEmpty ? '@${m.username}' : m.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text('@${m.username}', maxLines: 1, overflow: TextOverflow.ellipsis),
                  trailing: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: badgeColor.withOpacity(.12),
                      border: Border.all(color: badgeColor, width: 1),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(badgeText, style: TextStyle(color: badgeColor, fontSize: 11)),
                  ),
                  onTap: () => _insertMention(m.username),
                );
              },
            ),
          ),
        ),
      ),
    );

    overlay.insert(_mentionsOverlay!);
  }

  void _removeMentionsOverlay() {
    _mentionsOverlay?.remove();
    _mentionsOverlay = null;
  }

  void _insertMention(String username) {
    // استبدال آخر "@query" قبل المؤشر بـ "@username "
    final text = _txt.text;
    final caret = _txt.selection.baseOffset;
    final caretPos = (caret < 0 || caret > text.length) ? text.length : caret;

    final before = text.substring(0, caretPos);
    final after = text.substring(caretPos);
    final at = before.lastIndexOf('@');
    if (at >= 0) {
      final newBefore = before.substring(0, at) + '@$username ';
      final newText = newBefore + after;
      final newCaret = newBefore.length;
      _txt.value = TextEditingValue(
        text: newText,
        selection: TextSelection.collapsed(offset: newCaret),
      );
    }
    _removeMentionsOverlay();
    _focus.requestFocus();
  }

  // ===== طلبات البحث عن مرشحي المنشن =====
  Future<List<_MentionCandidate>> _searchMentions(String q) async {
    final me = _sb.auth.currentUser?.id;
    final qLike = '%${q.trim()}%';
    final List<_MentionCandidate> pages = [];
    final List<_MentionCandidate> users = [];
    final Set<String> friendIds = {};

    // ➊ اجلب قائمة الأصدقاء
    if (me != null) {
      try {
        final rows = await _sb
            .from('friends')
            .select('user_id, friend_id, status')
            .or('user_id.eq.$me,friend_id.eq.$me')
            .limit(2000);
        if (rows is List) {
          for (final r in rows) {
            final status = (r['status'] ?? '').toString().toLowerCase();
            final u1 = (r['user_id'] ?? '').toString();
            final u2 = (r['friend_id'] ?? '').toString();
            if (status == 'friends' || status == 'accepted' || status == 'approved') {
              final other = u1 == me ? u2 : (u2 == me ? u1 : null);
              if (other != null && other.isNotEmpty) friendIds.add(other);
            }
          }
        }
      } catch (_) {
        try {
          final rows = await _sb
              .from('friendships')
              .select('a_id, b_id, status')
              .or('a_id.eq.$me,b_id.eq.$me')
              .limit(2000);
          if (rows is List) {
            for (final r in rows) {
              final status = (r['status'] ?? '').toString().toLowerCase();
              final a = (r['a_id'] ?? '').toString();
              final b = (r['b_id'] ?? '').toString();
              if (status == 'friends' || status == 'accepted' || status == 'approved') {
                final other = a == me ? b : (b == me ? a : null);
                if (other != null && other.isNotEmpty) friendIds.add(other);
              }
            }
          }
        } catch (_) {}
      }
    }

    // ➋ profiles: المستخدمون
    try {
      final rows = await _sb
          .from('profiles')
          .select('id, username, full_name, name, avatar_url')
          .or('username.ilike.$qLike,full_name.ilike.$qLike,name.ilike.$qLike')
          .limit(50);

      if (rows is List) {
        for (final r in rows) {
          final id = (r['id'] ?? '').toString();
          final username = (r['username'] ?? '').toString();
          final name = ((r['full_name'] ?? r['name']) ?? '').toString();
          final avatar = (r['avatar_url'] ?? '').toString();
          if (username.isEmpty && name.isEmpty) continue;
          final type = friendIds.contains(id) ? 'friend' : 'user';
          users.add(_MentionCandidate(
            id: id,
            username: username.isNotEmpty ? username : name.replaceAll(' ', ''),
            name: name,
            avatarUrl: avatar.isNotEmpty ? avatar : null,
            type: type,
          ));
        }
      }
    } catch (_) {}

    // ➌ pages (إن وُجد جدول صفحات)
    try {
      final rows = await _sb
          .from('pages')
          .select('id, username, name, avatar_url')
          .or('username.ilike.$qLike,name.ilike.$qLike')
          .limit(30);

      if (rows is List) {
        for (final r in rows) {
          final id = (r['id'] ?? '').toString();
          final username = (r['username'] ?? '').toString();
          final name = (r['name'] ?? '').toString();
          final avatar = (r['avatar_url'] ?? '').toString();
          if (username.isEmpty && name.isEmpty) continue;
          pages.add(_MentionCandidate(
            id: id,
            username: username.isNotEmpty ? username : name.replaceAll(' ', ''),
            name: name,
            avatarUrl: avatar.isNotEmpty ? avatar : null,
            type: 'page',
          ));
        }
      }
    } catch (_) {}

    // ➍ ترتيب: الأصدقاء أولًا، ثم الصفحات، ثم الغرباء
    final ql = q.trim().toLowerCase();
    int _scoreStarts(String s) => s.toLowerCase().startsWith(ql) ? 0 : 1;

    final friends = users.where((u) => u.type == 'friend').toList();
    final strangers = users.where((u) => u.type == 'user').toList();

    int cmp(_MentionCandidate a, _MentionCandidate b) {
      final sa = _scoreStarts(a.username) + _scoreStarts(a.name);
      final sb = _scoreStarts(b.username) + _scoreStarts(b.name);
      if (sa != sb) return sa - sb;
      return (a.username.length).compareTo(b.username.length);
    }

    friends.sort(cmp);
    strangers.sort(cmp);
    pages.sort(cmp);

    return [...friends, ...pages, ...strangers].take(40).toList();
  }

  Future<void> _pickImages() async {
    try {
      final files = await _picker.pickMultiImage(imageQuality: 90);
      if (files.isEmpty) return;

      final add = files.take(_maxImages - _picked.length).toList();
      if (add.isEmpty) {
        _snack('بلغت الحد الأقصى للصور ($_maxImages).');
        return;
      }

      final bytes = await Future.wait(add.map((e) => e.readAsBytes()));
      setState(() {
        _picked.addAll(add);
        _pickedBytes.addAll(bytes);
      });
    } catch (e) {
      _snack('تعذّر اختيار الصور: $e');
    }
  }

  Future<void> _pickCamera() async {
    try {
      final f = await _picker.pickImage(source: ImageSource.camera, imageQuality: 90);
      if (f == null) return;

      if (_picked.length >= _maxImages) {
        _snack('بلغت الحد الأقصى للصور ($_maxImages).');
        return;
      }

      final b = await f.readAsBytes();
      setState(() {
        _picked.add(f);
        _pickedBytes.add(b);
      });
    } catch (e) {
      _snack('تعذّر فتح الكاميرا: $e');
    }
  }

  // ===== تقدّم (مساعدات) =====
  void _progressTo(double value) {
    // يحدّث بقيمة فورية مع كبح
    final v = value.clamp(0, 100);
    if (!mounted) return;
    setState(() => _progress = v.toDouble());
  }

  void _smoothBumpTo(double target) {
    // زيادات بسيطة لتنعيم الحركة بصريًا
    _progressSmoother?.cancel();
    const tick = Duration(milliseconds: 60);
    _progressSmoother = Timer.periodic(tick, (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      final cur = _progress;
      final next = cur + 3; // زيادة ناعمة
      if (next >= target) {
        _progressTo(target);
        t.cancel();
      } else {
        _progressTo(next);
      }
    });
  }

  Future<void> _submit() async {
    if (_sending) return;

    final uid = _sb.auth.currentUser?.id;
    if (uid == null) {
      _snack('يلزم تسجيل الدخول');
      return;
    }

    if (_txt.text.trim().isEmpty && _picked.isEmpty) {
      _snack('أضف نصًا أو صورة واحدة على الأقل');
      return;
    }

    if (_txt.text.length > _maxChars) {
      _snack('تجاوزت الحد الأقصى للأحرف ($_maxChars).');
      return;
    }

    _removeMentionsOverlay();

    setState(() {
      _sending = true;
      _progress = 0;
    });

    try {
      final postId = _uuid.v4();

      final uploadsCount = _picked.length;
      final totalSteps = (uploadsCount > 0 ? uploadsCount : 0) + 1; // +1 للإدراج في posts
      final step = 100.0 / totalSteps;

      // بداية بسيطة
      _smoothBumpTo(5);

      // ➊ رفع الصور
      final urls = <String>[];
      for (var i = 0; i < _picked.length; i++) {
        final xf = _picked[i];
        final path = 'posts/$uid/$postId/${_uuid.v4()}.jpg';
        final bytes = await xf.readAsBytes();
        final ct = xf.mimeType ?? _guessMime(xf.name) ?? 'image/jpeg';

        await _sb.storage.from('posts').uploadBinary(
              path,
              bytes,
              fileOptions: FileOptions(
                upsert: false,
                contentType: ct,
              ),
            );
        final publicUrl = _sb.storage.from('posts').getPublicUrl(path);
        urls.add(publicUrl);

        // تقدّم بعد كل رفع
        _smoothBumpTo((i + 1) * step);
      }

      // ➋ إدراج الصف في posts
      final payload = <String, dynamic>{
        'id': postId, // احذفه إذا كان id يولَّد تلقائيًا في DB
        'author_id': uid,
        'content': _txt.text.trim().isNotEmpty ? _txt.text.trim() : null,
        'image_url': urls.isNotEmpty ? urls.first : null,
        'media_urls': urls,
        'media_url': urls.isNotEmpty ? jsonEncode(urls) : null,
      };

      await _sb.from('posts').insert(payload);

      // اكتمال إلى 100
      _smoothBumpTo(100);

      // مهلة وجيزة ليرى المستخدم 100%
      await Future.delayed(const Duration(milliseconds: 250));

      if (!mounted) return;
      Navigator.pop(context); // عند هذه النقطة سيظهر المنشور فورًا عبر Realtime في الفيد/البروفايل
      widget.onPosted?.call();
    } catch (e) {
      if (!mounted) return;
      _snack('تعذّر النشر: $e');
    } finally {
      if (mounted) {
        _progressSmoother?.cancel();
        setState(() => _sending = false);
      }
    }
  }

  String? _guessMime(String name) {
    final n = name.toLowerCase();
    if (n.endsWith('.png')) return 'image/png';
    if (n.endsWith('.jpg') || n.endsWith('.jpeg')) return 'image/jpeg';
    if (n.endsWith('.webp')) return 'image/webp';
    if (n.endsWith('.gif')) return 'image/gif';
    return null;
  }

  void _snack(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.of(context).viewInsets.bottom;

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Padding(
        padding: EdgeInsets.only(bottom: bottom),
        child: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 700),
              child: Container(
                margin: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: Colors.white,
                  border: Border.all(color: Colors.black, width: 1.4),
                  borderRadius: BorderRadius.circular(16),
                  boxShadow: const [BoxShadow(color: Color(0x22000000), blurRadius: 12, offset: Offset(0, 6))],
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(16),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // ===== الهيدر =====
                      Container(
                        color: Colors.white,
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        child: Row(
                          children: [
                            IconButton(
                              tooltip: 'إغلاق',
                              onPressed: _sending ? null : () => Navigator.pop(context),
                              icon: const Icon(Icons.close),
                              style: _outlinedBlack,
                            ),
                            const SizedBox(width: 8),
                            const Expanded(
                              child: Text(
                                'منشور جديد',
                                textAlign: TextAlign.center,
                                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
                              ),
                            ),
                            const SizedBox(width: 8),
                            FilledButton.icon(
                              style: _filledBlack,
                              onPressed: _canSubmit ? _submit : null,
                              icon: _sending
                                  ? const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(strokeWidth: 2),
                                    )
                                  : const Icon(Icons.send),
                              label: const Text('نشر'),
                            ),
                          ],
                        ),
                      ),

                      // ===== شريط التقدّم العلوي =====
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 200),
                        height: _sending ? 6 : 0,
                        child: _sending
                            ? Stack(
                                children: [
                                  LinearProgressIndicator(
                                    value: (_progress <= 0 || _progress >= 100)
                                        ? null
                                        : (_progress / 100.0),
                                    minHeight: 6,
                                    backgroundColor: const Color(0x11000000),
                                    color: const Color(0xFF1877F2),
                                  ),
                                  Positioned.fill(
                                    child: IgnorePointer(
                                      child: Align(
                                        alignment: Alignment.centerRight,
                                        child: Padding(
                                          padding: const EdgeInsets.symmetric(horizontal: 10),
                                          child: Text(
                                            '${_progress.floor()}%',
                                            style: const TextStyle(
                                              color: Colors.white,
                                              fontSize: 10,
                                              fontWeight: FontWeight.w700,
                                              shadows: [Shadow(color: Colors.black54, blurRadius: 2)],
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              )
                            : const SizedBox.shrink(),
                      ),

                      const Divider(height: 1, thickness: 1, color: Colors.black),

                      // ===== محتوى الشيت =====
                      Flexible(
                        child: Stack(
                          children: [
                            SingleChildScrollView(
                              padding: const EdgeInsets.all(16),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  // حقل النص
                                  TextField(
                                    controller: _txt,
                                    focusNode: _focus, // للأوفرلاي
                                    maxLines: 8,
                                    minLines: 3,
                                    onChanged: (_) => setState(() {}),
                                    decoration: InputDecoration(
                                      hintText: 'اكتب شيئًا جميلًا… (يدعم @ للإشارة)',
                                      filled: true,
                                      fillColor: Colors.white,
                                      border: _blackBorder,
                                      enabledBorder: _blackBorder,
                                      focusedBorder: _blackBorder.copyWith(
                                        borderSide: const BorderSide(color: Colors.black, width: 2),
                                      ),
                                      contentPadding: const EdgeInsets.all(14),
                                    ),
                                    textInputAction: TextInputAction.newline,
                                  ),

                                  // عدّاد الأحرف
                                  Align(
                                    alignment: Alignment.centerLeft,
                                    child: Padding(
                                      padding: const EdgeInsets.only(top: 6, right: 4, left: 4),
                                      child: Text(
                                        '${_txt.text.length} / $_maxChars',
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: _txt.text.length > _maxChars ? Colors.red : Colors.black87,
                                        ),
                                      ),
                                    ),
                                  ),

                                  const SizedBox(height: 12),

                                  // شبكة المعاينة
                                  if (_picked.isNotEmpty) ...[
                                    Container(
                                      decoration: BoxDecoration(
                                        color: Colors.white,
                                        border: Border.all(color: Colors.black, width: 1.2),
                                        borderRadius: BorderRadius.circular(12),
                                      ),
                                      padding: const EdgeInsets.all(8),
                                      child: GridView.builder(
                                        shrinkWrap: true,
                                        physics: const NeverScrollableScrollPhysics(),
                                        itemCount: _picked.length,
                                        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                                          crossAxisCount: 3,
                                          mainAxisSpacing: 6,
                                          crossAxisSpacing: 6,
                                        ),
                                        itemBuilder: (_, i) {
                                          return Stack(
                                            fit: StackFit.expand,
                                            children: [
                                              ClipRRect(
                                                borderRadius: BorderRadius.circular(8),
                                                child: Image.memory(_pickedBytes[i], fit: BoxFit.cover),
                                              ),
                                              Positioned(
                                                top: 6,
                                                left: 6,
                                                child: OutlinedButton(
                                                  style: _outlinedBlack.copyWith(
                                                    padding: WidgetStateProperty.all(const EdgeInsets.all(6)),
                                                    minimumSize: WidgetStateProperty.all(Size.zero),
                                                  ),
                                                  onPressed: _sending
                                                      ? null
                                                      : () => setState(() {
                                                            _picked.removeAt(i);
                                                            _pickedBytes.removeAt(i);
                                                          }),
                                                  child: const Icon(Icons.close, size: 16),
                                                ),
                                              ),
                                            ],
                                          );
                                        },
                                      ),
                                    ),
                                    const SizedBox(height: 12),
                                  ],

                                  // شريط الأدوات (اختيار صور / كاميرا)
                                  Row(
                                    children: [
                                      OutlinedButton.icon(
                                        style: _outlinedBlack,
                                        onPressed: _sending ? null : _pickImages,
                                        icon: const Icon(Icons.photo_library),
                                        label: const Text('إضافة صور'),
                                      ),
                                      const SizedBox(width: 8),
                                      OutlinedButton.icon(
                                        style: _outlinedBlack,
                                        onPressed: _sending ? null : _pickCamera,
                                        icon: const Icon(Icons.photo_camera),
                                        label: const Text('الكاميرا'),
                                      ),
                                      const Spacer(),
                                      if (!kIsWeb && _picked.isNotEmpty)
                                        OutlinedButton(
                                          style: _outlinedBlack,
                                          onPressed: _sending
                                              ? null
                                              : () => setState(() {
                                                    _picked.clear();
                                                    _pickedBytes.clear();
                                                  }),
                                          child: const Text('مسح الصور'),
                                        ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                            // الأوفرلاي يُحقن في Overlay.of(context)
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
