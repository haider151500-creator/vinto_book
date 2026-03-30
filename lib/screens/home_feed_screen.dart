import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:image_picker/image_picker.dart'; // ✅ للقصص وإنشاء منشور
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data'; // ✅ لعرض الصور المختارة من الكاميرا/الاستوديو بـ Image.file

import '../widgets/post_card.dart';
import '../widgets/notification_bell.dart';
import '../providers/notifications_provider.dart';
import '../widgets/stories_bar.dart'; // ← شريط القصص

class HomeFeedScreen extends StatefulWidget {
  const HomeFeedScreen({super.key});

  @override
  State<HomeFeedScreen> createState() => _HomeFeedScreenState();
}

class _HomeFeedScreenState extends State<HomeFeedScreen> {
  final _search = TextEditingController();
  final _sb = Supabase.instance.client;

  // قائمة المنشورات المعروضة + نسخة مفلترة للبحث
  List<Map<String, dynamic>> _posts = [];
  List<Map<String, dynamic>> _filtered = [];

  // حالة تحميل أولي/أخطاء
  bool _loading = false;
  String? _error;

  // ✅ للقصص
  final _picker = ImagePicker();
  bool _addingStory = false;

  // ✅ التمرير اللامتناهي
  final ScrollController _scroll = ScrollController();
  static const int _pageSize = 20;
  int _page = 0;
  bool _isLoadingMore = false;
  bool _hasMore = true;

  @override
  void initState() {
    super.initState();

    // إشعارات
    Future.microtask(() {
      final n = context.read<NotificationsProvider>();
      n.init();
    });

    // مراقبة نهاية القائمة للتحميل التلقائي
    _scroll.addListener(_maybeLoadMore);

    _bootstrapFeed();
  }

  @override
  void dispose() {
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _bootstrapFeed() async {
    final uid = _sb.auth.currentUser?.id;
    if (uid == null) {
      // وضع تجريبي بدون تسجيل دخول
      setState(() {
        _posts = [
          {
            'id': 'p1',
            'authorId': 'u1',
            'authorName': 'حيدر الزبيدي',
            'authorAvatarUrl': '',
            'content': 'أول منشور ✅',
            'mediaUrl': '',
            'createdAt': DateTime.now().subtract(const Duration(hours: 1)),
          },
          {
            'id': 'p2',
            'authorId': 'u2',
            'authorName': 'علي',
            'authorAvatarUrl': '',
            'content': 'صباح الخير 🌞',
            'mediaUrl': '',
            'createdAt': DateTime.now().subtract(const Duration(hours: 2)),
          },
        ];
        _filtered = List.of(_posts);
        _hasMore = false; // لا مزيد في الوضع التجريبي
      });
      return;
    }

    // تحميل الصفحة الأولى
    await _fetchFeedFromSupabase(uid, reset: true);
  }

  /// تحميل منشورات من Supabase مع دعم الصفحات
  Future<void> _fetchFeedFromSupabase(String uid, {bool reset = false}) async {
    if (reset) {
      setState(() {
        _loading = true;
        _error = null;
        _page = 0;
        _hasMore = true;
        _posts.clear();
        _filtered.clear();
      });
    }

    if (!_hasMore && !reset) return;

    try {
      if (!reset) setState(() => _isLoadingMore = true);

      // ids الأصدقاء
      final sent = await _sb
          .from('friend_requests')
          .select('receiver_id')
          .eq('sender_id', uid)
          .eq('status', 'accepted');

      final received = await _sb
          .from('friend_requests')
          .select('sender_id')
          .eq('receiver_id', uid)
          .eq('status', 'accepted');

      final friends = <String>{};
      for (final r in (sent as List)) friends.add(r['receiver_id'] as String);
      for (final r in (received as List)) friends.add(r['sender_id'] as String);

      final authorIds = <String>{uid, ...friends}.toList();

      // صفحة من posts
      final from = _page * _pageSize;
      final to = from + _pageSize - 1;

      final postsRes = await _sb
          .from('posts')
          .select('id, author_id, content, media_url, created_at')
          .in_('author_id', authorIds)
          .order('created_at', ascending: false)
          .range(from, to);

      final pagePosts = List<Map<String, dynamic>>.from(postsRes as List);

      // نجلب بروفايلات هذه الصفحة فقط
      final profileIds =
          pagePosts.map((p) => p['author_id'] as String).toSet().toList();
      Map<String, Map<String, dynamic>> profilesById = {};
      if (profileIds.isNotEmpty) {
        final profRes = await _sb
            .from('profiles')
            .select('id, name, avatar_url')
            .in_('id', profileIds);
        for (final m in (profRes as List)) {
          final mm = Map<String, dynamic>.from(m);
          profilesById[mm['id'] as String] = mm;
        }
      }

      final built = pagePosts.map((p) {
        final authorId = p['author_id'] as String;
        final prof = profilesById[authorId];
        return {
          'id': p['id'],
          'authorId': authorId,
          'authorName': (prof?['name'] as String?)?.trim().isNotEmpty == true
              ? prof!['name']
              : 'مستخدم',
          'authorAvatarUrl': prof?['avatar_url'] as String? ?? '',
          'content': (p['content'] as String?) ?? '',
          'mediaUrl': (p['media_url'] as String?) ?? '',
          'createdAt':
              DateTime.tryParse(p['created_at'] as String) ?? DateTime.now(),
        };
      }).toList();

      setState(() {
        _posts.addAll(built);
        // إعادة تطبيق البحث الحالي إن وُجد
        if (_search.text.trim().isEmpty) {
          _filtered = List.of(_posts);
        } else {
          _runSearch(_search.text);
        }
        _hasMore = built.length == _pageSize;
        if (_hasMore) _page += 1;
      });
    } catch (e) {
      setState(() => _error = e.toString());
    } finally {
      if (reset) {
        if (mounted) setState(() => _loading = false);
      } else {
        if (mounted) setState(() => _isLoadingMore = false);
      }
    }
  }

  void _runSearch(String q) {
    if (q.isEmpty) {
      setState(() => _filtered = List.of(_posts));
      return;
    }
    final lq = q.toLowerCase();
    setState(() {
      _filtered = _posts.where((p) {
        final text = (p['content'] as String).toLowerCase();
        final name = (p['authorName'] as String).toLowerCase();
        return text.contains(lq) || name.contains(lq);
      }).toList();
    });
  }

  // ===================== إضافة قصة (Stories) =====================
  Future<void> _addStory() async {
    final uid = _sb.auth.currentUser?.id;
    if (uid == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('يلزم تسجيل الدخول لإضافة قصة')),
      );
      return;
    }

    // اختيار المصدر: كاميرا أم استوديو
    final src = await showModalBottomSheet<ImageSource?>(
      context: context,
      builder: (_) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_library),
              title: const Text('اختيار من الاستوديو'),
              onTap: () => Navigator.pop(context, ImageSource.gallery),
            ),
            ListTile(
              leading: const Icon(Icons.photo_camera),
              title: const Text('التقاط من الكاميرا'),
              onTap: () => Navigator.pop(context, ImageSource.camera),
            ),
          ],
        ),
      ),
    );
    if (src == null) return;

    try {
      setState(() => _addingStory = true);

      final picked = await _picker.pickImage(source: src, imageQuality: 90);
      if (picked == null) return;

      final bytes = await picked.readAsBytes();
      final uid = _sb.auth.currentUser!.id;
      final ts = DateTime.now().millisecondsSinceEpoch;
      final path = 'stories/$uid/$ts.jpg';

      await _sb.storage.from('stories').uploadBinary(
            path,
            bytes,
            fileOptions: const FileOptions(
              upsert: true,
              contentType: 'image/jpeg',
            ),
          );

      final publicUrl = _sb.storage.from('stories').getPublicUrl(path);

      // إنشاء سجل القصة مدة 24 ساعة
      final expiresAt =
          DateTime.now().add(const Duration(hours: 24)).toIso8601String();

      await _sb.from('stories').insert({
        'user_id': uid,
        'media_url': publicUrl,
        'expires_at': expiresAt,
      });

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('تم نشر القصة ✅')),
        );
        Navigator.of(context).pushNamed('/story_viewer', arguments: {
          'userId': uid,
          'userName': 'قصتي',
        });
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذّر نشر القصة: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _addingStory = false);
    }
  }
  // ===============================================================

  // ===================== إنشاء منشور (Composer) ==================
  Future<void> _openCreatePost() async {
    final uid = _sb.auth.currentUser?.id;
    if (uid == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('يلزم تسجيل الدخول لنشر منشور')),
      );
      return;
    }

    await showModalBottomSheet<bool>(
      isScrollControlled: true,
      context: context,
      builder: (_) => _CreatePostSheet(onPosted: () async {
        // بعد النشر، أعِد التحميل من البداية لتظهر أحدث منشور
        await _fetchFeedFromSupabase(uid, reset: true);
      }),
    );
  }
  // ===============================================================

  // =================== التمرير اللامتناهي ========================
  void _maybeLoadMore() {
    if (_isLoadingMore || !_hasMore) return;
    if (!_scroll.hasClients) return;

    final threshold = 600; // px قبل نهاية القائمة
    final pos = _scroll.position;
    if (pos.extentAfter < threshold) {
      final uid = _sb.auth.currentUser?.id;
      if (uid != null) {
        _fetchFeedFromSupabase(uid, reset: false);
      }
    }
  }
  // ===============================================================

  Future<void> _refresh() async {
    final uid = _sb.auth.currentUser?.id;
    if (uid != null) {
      await _fetchFeedFromSupabase(uid, reset: true);
    } else {
      await Future<void>.delayed(const Duration(milliseconds: 400));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('آخر المنشورات'),
          actions: [
            // ✅ زر إضافة قصة
            IconButton(
              tooltip: 'إضافة قصة',
              onPressed: _addingStory ? null : _addStory,
              icon: _addingStory
                  ? const SizedBox(
                      height: 20, width: 20, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.photo_camera_outlined),
            ),
            IconButton(
              tooltip: 'طلبات الصداقة',
              onPressed: () => Navigator.of(context).pushNamed('/friends/requests'),
              icon: const Icon(Icons.group_add_outlined),
            ),
            const NotificationBell(),
          ],
        ),
        body: Column(
          children: [
            // ✅ شريط القصص أعلى الخلاصة
            const StoriesBar(),

            Padding(
              padding: const EdgeInsets.all(8),
              child: TextField(
                controller: _search,
                onChanged: _runSearch,
                decoration: const InputDecoration(
                  hintText: 'ابحث في المنشورات…',
                  prefixIcon: Icon(Icons.search),
                  border: OutlineInputBorder(),
                ),
              ),
            ),

            if (_loading)
              const Expanded(child: Center(child: CircularProgressIndicator()))
            else if (_error != null)
              Expanded(child: Center(child: Text('خطأ: $_error')))
            else
              Expanded(
                child: RefreshIndicator(
                  onRefresh: _refresh,
                  child: ListView.builder(
                    controller: _scroll,
                    itemCount: _filtered.length + (_isLoadingMore ? 1 : 0),
                    itemBuilder: (ctx, i) {
                      if (_isLoadingMore && i == _filtered.length) {
                        return const Padding(
                          padding: EdgeInsets.symmetric(vertical: 16),
                          child: Center(child: CircularProgressIndicator()),
                        );
                      }
                      final p = _filtered[i];
                      final postId = p['id'] as String;
                      return PostCard(
                        postId: postId,
                        authorId: p['authorId'],
                        authorName: p['authorName'],
                        authorAvatarUrl: p['authorAvatarUrl'],
                        content: p['content'],
                        mediaUrl: (p['mediaUrl'] as String?)?.isNotEmpty == true
                            ? p['mediaUrl']
                            : null,
                        createdAt: p['createdAt'] as DateTime,
                        // ✅ إزالة البطاقة محليًا بعد الحذف
                        onDeleted: () {
                          setState(() {
                            _posts.removeWhere((e) => e['id'] == postId);
                            _runSearch(_search.text);
                          });
                        },
                      );
                    },
                  ),
                ),
              ),
          ],
        ),

        // ✅ زر "نشر" عائم
        floatingActionButton: FloatingActionButton.extended(
          onPressed: _openCreatePost,
          icon: const Icon(Icons.edit),
          label: const Text('نشر'),
        ),
      ),
    );
  }
}

/// BottomSheet بسيط لإنشاء منشور (نص + صور متعددة)
class _CreatePostSheet extends StatefulWidget {
  final Future<void> Function() onPosted;
  const _CreatePostSheet({required this.onPosted});

  @override
  State<_CreatePostSheet> createState() => _CreatePostSheetState();
}

class _CreatePostSheetState extends State<_CreatePostSheet> {
  final _txt = TextEditingController();
  final _sb = Supabase.instance.client;
  final _picker = ImagePicker();

  final List<XFile> _images = [];
  bool _busy = false;

  @override
  void dispose() {
    _txt.dispose();
    super.dispose();
  }

  Future<void> _pickFromGallery() async {
    final picked = await _picker.pickMultiImage(imageQuality: 90);
    if (picked.isNotEmpty) {
      setState(() => _images.addAll(picked));
    }
  }

  Future<void> _pickFromCamera() async {
    final f = await _picker.pickImage(source: ImageSource.camera, imageQuality: 90);
    if (f != null) setState(() => _images.add(f));
  }

  Future<void> _publish() async {
    final uid = _sb.auth.currentUser?.id;
    if (uid == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('يلزم تسجيل الدخول')),
      );
      return;
    }

    final text = _txt.text.trim();
    if (text.isEmpty && _images.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('أدخل نصًا أو اختر صورًا')),
      );
      return;
    }

    setState(() => _busy = true);

    try {
      // رفع الصور (إن وُجدت)
      final urls = <String>[];
      for (var i = 0; i < _images.length; i++) {
        final bytes = await _images[i].readAsBytes();
        final ts = DateTime.now().millisecondsSinceEpoch;
        final path = 'posts/$uid/${ts}_$i.jpg';
        await _sb.storage.from('posts').uploadBinary(
              path,
              bytes,
              fileOptions: const FileOptions(
                upsert: true,
                contentType: 'image/jpeg',
              ),
            );
        final url = _sb.storage.from('posts').getPublicUrl(path);
        urls.add(url);
      }

      final mediaValue = urls.isEmpty ? null : jsonEncode(urls);

      await _sb.from('posts').insert({
        'author_id': uid,
        'content': text.isEmpty ? null : text,
        'media_url': mediaValue,
      });

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('تم نشر المنشور ✅')),
        );
      }

      await widget.onPosted();
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('تعذّر النشر: $e')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.of(context).viewInsets.bottom;
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Padding(
        padding: EdgeInsets.only(bottom: bottom),
        child: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('منشور جديد', style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 12),
                TextField(
                  controller: _txt,
                  maxLines: 5,
                  minLines: 2,
                  decoration: const InputDecoration(
                    hintText: 'اكتب شيئًا...',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),

                // شبكة صور مختارة
                if (_images.isNotEmpty)
                  GridView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    itemCount: _images.length,
                    gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 3, mainAxisSpacing: 6, crossAxisSpacing: 6,
                    ),
                    itemBuilder: (_, i) {
                      return FutureBuilder<Uint8List>(
  future: _images[i].readAsBytes(), // ✅ للويب
  builder: (ctx, snap) {
    if (!snap.hasData) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        Image.memory(snap.data!, fit: BoxFit.cover),
        Positioned(
          top: 4,
          left: 4,
          child: InkWell(
            onTap: () => setState(() => _images.removeAt(i)),
            child: Container(
              decoration: BoxDecoration(
                color: Colors.black54,
                borderRadius: BorderRadius.circular(12),
              ),
              padding: const EdgeInsets.all(4),
              child: const Icon(Icons.close, color: Colors.white, size: 16),
            ),
          ),
        ),
      ],
    );
  },
);
},
                          ),
                          Positioned(
                            top: 4,
                            left: 4,
                            child: InkWell(
                              onTap: () => setState(() => _images.removeAt(i)),
                              child: Container(
                                decoration: BoxDecoration(
                                  color: Colors.black54,
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                padding: const EdgeInsets.all(4),
                                child: const Icon(Icons.close, color: Colors.white, size: 16),
                              ),
                            ),
                          ),
                        ],
                      );
                    },
                  ),

                const SizedBox(height: 12),
                Row(
                  children: [
                    OutlinedButton.icon(
                      onPressed: _pickFromGallery,
                      icon: const Icon(Icons.photo_library),
                      label: const Text('الاستوديو'),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton.icon(
                      onPressed: _pickFromCamera,
                      icon: const Icon(Icons.photo_camera),
                      label: const Text('الكاميرا'),
                    ),
                    const Spacer(),
                    ElevatedButton.icon(
                      onPressed: _busy ? null : _publish,
                      icon: _busy
                          ? const SizedBox(
                              width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.send),
                      label: const Text('نشر'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
