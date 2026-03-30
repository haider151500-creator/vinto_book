// lib/providers/comments_provider.dart
//
// مزوّد التعليقات مع دعم الردود (Threaded Replies) + Realtime + منشن ذكي.
// الجداول المتوقعة (الأساس):
//   comments(id, post_id, user_id, body, parent_id, created_at)
//   profiles(id, name, avatar_url, username?)
//
// ملاحظات:
// - نظهر التعليقات الجذرية فقط (parent_id IS NULL).
// - لكل تعليق جذر: نحمل أول ردّين، ثم نعرض زر "عرض المزيد من الردود" لإضافة 10 كل مرة.
// - الإدراج لا يرسل user_id أبداً (يملؤه التريغر من auth.uid()).
// - المنشن: الأصدقاء والصفحات المتابعة أولاً، ثم غرباء (بحد 10). يوجد فولباكات لجداول مختلفة.

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class Comment {
  final String id;
  final String postId;
  final String userId;
  final String body;
  final DateTime createdAt;
  final String? parentId;
  final String? userName;
  final String? userAvatarUrl;

  Comment({
    required this.id,
    required this.postId,
    required this.userId,
    required this.body,
    required this.createdAt,
    this.parentId,
    this.userName,
    this.userAvatarUrl,
  });

  static String _asId(dynamic v) => v?.toString() ?? '';

  static DateTime _asDate(dynamic v) {
    if (v == null) return DateTime.now().toUtc();
    if (v is DateTime) return v.toUtc();
    if (v is String) {
      try {
        return DateTime.parse(v).toUtc();
      } catch (_) {
        return DateTime.now().toUtc();
      }
    }
    return DateTime.now().toUtc();
  }

  factory Comment.fromMap(Map<String, dynamic> m) {
    final rawBody =
        (m['body'] ?? m['content'] ?? m['text'] ?? m['message'] ?? '').toString();

    final author = _asId(
      m['user_id'] ??
          m['uid'] ??
          m['author_id'] ??
          m['profile_id'] ??
          m['owner_id'] ??
          m['created_by'],
    );

    Map<String, dynamic>? prof;
    final p = m['profiles'] ?? m['user'];
    if (p is Map) prof = Map<String, dynamic>.from(p);

    return Comment(
      id: _asId(m['id']),
      postId: _asId(m['post_id'] ?? m['postId'] ?? m['post'] ?? m['post_uuid']),
      userId: author,
      body: rawBody,
      createdAt: _asDate(m['created_at']),
      parentId: (m['parent_id'] as String?) ?? (m['parentId'] as String?),
      userName: (prof?['name'] ?? m['user_name'])?.toString(),
      userAvatarUrl: (prof?['avatar_url'] ?? m['avatar_url'])?.toString(),
    );
  }

  Comment copyWith({
    String? body,
    DateTime? createdAt,
    String? parentId,
    String? userName,
    String? userAvatarUrl,
  }) {
    return Comment(
      id: id,
      postId: postId,
      userId: userId,
      body: body ?? this.body,
      createdAt: createdAt ?? this.createdAt,
      parentId: parentId ?? this.parentId,
      userName: userName ?? this.userName,
      userAvatarUrl: userAvatarUrl ?? this.userAvatarUrl,
    );
  }
}

class CommentsProvider extends ChangeNotifier {
  final _sb = Supabase.instance.client;

  // فاحص UUID
  static final _uuidRe = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[1-5][0-9a-fA-F]{3}-[89abAB][0-9a-fA-F]{3}-[0-9a-fA-F]{12}$',
  );
  bool isValidUuid(String? s) => s != null && _uuidRe.hasMatch(s);

  bool _loading = false;
  bool get loading => _loading;

  // تعليقات جذرية لكل منشور
  final Map<String, List<Comment>> _rootsByPost = {};
  List<Comment> rootCommentsOf(String postId) => _rootsByPost[postId] ?? const [];

  final Map<String, bool> _hasMoreOlderRoots = {};
  bool hasMoreOlderRoots(String postId) => _hasMoreOlderRoots[postId] ?? true;

  // ردود لكل تعليق
  final Map<String, List<Comment>> _repliesByParent = {};
  List<Comment> repliesOf(String parentId) => _repliesByParent[parentId] ?? const [];

  final Map<String, bool> _hasMoreReplies = {};
  bool hasMoreReplies(String parentId) => _hasMoreReplies[parentId] ?? false;

  // كاش لأقدم تاريخ محمّل لكل parent لتقسيم الصفحات
  final Map<String, DateTime?> _oldestReplyDate = {};

  // Realtime
  final Map<String, RealtimeChannel> _rtChannels = {};

  // إعدادات
  int pageSizeRoots = 30;
  int firstRepliesCount = 2;
  int moreRepliesBatch = 10;

  void _ensureRootsList(String postId) {
    _rootsByPost.putIfAbsent(postId, () => []);
  }

  void _ensureRepliesList(String parentId) {
    _repliesByParent.putIfAbsent(parentId, () => []);
  }

  void _insertOrUpdateRoot(String postId, Comment c) {
    _ensureRootsList(postId);
    final list = _rootsByPost[postId]!;
    final idx = list.indexWhere((x) => x.id == c.id);
    if (idx == -1) {
      list.add(c);
    } else {
      list[idx] = c;
    }
    list.sort((a, b) => a.createdAt.compareTo(b.createdAt));
  }

  void _insertOrUpdateReply(String parentId, Comment c) {
    _ensureRepliesList(parentId);
    final list = _repliesByParent[parentId]!;
    final idx = list.indexWhere((x) => x.id == c.id);
    if (idx == -1) {
      list.add(c);
    } else {
      list[idx] = c;
    }
    list.sort((a, b) => a.createdAt.compareTo(b.createdAt));
  }

  void _removeRootById(String postId, String id) {
    final list = _rootsByPost[postId];
    if (list == null) return;
    list.removeWhere((x) => x.id == id);
  }

  void _removeReplyById(String parentId, String id) {
    final list = _repliesByParent[parentId];
    if (list == null) return;
    list.removeWhere((x) => x.id == id);
  }

  bool _isForbidden(Object e) {
    final s = e.toString().toLowerCase();
    return s.contains('403') ||
        s.contains('permission denied') ||
        s.contains('violates row-level security policy');
  }

  Future<Map<String, Map<String, String?>>> _fetchProfilesByIds(Set<String> ids) async {
    if (ids.isEmpty) return {};
    final out = <String, Map<String, String?>>{};
    final listIds = ids.toList();
    const chunk = 300;
    for (var i = 0; i < listIds.length; i += chunk) {
      final end = (i + chunk < listIds.length) ? i + chunk : listIds.length;
      final batch = listIds.sublist(i, end);
      final rows = await _sb
          .from('profiles')
          .select('id, name, avatar_url')
          .inFilter('id', batch);
      for (final r in (rows as List).cast<Map>()) {
        final id = r['id']?.toString();
        if (id == null) continue;
        out[id] = {
          'name': r['name']?.toString(),
          'avatar_url': r['avatar_url']?.toString(),
        };
      }
    }
    return out;
  }

  Future<void> _attachProfilesForList(List<Comment> list) async {
    final need = <String>{};
    for (final c in list) {
      final nameEmpty = (c.userName == null || c.userName!.isEmpty);
      final avatarEmpty = (c.userAvatarUrl == null || c.userAvatarUrl!.isEmpty);
      if ((nameEmpty || avatarEmpty) && c.userId.isNotEmpty) {
        need.add(c.userId);
      }
    }
    if (need.isEmpty) return;

    final map = await _fetchProfilesByIds(need);
    bool changed = false;
    for (var i = 0; i < list.length; i++) {
      final c = list[i];
      final p = map[c.userId];
      if (p != null) {
        list[i] = c.copyWith(userName: p['name'], userAvatarUrl: p['avatar_url']);
        changed = true;
      }
    }
    if (changed) notifyListeners();
  }

  /// يثري تعليقًا واحدًا بالبروفايل ثم يُحدّثه داخل المخزون (_roots/_replies)
  Future<void> _attachProfileForStoredComment({
    required Comment c,
    required String postId,
  }) async {
    final hasName = (c.userName != null && c.userName!.isNotEmpty);
    final hasAvatar = (c.userAvatarUrl != null && c.userAvatarUrl!.isNotEmpty);
    if (hasName && hasAvatar) return;
    if (c.userId.isEmpty) return;

    final map = await _fetchProfilesByIds({c.userId});
    final p = map[c.userId];
    if (p == null) return;

    if (c.parentId == null) {
      final list = _rootsByPost[postId];
      if (list == null) return;
      final idx = list.indexWhere((x) => x.id == c.id);
      if (idx != -1) {
        list[idx] = list[idx].copyWith(
          userName: p['name'],
          userAvatarUrl: p['avatar_url'],
        );
        notifyListeners();
      }
    } else {
      final list = _repliesByParent[c.parentId!];
      if (list == null) return;
      final idx = list.indexWhere((x) => x.id == c.id);
      if (idx != -1) {
        list[idx] = list[idx].copyWith(
          userName: p['name'],
          userAvatarUrl: p['avatar_url'],
        );
        notifyListeners();
      }
    }
  }

  // ===== جلب التعليقات الجذرية =====
  Future<List> _selectRoots({
    required String postId,
    String? ltCreatedIso,
    required int limit,
    bool ascending = true,
  }) async {
    var q = _sb.from('comments').select().eq('post_id', postId).isFilter('parent_id', null);
    if (ltCreatedIso != null) q = q.lt('created_at', ltCreatedIso);
    final rows = await q.order('created_at', ascending: ascending).limit(limit) as List;
    return rows;
  }

  Future<void> fetchRoots(String postId, {int? limit}) async {
    _loading = true;
    notifyListeners();
    try {
      if (!isValidUuid(postId)) {
        _rootsByPost[postId] = const [];
        _hasMoreOlderRoots[postId] = false;
        return;
      }
      final lim = (limit ?? pageSizeRoots).clamp(1, 200);
      final data = await _selectRoots(postId: postId, limit: lim, ascending: true);
      final list = data.map((e) => Comment.fromMap(Map<String, dynamic>.from(e as Map))).toList();

      _rootsByPost[postId] = list;
      _hasMoreOlderRoots[postId] = list.length == lim;

      await _attachProfilesForList(list);
    } catch (e) {
      debugPrint('fetchRoots error: $e');
    } finally {
      _loading = false;
      notifyListeners();
    }
  }

  Future<void> loadMoreOlderRoots(String postId, {int? limit}) async {
    try {
      if (!isValidUuid(postId)) return;
      _ensureRootsList(postId);
      final current = _rootsByPost[postId]!;
      if (current.isEmpty) {
        await fetchRoots(postId, limit: limit);
        return;
      }

      final oldestIso = current.first.createdAt.toUtc().toIso8601String();
      final lim = (limit ?? pageSizeRoots).clamp(1, 200);

      final rows = await _selectRoots(
        postId: postId,
        ltCreatedIso: oldestIso,
        limit: lim,
        ascending: true,
      );

      final more = rows.map((e) => Comment.fromMap(Map<String, dynamic>.from(e as Map))).toList();

      if (more.isEmpty) {
        _hasMoreOlderRoots[postId] = false;
      } else {
        _rootsByPost[postId] = [...more, ...current];
        await _attachProfilesForList(_rootsByPost[postId]!);
        _hasMoreOlderRoots[postId] = more.length == lim;
      }
      notifyListeners();
    } catch (e) {
      debugPrint('loadMoreOlderRoots error: $e');
    }
  }

  // ===== جلب الردود =====
  Future<List> _selectReplies({
    required String parentId,
    String? ltCreatedIso,
    required int limit,
    bool ascending = true,
  }) async {
    var q = _sb.from('comments').select().eq('parent_id', parentId);
    if (ltCreatedIso != null) q = q.lt('created_at', ltCreatedIso);
    final rows = await q.order('created_at', ascending: ascending).limit(limit) as List;
    return rows;
  }

  Future<void> fetchInitialReplies(String parentId) async {
    try {
      _ensureRepliesList(parentId);
      if (_repliesByParent[parentId]!.isNotEmpty) return; // محمّلة
      final rows = await _selectReplies(parentId: parentId, limit: firstRepliesCount, ascending: true);
      final list = rows.map((e) => Comment.fromMap(Map<String, dynamic>.from(e as Map))).toList();
      _repliesByParent[parentId] = list;
      _hasMoreReplies[parentId] = list.length == firstRepliesCount;
      _oldestReplyDate[parentId] = list.isEmpty ? null : list.first.createdAt;
      await _attachProfilesForList(_repliesByParent[parentId]!);
      notifyListeners();
    } catch (e) {
      debugPrint('fetchInitialReplies error: $e');
    }
  }

  Future<void> loadMoreReplies(String parentId, {int? batch}) async {
    try {
      _ensureRepliesList(parentId);
      final current = _repliesByParent[parentId]!;
      final oldest = _oldestReplyDate[parentId];
      final lim = (batch ?? moreRepliesBatch).clamp(1, 100);

      String? oldestIso;
      if (oldest != null) oldestIso = oldest.toUtc().toIso8601String();

      final rows = await _selectReplies(
        parentId: parentId,
        ltCreatedIso: oldestIso,
        limit: lim,
        ascending: true,
      );

      final more = rows.map((e) => Comment.fromMap(Map<String, dynamic>.from(e as Map))).toList();
      if (more.isEmpty) {
        _hasMoreReplies[parentId] = false;
      } else {
        _repliesByParent[parentId] = [...more, ...current];
        await _attachProfilesForList(_repliesByParent[parentId]!);
        _hasMoreReplies[parentId] = more.length == lim;
        _oldestReplyDate[parentId] = _repliesByParent[parentId]!.isEmpty
            ? null
            : _repliesByParent[parentId]!.first.createdAt;
      }
      notifyListeners();
    } catch (e) {
      debugPrint('loadMoreReplies error: $e');
    }
  }

  // ===== إنشاء/رد/تعديل/حذف =====
  Future<void> addComment({
    required String postId,
    required String body,
    String? parentId,
  }) async {
    try {
      final uid = _sb.auth.currentUser?.id;
      if (uid == null || uid.isEmpty) {
        throw Exception('يجب تسجيل الدخول لإضافة تعليق.');
      }
      if (!isValidUuid(postId)) {
        throw Exception('لا يمكن الإرسال: post_id غير صالح.');
      }

      final payload = <String, dynamic>{
        'post_id': postId,
        'body': body,
        'created_at': DateTime.now().toUtc().toIso8601String(),
      };
      if (parentId != null && parentId.isNotEmpty) {
        payload['parent_id'] = parentId;
      }

      final inserted = await _sb.from('comments').insert(payload).select('*').single();

      final c = Comment.fromMap(Map<String, dynamic>.from(inserted as Map));
      if (c.parentId == null) {
        _insertOrUpdateRoot(postId, c);
      } else {
        _insertOrUpdateReply(c.parentId!, c);
      }
      // ثراء البروفايل داخل القوائم المخزّنة
      await _attachProfileForStoredComment(c: c, postId: postId);

      notifyListeners();
    } catch (e) {
      if (_isForbidden(e)) {
        throw Exception('تعذّر الإضافة: صلاحيات RLS تمنع العملية (403).');
      }
      debugPrint('addComment error: $e');
      rethrow;
    }
  }

  Future<void> addReply({
    required String postId,
    required String parentId,
    required String body,
  }) {
    return addComment(postId: postId, body: body, parentId: parentId);
  }

  Future<void> updateCommentText(String postId, String commentId, String newBody) async {
    try {
      dynamic res;
      try {
        res = await _sb
            .from('comments')
            .update({'body': newBody})
            .eq('id', commentId)
            .select()
            .maybeSingle(); // يمنع 406
      } catch (_) {
        res = await _sb
            .from('comments')
            .update({'content': newBody})
            .eq('id', commentId)
            .select()
            .maybeSingle();
      }

      if (res != null) {
        if (_rootsByPost.containsKey(postId)) {
          final list = _rootsByPost[postId]!;
          final idx = list.indexWhere((c) => c.id == commentId);
          if (idx != -1) {
            list[idx] = list[idx].copyWith(body: newBody);
          }
        }
        for (final entry in _repliesByParent.entries) {
          final idx = entry.value.indexWhere((c) => c.id == commentId);
          if (idx != -1) {
            entry.value[idx] = entry.value[idx].copyWith(body: newBody);
          }
        }
        notifyListeners();
      } else {
        throw Exception('لم يتم تحديث أي سجل.');
      }
    } catch (e) {
      if (_isForbidden(e)) {
        throw Exception('تعذّر التعديل: صلاحيات RLS تمنع العملية (403).');
      }
      debugPrint('updateCommentText error: $e');
      rethrow;
    }
  }

  Future<void> deleteComment(String postId, String commentId) async {
    try {
      await _sb.from('comments').delete().eq('id', commentId);

      _removeRootById(postId, commentId);
      for (final k in _repliesByParent.keys) {
        _removeReplyById(k, commentId);
      }
      notifyListeners();
    } catch (e) {
      if (_isForbidden(e)) {
        throw Exception('تعذّر الحذف: صلاحيات RLS تمنع العملية (403).');
      }
      debugPrint('deleteComment error: $e');
    }
  }

  // ===== منشن/اقتراحات (أصدقاء + صفحات + غرباء) =====
  Future<List<Map<String, String>>> searchMentionCandidates(String query) async {
    final me = _sb.auth.currentUser?.id;
    final q = (query ?? '').trim();
    final results = <Map<String, String>>[];
    final seen = <String>{};

    // 1) أصدقاء
    final friendIds = await _tryGetFriendsIds(me);
    if (friendIds.isNotEmpty) {
      final friends = await _selectProfilesByIds(friendIds, nameFilter: q, limit: 50);
      for (final m in friends) {
        final id = (m['id'] ?? '').toString();
        if (id.isEmpty || seen.contains(id)) continue;
        seen.add(id);

        final name = (m['name'] ?? '').toString();
        final avatar = (m['avatar_url'] ?? '').toString();
        final username = (m['username'] ?? '').toString();
        final uname = username.isNotEmpty ? username : name.replaceAll(' ', '');

        results.add({
          'id': id,
          'name': name,
          'username': uname,
          'avatar_url': avatar,
          'type': 'friend',
        });
      }
    }

    // 2) صفحات تتابعها (لا نفترض دائمًا وجود username للصفحات)
    final followedPages = await _tryGetFollowedPages(me, titleFilter: q, limit: 30);
    for (final p in followedPages) {
      final id = (p['id'] ?? '').toString();
      if (id.isEmpty || seen.contains(id)) continue;
      seen.add(id);

      final name = (p['title'] ?? p['name'] ?? '').toString();
      final avatar = (p['avatar_url'] ?? '').toString();
      final username = (p['username'] ?? '').toString();
      final uname = username.isNotEmpty ? username : name.replaceAll(' ', '');

      results.add({
        'id': id,
        'name': name,
        'username': uname,
        'avatar_url': avatar,
        'type': 'page',
      });
    }

    // 3) مستخدمون آخرون (غرباء): profiles بالاسم/اليوزر
    if (results.length < 10) {
      final others = await _searchProfilesByNameOrUsername(q, limit: 30);
      for (final m in others) {
        final id = (m['id'] ?? '').toString();
        if (id.isEmpty || id == me || seen.contains(id)) continue;
        if (friendIds.contains(id)) continue;

        final name = (m['name'] ?? '').toString();
        final avatar = (m['avatar_url'] ?? '').toString();
        final username = (m['username'] ?? '').toString();
        final uname = username.isNotEmpty ? username : name.replaceAll(' ', '');

        seen.add(id);
        results.add({
          'id': id,
          'name': name,
          'username': uname,
          'avatar_url': avatar,
          'type': 'user',
        });
        if (results.length >= 10) break;
      }
    }

    return results;
  }

  // --- مساعدين للمنشن ---
  Future<Set<String>> _tryGetFriendsIds(String? me) async {
    final out = <String>{};
    if (me == null || me.isEmpty) return out;

    // A) friends(user_id, friend_user_id[, accepted/bool])
    try {
      final rows = await _sb
          .from('friends')
          .select('user_id, friend_user_id, accepted')
          .or('user_id.eq.$me,friend_user_id.eq.$me');
      for (final r in (rows as List).cast<Map>()) {
        final u = (r['user_id'] ?? '').toString();
        final f = (r['friend_user_id'] ?? '').toString();
        final accepted = (r['accepted'] == null) ? true : (r['accepted'] == true);
        if (!accepted) continue;
        if (u == me && f.isNotEmpty) out.add(f);
        if (f == me && u.isNotEmpty) out.add(u);
      }
    } catch (_) {}

    // B) friendships(user_id, other_user_id, status='accepted')
    try {
      final rows = await _sb
          .from('friendships')
          .select('user_id, other_user_id, status')
          .or('user_id.eq.$me,other_user_id.eq.$me');
      for (final r in (rows as List).cast<Map>()) {
        final u = (r['user_id'] ?? '').toString();
        final o = (r['other_user_id'] ?? '').toString();
        final status = (r['status'] ?? '').toString().toLowerCase();
        if (status == 'accepted' || status == 'active' || status.isEmpty) {
          if (u == me && o.isNotEmpty) out.add(o);
          if (o == me && u.isNotEmpty) out.add(u);
        }
      }
    } catch (_) {}

    // C) contacts(owner_id/user_id, contact_user_id/other_user_id)
    try {
      final rows = await _sb
          .from('contacts')
          .select('owner_id, user_id, contact_user_id, other_user_id')
          .or('owner_id.eq.$me,user_id.eq.$me');
      for (final r in (rows as List).cast<Map>()) {
        final owner = (r['owner_id'] ?? r['user_id'] ?? '').toString();
        final other = (r['contact_user_id'] ?? r['other_user_id'] ?? '').toString();
        if (owner == me && other.isNotEmpty) out.add(other);
      }
    } catch (_) {}

    return out;
  }

  Future<List<Map<String, dynamic>>> _selectProfilesByIds(
    Set<String> ids, {
    String? nameFilter,
    int? limit,
  }) async {
    if (ids.isEmpty) return [];
    final listIds = ids.toList();
    final res = <Map<String, dynamic>>[];
    const chunk = 300;
    for (var i = 0; i < listIds.length; i += chunk) {
      final end = (i + chunk < listIds.length) ? i + chunk : listIds.length;
      final batch = listIds.sublist(i, end);

      var q = _sb.from('profiles').select('id, name, username, avatar_url').inFilter('id', batch);
      if (nameFilter != null && nameFilter.trim().isNotEmpty) {
        q = q.or('name.ilike.%$nameFilter%,username.ilike.%$nameFilter%');
      }

      try {
        final rows = (limit != null) ? await q.limit(limit) : await q;
        res.addAll((rows as List).cast<Map<String, dynamic>>());
      } catch (_) {}
    }
    return res;
  }

  Future<List<Map<String, dynamic>>> _searchProfilesByNameOrUsername(String text, {int limit = 30}) async {
    if (text.isEmpty) return [];
    try {
      final rows = await _sb
          .from('profiles')
          .select('id, name, username, avatar_url')
          .or('name.ilike.%$text%,username.ilike.%$text%')
          .limit(limit);
      return (rows as List).cast<Map<String, dynamic>>();
    } catch (_) {
      // فولباك قديم على name فقط
      try {
        final rows = await _sb
            .from('profiles')
            .select('id, name, avatar_url')
            .ilike('name', '%$text%')
            .limit(limit);
        return (rows as List).cast<Map<String, dynamic>>();
      } catch (_) {
        return [];
      }
    }
  }

  Future<List<Map<String, dynamic>>> _tryGetFollowedPages(
    String? me, {
    String? titleFilter,
    int limit = 30,
  }) async {
    if (me == null || me.isEmpty) return [];
    // نحاول page_follows(follower_user_id, page_id) + pages(...)
    try {
      final followRows = await _sb
          .from('page_follows')
          .select('page_id')
          .eq('follower_user_id', me);
      final ids = <String>{
        for (final r in (followRows as List).cast<Map>()) (r['page_id'] ?? '').toString()
      }..removeWhere((e) => e.isEmpty);
      if (ids.isEmpty) return [];
      final listIds = ids.toList();
      final out = <Map<String, dynamic>>[];
      const chunk = 300;
      for (var i = 0; i < listIds.length; i += chunk) {
        final end = (i + chunk < listIds.length) ? i + chunk : listIds.length;
        final batch = listIds.sublist(i, end);
        var q = _sb.from('pages').select('id, username, title, name, avatar_url').inFilter('id', batch);
        if ((titleFilter ?? '').isNotEmpty) {
          q = q.or('title.ilike.%$titleFilter%,name.ilike.%$titleFilter%,username.ilike.%$titleFilter%');
        }
        final rows = await q.limit(limit);
        out.addAll((rows as List).cast<Map<String, dynamic>>());
      }
      return out;
    } catch (_) {}

    // فولباك: pages_followers(user_id,page_id)
    try {
      final followRows = await _sb
          .from('pages_followers')
          .select('page_id')
          .eq('user_id', me);
      final ids = <String>{
        for (final r in (followRows as List).cast<Map>()) (r['page_id'] ?? '').toString()
      }..removeWhere((e) => e.isEmpty);
      if (ids.isEmpty) return [];
      var q = _sb.from('pages').select('id, username, title, name, avatar_url').inFilter('id', ids.toList());
      if ((titleFilter ?? '').isNotEmpty) {
        q = q.or('title.ilike.%$titleFilter%,name.ilike.%$titleFilter%,username.ilike.%$titleFilter%');
      }
      final rows = await q.limit(limit);
      return (rows as List).cast<Map<String, dynamic>>();
    } catch (_) {}

    return [];
  }

  // ===== Realtime =====
  void subscribe(String postId) {
    if (_rtChannels.containsKey(postId)) return;

    final ch = _sb.channel('comments_$postId');
    _rtChannels[postId] = ch;

    ch
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'public',
          table: 'comments',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'post_id',
            value: postId,
          ),
          callback: (payload) async {
            try {
              if (payload.newRecord == null) return;
              final m = Map<String, dynamic>.from(payload.newRecord);
              final c = Comment.fromMap(m);
              if (c.parentId == null) {
                _insertOrUpdateRoot(postId, c);
              } else {
                _insertOrUpdateReply(c.parentId!, c);
              }
              await _attachProfileForStoredComment(c: c, postId: postId);
              notifyListeners();
            } catch (e) {
              debugPrint('realtime insert parse error: $e');
            }
          },
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.update,
          schema: 'public',
          table: 'comments',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'post_id',
            value: postId,
          ),
          callback: (payload) async {
            try {
              if (payload.newRecord == null) return;
              final m = Map<String, dynamic>.from(payload.newRecord);
              final c = Comment.fromMap(m);
              if (c.parentId == null) {
                _insertOrUpdateRoot(postId, c);
              } else {
                _insertOrUpdateReply(c.parentId!, c);
              }
              await _attachProfileForStoredComment(c: c, postId: postId);
              notifyListeners();
            } catch (e) {
              debugPrint('realtime update parse error: $e');
            }
          },
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.delete,
          schema: 'public',
          table: 'comments',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'post_id',
            value: postId,
          ),
          callback: (payload) {
            try {
              if (payload.oldRecord == null) return;
              final old = Map<String, dynamic>.from(payload.oldRecord);
              final id = old['id']?.toString();
              final parentId = old['parent_id']?.toString();
              if (id != null) {
                if (parentId == null) {
                  _removeRootById(postId, id);
                } else {
                  _removeReplyById(parentId, id);
                }
                notifyListeners();
              }
            } catch (e) {
              debugPrint('realtime delete parse error: $e');
            }
          },
        )
        .subscribe();
  }

  void unsubscribe(String postId) {
    final ch = _rtChannels.remove(postId);
    if (ch != null) _sb.removeChannel(ch);
  }

  @override
  void dispose() {
    for (final ch in _rtChannels.values) {
      _sb.removeChannel(ch);
    }
    _rtChannels.clear();
    super.dispose();
  }

  // ===== تنسيقات الوقت =====
  String _unitWord(int n, String one, String two, String plural) {
    if (n == 1) return one;
    if (n == 2) return two;
    return plural;
  }

  String timeAgo(DateTime t, {DateTime? now}) {
    final current = now ?? DateTime.now().toUtc();
    var diff = current.difference(t.toUtc());

    if (diff.isNegative) diff = -diff;
    if (diff.inSeconds < 10) return 'الآن';
    if (diff.inMinutes < 1) return 'الآن';

    if (diff.inHours < 1) {
      final m = diff.inMinutes;
      if (m == 1) return 'قبل دقيقة';
      if (m == 2) return 'قبل دقيقتين';
      if (m == 30) return 'قبل نصف ساعة';
      return 'قبل $m ${_unitWord(m, "دقيقة", "دقيقتين", "دقائق")}';
    }

    if (diff.inDays < 1) {
      final h = diff.inHours;
      final remMin = diff.inMinutes % 60;
      final hasHalf = remMin >= 25 && remMin <= 35;

      if (hasHalf) {
        if (h == 1) return 'قبل ساعة ونصف';
        if (h == 2) return 'قبل ساعتين ونصف';
        return 'قبل $h ${_unitWord(h, "ساعة", "ساعتين", "ساعات")} ونصف';
      } else {
        if (h == 1) return 'قبل ساعة';
        if (h == 2) return 'قبل ساعتين';
        return 'قبل $h ${_unitWord(h, "ساعة", "ساعتين", "ساعات")}';
      }
    }

    if (diff.inDays < 7) {
      final d = diff.inDays;
      if (d == 1) return 'قبل يوم';
      if (d == 2) return 'قبل يومين';
      return 'قبل $d ${_unitWord(d, "يوم", "يومين", "أيام")}';
    }

    final weeks = (diff.inDays / 7).floor();
    if (weeks < 5) {
      if (weeks == 1) return 'قبل أسبوع';
      if (weeks == 2) return 'قبل أسبوعين';
      return 'قبل $weeks ${_unitWord(weeks, "أسبوع", "أسبوعين", "أسابيع")}';
    }

    final months = (diff.inDays / 30).floor();
    if (months < 12) {
      if (months <= 0) return 'قبل أسبوعين';
      if (months == 1) return 'قبل شهر';
      if (months == 2) return 'قبل شهرين';
      return 'قبل $months ${_unitWord(months, "شهر", "شهرين", "أشهر")}';
    }

    final years = (diff.inDays / 365).floor();
    if (years == 1) return 'قبل سنة';
    if (years == 2) return 'قبل سنتين';
    return 'قبل $years ${_unitWord(years, "سنة", "سنتين", "سنوات")}';
  }
}
