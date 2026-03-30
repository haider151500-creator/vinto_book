// lib/providers/likes_provider.dart
//
// مزوّد إعجابات متكامل:
// - تحميل عدد الإعجابات لكل منشور + هل أنا معجب.
// - دعم تحميل مجمّع لعدّة منشورات (preloadForPosts).
// - تبديل الإعجاب عبر RPC (toggle_like) مع مسار بديل (upsert/delete) عند غياب الـ RPC.
// - تحديث لحظي Realtime عبر الاشتراك على جدول likes لكل منشور (insert/delete).
// - حماية من التسريبات: unsubscribe + dispose.
// - تحديثات متفائلة مع مزامنة أخيرة من القاعدة.
//
// ملاحظات:
// - يُفترض وجود قيد فريد (post_id, user_id) على جدول likes.
// - سياسات RLS المقترحة: select للجميع، insert/delete للمالك (auth.uid()).

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class LikesProvider extends ChangeNotifier {
  final _sb = Supabase.instance.client;

  /// postId -> count
  final Map<String, int> _counts = {};
  /// postId -> i liked?
  final Map<String, bool> _mine = {};
  /// postId -> RealtimeChannel
  final Map<String, RealtimeChannel> _channels = {};

  int countOf(String postId) => _counts[postId] ?? 0;
  bool iLiked(String postId) => _mine[postId] ?? false;

  /// تحميل لِمنشور واحد.
  Future<void> loadForPost(String postId) async {
    try {
      final uid = _sb.auth.currentUser?.id;

      // احسب العدد عبر طول القائمة (لتجنّب مشاكل count/head).
      final rows = await _sb.from('likes').select('id').eq('post_id', postId);
      _counts[postId] = (rows as List).length;

      if (uid != null) {
        final mine = await _sb
            .from('likes')
            .select('id')
            .match({'post_id': postId, 'user_id': uid})
            .maybeSingle();
        _mine[postId] = mine != null;
      } else {
        _mine[postId] = false;
      }

      notifyListeners();
    } catch (e) {
      debugPrint('loadForPost likes error: $e');
    }
  }

  /// تحميل مجمّع لعدة منشورات لتقليل الاستدعاءات.
  Future<void> preloadForPosts(List<String> postIds) async {
    if (postIds.isEmpty) return;
    try {
      final unique = postIds.toSet().toList();
      final uid = _sb.auth.currentUser?.id;

      // 1) جميع إعجابات هذه المنشورات
      final all = await _sb
          .from('likes')
          .select('post_id')
          .inFilter('post_id', unique);
      final listAll = (all as List).cast<Map<String, dynamic>>();
      final counts = <String, int>{};
      for (final r in listAll) {
        final pid = r['post_id']?.toString();
        if (pid == null) continue;
        counts.update(pid, (v) => v + 1, ifAbsent: () => 1);
      }
      for (final pid in unique) {
        _counts[pid] = counts[pid] ?? 0;
      }

      // 2) إعجابات المستخدم الحالي على هذه المنشورات
      if (uid != null) {
        final mineRows = await _sb
            .from('likes')
            .select('post_id')
            .eq('user_id', uid)
            .inFilter('post_id', unique);
        final mineList = (mineRows as List).cast<Map<String, dynamic>>();
        final mineSet = mineList
            .map((e) => e['post_id']?.toString())
            .whereType<String>()
            .toSet();
        for (final pid in unique) {
          _mine[pid] = mineSet.contains(pid);
        }
      } else {
        for (final pid in unique) {
          _mine[pid] = false;
        }
      }

      notifyListeners();
    } catch (e) {
      debugPrint('preloadForPosts error: $e');
    }
  }

  /// إعجاب عبر RPC مباشرة.
  Future<void> likePost(String postId) async {
    final uid = _sb.auth.currentUser?.id;
    if (uid == null) return;
    try {
      await _sb.rpc('like_post', params: {'p_post': postId});

      // تحديث متفائل
      _mine[postId] = true;
      _counts[postId] = (_counts[postId] ?? 0) + 1;
      notifyListeners();

      // مزامنة نهائية
      await loadForPost(postId);
    } catch (e) {
      debugPrint('likePost error: $e');
      await loadForPost(postId);
    }
  }

  /// إزالة الإعجاب عبر RPC.
  Future<void> unlikePost(String postId) async {
    final uid = _sb.auth.currentUser?.id;
    if (uid == null) return;
    try {
      await _sb.rpc('unlike_post', params: {'p_post': postId});

      // تحديث متفائل
      _mine[postId] = false;
      final cur = _counts[postId] ?? 0;
      _counts[postId] = cur > 0 ? cur - 1 : 0;
      notifyListeners();

      await loadForPost(postId);
    } catch (e) {
      debugPrint('unlikePost error: $e');
      await loadForPost(postId);
    }
  }

  /// تبديل الإعجاب: يحاول RPC ثم يسقط إلى upsert/delete.
  Future<void> toggleLike(String postId) async {
    final uid = _sb.auth.currentUser?.id;
    if (uid == null) return;

    final wasLiked = _mine[postId] ?? false;

    // تحديث متفائل قبل الاتصال
    if (wasLiked) {
      _mine[postId] = false;
      _counts[postId] = (_counts[postId] ?? 0) > 0 ? (_counts[postId]! - 1) : 0;
    } else {
      _mine[postId] = true;
      _counts[postId] = (_counts[postId] ?? 0) + 1;
    }
    notifyListeners();

    try {
      final res = await _sb.rpc('toggle_like', params: {'p_post': postId});

      bool? likedFromServer;
      int? countFromServer;

      if (res is List && res.isNotEmpty && res.first is Map) {
        final m = Map<String, dynamic>.from(res.first as Map);
        if (m['liked'] is bool) likedFromServer = m['liked'] as bool;
        if (m['like_count'] is int) countFromServer = m['like_count'] as int;
        if (m['count'] is int) countFromServer = m['count'] as int;
      } else if (res is Map) {
        final m = Map<String, dynamic>.from(res);
        if (m['liked'] is bool) likedFromServer = m['liked'] as bool;
        if (m['like_count'] is int) countFromServer = m['like_count'] as int;
        if (m['count'] is int) countFromServer = m['count'] as int;
      }

      if (likedFromServer != null) {
        _mine[postId] = likedFromServer;
      }
      if (countFromServer != null) {
        _counts[postId] = countFromServer;
      }

      notifyListeners();
      await loadForPost(postId); // تأكيد نهائي
    } catch (e) {
      debugPrint('toggleLike RPC failed, fallback: $e');

      // رجوع إلى الحالة السابقة مؤقتًا ثم نفّذ مسار بديل واضح
      _mine[postId] = wasLiked;
      _counts[postId] = wasLiked
          ? (_counts[postId] ?? 0) + 1
          : ((_counts[postId] ?? 1) - 1).clamp(0, 1 << 31);
      notifyListeners();

      // مسار بديل: upsert/delete
      try {
        final existing = await _sb
            .from('likes')
            .select('post_id,user_id')
            .match({'post_id': postId, 'user_id': uid})
            .maybeSingle();

        if (existing == null) {
          await _sb
              .from('likes')
              .upsert({'post_id': postId, 'user_id': uid}, onConflict: 'post_id,user_id');
          _mine[postId] = true;
        } else {
          await _sb.from('likes').delete().match({'post_id': postId, 'user_id': uid});
          _mine[postId] = false;
        }
      } catch (ee) {
        debugPrint('toggleLike fallback error: $ee');
      } finally {
        await loadForPost(postId);
      }
    }
  }

  /// الاشتراك اللحظي لِمنشور واحد.
  void subscribe(String postId) {
    if (_channels.containsKey(postId)) return;

    final ch = _sb.channel('likes_$postId');

    ch
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'public',
          table: 'likes',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'post_id',
            value: postId,
          ),
          callback: (payload) {
            try {
              final newRow = payload.newRecord;
              if (newRow == null) return;

              // حدّث العدّاد فورًا
              _counts[postId] = (_counts[postId] ?? 0) + 1;

              // لو كان الإدراج لي أنا، عدّل حالتي
              final uid = _sb.auth.currentUser?.id;
              final rowUid = newRow['user_id']?.toString();
              if (uid != null && rowUid == uid) {
                _mine[postId] = true;
              }

              notifyListeners();
            } catch (e) {
              debugPrint('likes insert realtime parse error: $e');
            }
          },
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.delete,
          schema: 'public',
          table: 'likes',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'post_id',
            value: postId,
          ),
          callback: (payload) {
            try {
              final oldRow = payload.oldRecord;
              if (oldRow == null) return;

              final cur = _counts[postId] ?? 0;
              _counts[postId] = cur > 0 ? cur - 1 : 0;

              final uid = _sb.auth.currentUser?.id;
              final rowUid = oldRow['user_id']?.toString();
              if (uid != null && rowUid == uid) {
                _mine[postId] = false;
              }

              notifyListeners();
            } catch (e) {
              debugPrint('likes delete realtime parse error: $e');
            }
          },
        )
        .subscribe();

    _channels[postId] = ch;
  }

  /// إلغاء الاشتراك لِمنشور واحد.
  void unsubscribe(String postId) {
    final ch = _channels.remove(postId);
    if (ch != null) {
      _sb.removeChannel(ch);
    }
  }

  /// تفريغ كل القنوات عند التخلص.
  @override
  void dispose() {
    for (final ch in _channels.values) {
      _sb.removeChannel(ch);
    }
    _channels.clear();
    super.dispose();
  }
}
