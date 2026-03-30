import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../widgets/post_card.dart';

class SavedPostsScreen extends StatefulWidget {
  const SavedPostsScreen({super.key});

  @override
  State<SavedPostsScreen> createState() => _SavedPostsScreenState();
}

class _SavedPostsScreenState extends State<SavedPostsScreen> {
  final _sb = Supabase.instance.client;

  bool _loading = false;
  String? _error;

  final List<Map<String, dynamic>> _items = []; // posts المدموجة مع profiles
  final ScrollController _scroll = ScrollController();

  // Paging
  static const int _pageSize = 20;
  int _page = 0;
  bool _isLoadingMore = false;
  bool _hasMore = true;

  @override
  void initState() {
    super.initState();
    _fetch(reset: true);
    _scroll.addListener(_maybeLoadMore);
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _fetch({required bool reset}) async {
    final uid = _sb.auth.currentUser?.id;
    if (uid == null) {
      setState(() => _error = 'يجب تسجيل الدخول');
      return;
    }

    if (reset) {
      setState(() {
        _loading = true;
        _error = null;
        _page = 0;
        _hasMore = true;
        _items.clear();
      });
    } else {
      if (_isLoadingMore || !_hasMore) return;
      setState(() => _isLoadingMore = true);
    }

    try {
      final from = _page * _pageSize;
      final to = from + _pageSize - 1;

      // نجلب السجلات من saves مدموجة مع posts + profiles (صيغة متداخلة سليمة)
      final rows = await _sb
          .from('saves')
          .select('''
            created_at,
            posts!inner(
              id, author_id, content, media_url, created_at,
              profiles!inner(id, name, avatar_url)
            )
          ''')
          .eq('user_id', uid)
          .order('created_at', ascending: false)
          .range(from, to);

      final list = List<Map<String, dynamic>>.from(rows as List);
      final mapped = list.map((r) {
        final post = Map<String, dynamic>.from(r['posts'] as Map);
        final prof = Map<String, dynamic>.from(post['profiles'] as Map);
        return {
          'id': post['id'] as String,
          'authorId': prof['id'] as String,
          'authorName':
              (prof['name'] as String?)?.trim().isNotEmpty == true ? prof['name'] : 'مستخدم',
          'authorAvatarUrl': prof['avatar_url'] as String? ?? '',
          'content': (post['content'] as String?) ?? '',
          'mediaUrl': (post['media_url'] as String?) ?? '',
          'createdAt':
              DateTime.tryParse(post['created_at'] as String) ?? DateTime.now(),
        };
      }).toList();

      setState(() {
        _items.addAll(mapped);
        _hasMore = mapped.length == _pageSize;
        if (_hasMore) _page += 1;
      });
    } catch (e) {
      setState(() => _error = e.toString());
    } finally {
      if (reset) {
        setState(() => _loading = false);
      } else {
        setState(() => _isLoadingMore = false);
      }
    }
  }

  void _maybeLoadMore() {
    if (!_scroll.hasClients || _isLoadingMore || !_hasMore) return;
    final pos = _scroll.position;
    if (pos.extentAfter < 600) _fetch(reset: false);
  }

  Future<void> _refresh() async {
    await _fetch(reset: true);
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(title: const Text('المحفوظات')),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : _error != null
                ? Center(child: Text('خطأ: $_error'))
                : RefreshIndicator(
                    onRefresh: _refresh,
                    child: ListView.builder(
                      controller: _scroll,
                      itemCount: _items.length + (_isLoadingMore ? 1 : 0),
                      itemBuilder: (ctx, i) {
                        if (_isLoadingMore && i == _items.length) {
                          return const Padding(
                            padding: EdgeInsets.symmetric(vertical: 16),
                            child: Center(child: CircularProgressIndicator()),
                          );
                        }
                        final p = _items[i];
                        final postId = p['id'] as String;
                        return PostCard(
                          postId: postId,
                          authorId: p['authorId'] as String,
                          authorName: p['authorName'] as String,
                          authorAvatarUrl: p['authorAvatarUrl'] as String?,
                          content: p['content'] as String,
                          mediaUrl: (p['mediaUrl'] as String?)?.isNotEmpty == true
                              ? p['mediaUrl'] as String
                              : null,
                          createdAt: p['createdAt'] as DateTime,
                          // لو حُذف المنشور، نحذفه من اللستة محليًا
                          onDeleted: () {
                            setState(() {
                              _items.removeWhere((e) => e['id'] == postId);
                            });
                          },
                        );
                      },
                    ),
                  ),
      ),
    );
  }
}
