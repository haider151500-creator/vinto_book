// lib/screens/posts/post_views_screen.dart
//
// شاشة تعرض المستخدمين الذين شاهدوا منشورًا معيّنًا.
// - تعمل كـ BottomSheet بحجم صغير
// - تقرأ postId من الـ arguments أو من الـ constructor.
// - تحميل مجمّع: views -> profiles (اسم + صورة).
// - Realtime: أي مشاهدة جديدة تُضاف مباشرة.
// - بحث بالاسم.
// - وقت آخر مشاهدة (تقريبي "منذ …").
//
// المتطلبات:
// جدول views(post_id uuid, user_id uuid, created_at timestamptz)
// جدول profiles(id uuid, name text, avatar_url text)

import 'dart:async';
import 'dart:collection';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class PostViewsScreen extends StatefulWidget {
  final String? postId;
  final ScrollController? scrollController;
  
  const PostViewsScreen({
    super.key, 
    this.postId,
    this.scrollController,
  });

  @override
  State<PostViewsScreen> createState() => _PostViewsScreenState();

  // ✅ دالة مساعدة لعرض PostViewsScreen كـ BottomSheet
  static Future<void> showAsSheet(BuildContext context, String postId) {
    return showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => DraggableScrollableSheet(
        initialChildSize: 0.7,
        minChildSize: 0.5,
        maxChildSize: 0.9,
        expand: false,
        builder: (context, scrollController) {
          return Container(
            decoration: BoxDecoration(
              color: Colors.grey[900],
              borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
              border: Border.all(
                color: Colors.blue.withOpacity(0.3),
                width: 0.5,
              ),
            ),
            child: ClipRRect(
              borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
              child: PostViewsScreen(
                postId: postId,
                scrollController: scrollController,
              ),
            ),
          );
        },
      ),
    );
  }
}

class _PostViewsScreenState extends State<PostViewsScreen> {
  final _sb = Supabase.instance.client;

  String? _postId;
  bool _loading = true;
  String? _error;

  final TextEditingController _search = TextEditingController();
  String _q = '';

  // user_id -> last_seen
  final Map<String, DateTime> _lastSeenByUser = {};
  // user_id -> profile
  final Map<String, Map<String, dynamic>> _profiles = {};

  RealtimeChannel? _rt;

  List<_Viewer> get _viewers {
    final list = <_Viewer>[];
    for (final id in _lastSeenByUser.keys) {
      final p = _profiles[id];
      final seen = _lastSeenByUser[id]!;
      final name = ((p?['name'] ?? '') as String).trim();
      list.add(
        _Viewer(
          id: id,
          name: name.isEmpty ? 'مستخدم' : name,
          avatarUrl: p?['avatar_url'] as String?,
          lastSeen: seen,
        ),
      );
    }
    // الأحدث أولًا
    list.sort((a, b) => b.lastSeen.compareTo(a.lastSeen));
    // بحث
    if (_q.isNotEmpty) {
      return list
          .where((v) => v.name.toLowerCase().contains(_q.toLowerCase()))
          .toList();
    }
    return list;
  }

  @override
  void initState() {
    super.initState();
    _search.addListener(() {
      final v = _search.text.trim();
      if (v != _q) setState(() => _q = v);
    });
    
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _postId = widget.postId;
      if (_postId != null) {
        _load();
        _subscribe(_postId!);
      }
    });
  }

  @override
  void dispose() {
    _search.dispose();
    if (_rt != null) _sb.removeChannel(_rt!);
    super.dispose();
  }

  Future<void> _load() async {
    if (_postId == null) return;
    if (!mounted) return;
    
    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      // 1) اجلب المشاهدات (نكتفي بآخر 2000 لتقليل الضغط)
      final rows = await _sb
          .from('views')
          .select('user_id, created_at')
          .eq('post_id', _postId!)
          .order('created_at', ascending: false)
          .limit(2000);

      _lastSeenByUser.clear();
      for (final r in (rows as List)) {
        final m = Map<String, dynamic>.from(r as Map);
        final uid = (m['user_id'] ?? '').toString();
        final dt = DateTime.tryParse('${m['created_at']}');
        if (uid.isEmpty || dt == null) continue;
        // خزّن الأحدث لكل مستخدم
        final prev = _lastSeenByUser[uid];
        if (prev == null || dt.isAfter(prev)) {
          _lastSeenByUser[uid] = dt;
        }
      }

      // 2) اجلب ملفاتهم الشخصية دفعة واحدة (دفعات 200 للسلامة)
      _profiles.clear();
      final ids = _lastSeenByUser.keys.toList(growable: false);
      const batch = 200;
      for (int i = 0; i < ids.length; i += batch) {
        final part = ids.sublist(i, (i + batch > ids.length) ? ids.length : i + batch);
        final profs = await _sb
            .from('profiles')
            .select('id, name, avatar_url')
            .inFilter('id', part);
        for (final p in (profs as List)) {
          final m = Map<String, dynamic>.from(p as Map);
          final id = (m['id'] ?? '').toString();
          if (id.isNotEmpty) _profiles[id] = m;
        }
      }

      if (!mounted) return;
      setState(() => _loading = false);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  void _subscribe(String postId) {
    if (_rt != null) _sb.removeChannel(_rt!);
    _rt = _sb
        .channel('post_views_$postId')
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'public',
          table: 'views',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'post_id',
            value: postId,
          ),
          callback: (payload) async {
            final uid = (payload.newRecord['user_id'] ?? '').toString();
            final ts = DateTime.tryParse('${payload.newRecord['created_at']}') ?? DateTime.now();
            if (uid.isEmpty) return;

            // حدّث آخر مشاهدة
            final prev = _lastSeenByUser[uid];
            if (prev == null || ts.isAfter(prev)) {
              _lastSeenByUser[uid] = ts;
            }

            // حمّل بروفايله إن لم يكن موجودًا
            if (!_profiles.containsKey(uid)) {
              try {
                final prof = await _sb
                    .from('profiles')
                    .select('id,name,avatar_url')
                    .eq('id', uid)
                    .maybeSingle();
                if (prof != null) {
                  _profiles[uid] = Map<String, dynamic>.from(prof as Map);
                }
              } catch (_) {}
            }
            if (mounted) setState(() {});
          },
        )
        .subscribe();
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Column(
        children: [
          // رأس الـ BottomSheet
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.grey[900],
              borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'المشاهدات',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close, color: Colors.white),
                  onPressed: () => Navigator.pop(context),
                ),
              ],
            ),
          ),
          
          // المحتوى
          Expanded(
            child: _buildBody(),
          ),
        ],
      ),
    );
  }

  Widget _buildBody() {
    if (_postId == null) {
      return const Center(child: Text('لا يوجد postId'));
    }
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return Center(child: Text('خطأ: $_error'));
    }

    final list = _viewers;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 6),
          child: TextField(
            controller: _search,
            decoration: InputDecoration(
              hintText: 'ابحث باسم المشاهد…',
              hintStyle: const TextStyle(color: Colors.grey),
              prefixIcon: const Icon(Icons.search, color: Colors.grey),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: BorderSide(color: Colors.grey.shade800),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: BorderSide(color: Colors.grey.shade800),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: const BorderSide(color: Colors.blue),
              ),
              filled: true,
              fillColor: Colors.grey.shade900,
            ),
            style: const TextStyle(color: Colors.white),
          ),
        ),
        Expanded(
          child: list.isEmpty
              ? const Center(
                  child: Text(
                    'لا توجد مشاهدات حتى الآن',
                    style: TextStyle(color: Colors.white),
                  ),
                )
              : ListView.separated(
                  controller: widget.scrollController,
                  padding: const EdgeInsets.fromLTRB(8, 8, 8, 12),
                  itemBuilder: (_, i) {
                    final v = list[i];
                    return ListTile(
                      leading: CircleAvatar(
                        radius: 22,
                        backgroundColor: Colors.grey.shade800,
                        backgroundImage: (v.avatarUrl != null && v.avatarUrl!.isNotEmpty)
                            ? NetworkImage(v.avatarUrl!)
                            : null,
                        child: (v.avatarUrl == null || v.avatarUrl!.isEmpty)
                            ? const Icon(Icons.person, color: Colors.white)
                            : null,
                      ),
                      title: Text(
                        v.name,
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        'آخر مشاهدة: ${_timeAgo(v.lastSeen)}',
                        style: const TextStyle(color: Colors.grey),
                      ),
                      onTap: () {
                        Navigator.pop(context); // إغلاق الـ BottomSheet
                        Navigator.of(context).pushNamed('/profile', arguments: v.id);
                      },
                    );
                  },
                  separatorBuilder: (_, __) => Divider(
                    height: 1,
                    color: Colors.grey.shade800,
                  ),
                  itemCount: list.length,
                ),
        ),
      ],
    );
  }

  String _timeAgo(DateTime dt) {
    final now = DateTime.now();
    final diff = now.difference(dt);
    if (diff.inSeconds < 60) return 'منذ ثوانٍ';
    if (diff.inMinutes < 60) return 'منذ ${diff.inMinutes} دقيقة';
    if (diff.inHours < 24) return 'منذ ${diff.inHours} ساعة';
    if (diff.inDays < 7) return 'منذ ${diff.inDays} يوم';
    final m = (diff.inDays / 30).floor();
    if (m < 12) return 'منذ $m شهر';
    final y = (diff.inDays / 365).floor();
    return 'منذ $y سنة';
  }
}

class _Viewer {
  final String id;
  final String name;
  final String? avatarUrl;
  final DateTime lastSeen;
  _Viewer({required this.id, required this.name, required this.avatarUrl, required this.lastSeen});
}