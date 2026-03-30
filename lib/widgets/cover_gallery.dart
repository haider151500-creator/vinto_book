// cover_gallery.dart — عارض وإدارة صور الغلاف مع تاريخ، رفع جديد، وتوليد منشور تحديث
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class CoverGalleryScreen extends StatefulWidget {
  static const route = '/profile/cover_gallery';

  /// userId المستهدف. إن تُرك null سيُستخدم المستخدم الحالي.
  final String? userId;

  const CoverGalleryScreen({super.key, this.userId});

  @override
  State<CoverGalleryScreen> createState() => _CoverGalleryScreenState();
}

class _CoverGalleryScreenState extends State<CoverGalleryScreen> {
  final _sb = Supabase.instance.client;
  final _picker = ImagePicker();

  String? _targetId;
  bool _loading = true;
  String? _error;

  List<Map<String, dynamic>> _rows = []; // id, url, caption, created_at
  String? _currentCover; // من profiles.cover_url

  // بحث دقيق داخل عناوين/أوصاف الصور
  final _searchCtrl = TextEditingController();
  String _q = '';

  bool get _isMe {
    final me = _sb.auth.currentUser?.id;
    final target = _targetId;
    return me != null && target == me;
  }

  @override
  void initState() {
    super.initState();
    _searchCtrl.addListener(() {
      final s = _searchCtrl.text.trim();
      if (s != _q) setState(() => _q = s);
    });
    _init();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _init() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final me = _sb.auth.currentUser?.id;
      if (me == null) throw 'لم يتم تسجيل الدخول';
      _targetId = widget.userId ?? me;
      await Future.wait([_loadCurrent(), _loadHistory()]);
    } catch (e) {
      _error = e.toString();
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _loadCurrent() async {
    final row = await _sb
        .from('profiles')
        .select('cover_url')
        .eq('id', _targetId!)
        .maybeSingle();
    _currentCover = row?['cover_url'] as String?;
  }

  Future<void> _loadHistory() async {
    final res = await _sb
        .from('cover_photos')
        .select('id,url,caption,created_at')
        .eq('user_id', _targetId!)
        .order('created_at', ascending: false);
    _rows = (res as List).cast<Map<String, dynamic>>();
  }

  // ============== رفع غلاف جديد + توليد منشور ==============
  Future<void> _addNewCover() async {
    if (!_isMe) return;
    try {
      final img = await _picker.pickImage(source: ImageSource.gallery, imageQuality: 92);
      if (img == null) return;

      final cap = await _promptForCaption('أضف وصفًا لصورة الغلاف (اختياري)');
      await _saveCover(_targetId!, img, caption: cap);
    } catch (e) {
      _snack('تعذّر رفع الغلاف: $e');
    }
  }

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
    return ok == true ? (ctrl.text.trim().isEmpty ? null : ctrl.text.trim()) : null;
  }

  Future<void> _saveCover(String uid, XFile file, {String? caption}) async {
    final path = 'covers/$uid/${DateTime.now().microsecondsSinceEpoch}.jpg';
    final bytes = await file.readAsBytes();
    await _sb.storage.from('covers').uploadBinary(
      path,
      bytes as Uint8List,
      fileOptions: const FileOptions(upsert: false, contentType: 'image/jpeg'),
    );
    final url = _sb.storage.from('covers').getPublicUrl(path);

    try {
      await _sb.from('cover_photos').insert({
        'user_id': uid,
        'url': url,
        'caption': caption,
        'created_at': DateTime.now().toUtc().toIso8601String(),
      });
    } catch (_) {}

    await _sb.from('profiles').update({'cover_url': url, 'cover_align_y': 0.0}).eq('id', uid);

    await _createUpdatePost(type: 'cover_update', img: url);

    await Future.wait([_loadCurrent(), _loadHistory()]);
    if (mounted) setState(() {});
  }

  Future<void> _createUpdatePost({required String type, required String img}) async {
    try {
      final uid = _sb.auth.currentUser!.id;
      final meRow = await _sb.from('profiles').select('name,friends_only_profile').eq('id', uid).maybeSingle();
      final name = (meRow?['name'] as String?)?.trim();
      final meName = (name == null || name.isEmpty) ? 'المستخدم' : name;
      final friendsOnly = (meRow?['friends_only_profile'] as bool?) ?? false;
      final privacy = friendsOnly ? 'friends' : 'public';

      final text = (type == 'cover_update')
          ? 'قام $meName بتحديث صورة الغلاف'
          : 'قام $meName بتحديث صورته';

      await _sb.from('posts').insert({
        'author_id': uid,
        'content': text,
        'image_url': img,
        'media_urls': [img],
        'privacy': privacy,
        'created_at': DateTime.now().toUtc().toIso8601String(),
      });
    } catch (_) {
      // تجاهل أخطاء الأعمدة إن لم تكن موجودة لديك
    }
  }

  // ============== عمليات على صورة في السجل ==============
  Future<void> _setAsCurrent(Map row) async {
    if (!_isMe) return;
    final url = row['url'] as String?;
    if (url == null) return;
    try {
      await _sb.from('profiles').update({'cover_url': url}).eq('id', _targetId!);
      _currentCover = url;
      if (mounted) setState(() {});
      _snack('تم تعيين غلافك الحالي');
    } catch (e) {
      _snack('تعذّر التعيين: $e');
    }
  }

  Future<void> _editCaption(Map row) async {
    if (!_isMe) return;
    final cap0 = row['caption'] as String?;
    final ctrl = TextEditingController(text: cap0 ?? '');
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('تعديل وصف الغلاف'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          maxLines: 3,
          decoration: const InputDecoration(hintText: 'أدخل وصفًا مختصرًا'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('حفظ')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await _sb.from('cover_photos').update({'caption': ctrl.text.trim().isEmpty ? null : ctrl.text.trim()}).eq('id', row['id']);
      await _loadHistory();
      if (mounted) setState(() {});
    } catch (e) {
      _snack('تعذّر الحفظ: $e');
    }
  }

  Future<void> _deleteRow(Map row) async {
    if (!_isMe) return;
    final id = row['id'] as String?;
    if (id == null) return;

    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('حذف صورة غلاف؟'),
        content: const Text('سيتم حذفها من السجل ولن يؤثر ذلك على الغلاف الحالي ما لم تكن هي نفسها.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('حذف')),
        ],
      ),
    );
    if (ok != true) return;

    try {
      await _sb.from('cover_photos').delete().eq('id', id);
      await _loadHistory();
      if (mounted) setState(() {});
    } catch (e) {
      _snack('تعذّر الحذف: $e');
    }
  }

  // ============== عارض صفحة كاملة (PageView) ==============
  void _openViewer(int initialIndex, List<Map<String, dynamic>> rows) {
    final controller = PageController(initialPage: initialIndex);
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (_) => Directionality(
        textDirection: TextDirection.rtl,
        child: SafeArea(
          child: StatefulBuilder(
            builder: (ctx, setS) {
              int idx = initialIndex;
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ListTile(
                    leading: const Icon(Icons.image_outlined),
                    title: const Text('صور الغلاف'),
                    trailing: IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: () => Navigator.pop(ctx),
                    ),
                  ),
                  AspectRatio(
                    aspectRatio: 16 / 9,
                    child: PageView.builder(
                      controller: controller,
                      onPageChanged: (i) => setS(() => idx = i),
                      itemCount: rows.length,
                      itemBuilder: (_, i) {
                        final url = rows[i]['url'] as String?;
                        return InteractiveViewer(
                          minScale: .8,
                          maxScale: 4,
                          child: url != null
                              ? Image.network(url, fit: BoxFit.contain)
                              : const Center(child: Icon(Icons.broken_image_outlined, size: 48)),
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 8),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16.0),
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: Text(
                        (rows[idx]['caption'] as String?)?.trim().isNotEmpty == true
                            ? rows[idx]['caption'] as String
                            : 'بدون وصف',
                        style: Theme.of(ctx).textTheme.bodyMedium,
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (_isMe)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                      child: Row(
                        children: [
                          OutlinedButton.icon(
                            onPressed: () => _setAsCurrent(rows[idx]),
                            icon: const Icon(Icons.check_circle_outline),
                            label: const Text('تعيين الحالية'),
                          ),
                          const SizedBox(width: 8),
                          OutlinedButton.icon(
                            onPressed: () => _editCaption(rows[idx]),
                            icon: const Icon(Icons.edit_outlined),
                            label: const Text('تعديل الوصف'),
                          ),
                          const SizedBox(width: 8),
                          TextButton.icon(
                            onPressed: () => _deleteRow(rows[idx]),
                            icon: const Icon(Icons.delete_outline, color: Colors.red),
                            label: const Text('حذف', style: TextStyle(color: Colors.red)),
                          ),
                        ],
                      ),
                    ),
                  const SizedBox(height: 8),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  // ============== أدوات ==============
  void _snack(String m) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
  }

  List<Map<String, dynamic>> get _filtered {
    if (_q.isEmpty) return _rows;
    final s = _q.toLowerCase();
    return _rows.where((r) {
      final cap = (r['caption'] as String?) ?? '';
      return cap.toLowerCase().contains(s);
    }).toList();
  }

  // ============== عرض الواجهة ==============
  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('صور الغلاف'),
          actions: [
            if (_isMe)
              IconButton(
                tooltip: 'رفع غلاف جديد',
                onPressed: _addNewCover,
                icon: const Icon(Icons.add_photo_alternate_outlined),
              ),
          ],
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(64),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              child: TextField(
                controller: _searchCtrl,
                decoration: InputDecoration(
                  hintText: 'ابحث في أوصاف صور الغلاف…',
                  prefixIcon: const Icon(Icons.search),
                  suffixIcon: _q.isEmpty
                      ? null
                      : IconButton(
                          icon: const Icon(Icons.clear),
                          onPressed: () => _searchCtrl.clear(),
                        ),
                  border: const OutlineInputBorder(),
                ),
              ),
            ),
          ),
        ),
        floatingActionButton: _isMe
            ? FloatingActionButton.extended(
                onPressed: _addNewCover,
                icon: const Icon(Icons.cloud_upload_outlined),
                label: const Text('غلاف جديد'),
              )
            : null,
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : _error != null
                ? Center(child: Text('خطأ: $_error'))
                : _rows.isEmpty
                    ? const Center(child: Text('لا توجد صور غلاف بعد'))
                    : GridView.builder(
                        padding: const EdgeInsets.all(12),
                        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 3,
                          mainAxisSpacing: 8,
                          crossAxisSpacing: 8,
                        ),
                        itemCount: _filtered.length,
                        itemBuilder: (_, i) {
                          final r = _filtered[i];
                          final url = r['url'] as String?;
                          final isCurrent = url != null && url == _currentCover;
                          return InkWell(
                            onTap: () => _openViewer(i, _filtered),
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                if (url != null)
                                  Hero(
                                    tag: 'cover_$i',
                                    child: Image.network(url, fit: BoxFit.cover),
                                  )
                                else
                                  const ColoredBox(color: Colors.black12),
                                if (isCurrent)
                                  Positioned(
                                    right: 6,
                                    top: 6,
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: Colors.black54,
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: const Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(Icons.check, size: 14, color: Colors.white),
                                          SizedBox(width: 4),
                                          Text('الحالي', style: TextStyle(color: Colors.white, fontSize: 12)),
                                        ],
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          );
                        },
                      ),
      ),
    );
  }
}
