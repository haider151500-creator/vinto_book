// lib/services/posts_comments_service.dart
import 'package:supabase_flutter/supabase_flutter.dart';

final _sb = Supabase.instance.client;

/// أداة مساعدة لاكتشاف أخطاء "العمود/الـ View غير موجود"
bool _looksLikeMissingViewOrColumn(Object e) {
  final s = e.toString().toLowerCase();
  return s.contains('pgrst204') || // PostgREST "Not Found"
      s.contains('could not find') ||
      s.contains('schema cache') ||
      (s.contains('relation') && s.contains('does not exist')) ||
      (s.contains('column') && s.contains('not find')) ||
      (s.contains('view') && s.contains('not exist'));
}

/// يحاول استخراج user_id من صف التعليق حتى لو تغيّر اسم الحقل داخل الـ View
String? _extractUserId(Map<String, dynamic> m) {
  final candidates = [
    'user_id',
    'commenter_id',
    'author_id',
    'profile_id',
    'uid',
  ];
  for (final k in candidates) {
    final v = m[k];
    if (v != null && v.toString().isNotEmpty) return v.toString();
  }
  return null;
}

/// تقسيم قائمة إلى أجزاء لتجنب inFilter الطويلة جداً
Iterable<List<T>> _chunk<T>(List<T> list, int size) sync* {
  for (var i = 0; i < list.length; i += size) {
    final end = (i + size < list.length) ? i + size : list.length;
    yield list.sublist(i, end);
  }
}

/// يجلب بروفايلات مجموعة من المعرّفات ويرجعها كماب id -> profile
Future<Map<String, Map<String, dynamic>>> _fetchProfilesByIds(
  Set<String> ids,
) async {
  if (ids.isEmpty) return {};
  final map = <String, Map<String, dynamic>>{};
  for (final batch in _chunk(ids.toList(), 300)) {
    if (batch.isEmpty) continue;
    final rows = await _sb
        .from('profiles')
        .select('id, name, avatar_url')
        .inFilter('id', batch);
    final list = (rows as List).cast<Map<String, dynamic>>();
    for (final p in list) {
      final id = p['id']?.toString();
      if (id != null && id.isNotEmpty) {
        map[id] = {
          'id': id,
          'name': p['name'],
          'avatar_url': p['avatar_url'],
        };
      }
    }
  }
  return map;
}

/// يضمن وجود حقل profiles داخل كل صف تعليق عبر user_id
Future<void> _ensureProfilesAttached(List<Map<String, dynamic>> list) async {
  final needIds = <String>{};
  for (final m in list) {
    final hasProfiles = m['profiles'] is Map<String, dynamic>;
    if (!hasProfiles) {
      final uid = _extractUserId(m);
      if (uid != null && uid.isNotEmpty) needIds.add(uid);
    }
  }
  if (needIds.isEmpty) return;

  final profilesById = await _fetchProfilesByIds(needIds);
  for (final m in list) {
    if (m['profiles'] is Map<String, dynamic>) continue;
    final uid = _extractUserId(m);
    if (uid != null && profilesById.containsKey(uid)) {
      m['profiles'] = profilesById[uid];
    }
  }
}

/// ========= أدوات مساعدة للمنشورات (صور/عدادات/أعلام/كاتب) =========

/// يستخرج أول رابط http صالح من image_url أو media_urls أو النص الخام في media_url
String? _extractCleanImageUrl(Map<String, dynamic> m) {
  final iu = (m['image_url'] as String?)?.trim();
  if (iu != null && iu.startsWith('http')) return iu;

  final mu = m['media_urls'];
  if (mu is List && mu.isNotEmpty) {
    final s = mu.first?.toString().trim();
    if (s != null && s.startsWith('http')) return s;
  }

  final raw = (m['media_url'] as String?)?.trim();
  if (raw != null && raw.isNotEmpty) {
    final cleaned = raw.replaceAll(r'\', '');
    final match = RegExp(r'(https?://[^\s"\\\]]+)').firstMatch(cleaned);
    if (match != null) return match.group(0);
  }
  return null;
}

/// توحيد أسماء الحقول لما تتغيّر بين الـ VIEW والجداول
List<Map<String, dynamic>> _standardizePostsList(List<Map<String, dynamic>> list) {
  for (final m in list) {
    m['likes_count']    ??= m['v_likes_count'];
    m['comments_count'] ??= m['v_comments_count'];
    m['saves_count']    ??= m['v_saves_count'];
    m['views_count']    ??= m['v_views_count'];
    m['shares_count']   ??= m['v_shares_count'];

    m['is_liked'] = (m['is_liked'] == true);
    m['is_saved'] = (m['is_saved'] == true);

    m['image_url'] ??= _extractCleanImageUrl(m);
    m['content'] = (m['content'] ?? m['body'] ?? m['caption'] ?? '').toString();
  }
  return list;
}

/// تنظيف الصور + توحيد نص المحتوى + ملء اسم وصورة الكاتب إن لزم
Future<void> _postProcessBasic(List<Map<String, dynamic>> list) async {
  if (list.isEmpty) return;

  final needAuthors = <String>{};
  for (final m in list) {
    // image_url/media_urls نظّف
    final img = _extractCleanImageUrl(m);
    if (img != null) {
      m['image_url'] = img;
      m.putIfAbsent('media_urls', () => [img]);
    }

    // اسم/صورة الكاتب إن ناقصين
    final aId = (m['author_id'] ?? m['user_id'])?.toString();
    final hasName = (m['author_name'] ?? '').toString().trim().isNotEmpty;
    if (aId != null && aId.isNotEmpty && !hasName) {
      needAuthors.add(aId);
    }
  }

  if (needAuthors.isNotEmpty) {
    final byId = await _fetchProfilesByIds(needAuthors);
    for (final m in list) {
      final aId = (m['author_id'] ?? m['user_id'])?.toString();
      if (aId != null && byId.containsKey(aId)) {
        m['author_name'] = byId[aId]!['name'];
        m['author_avatar_url'] = byId[aId]!['avatar_url'];
      }
    }
  }
}

/// حساب العدادات مجمّعة table(post_id) -> count
Future<Map<String, int>> _bulkCountByPostId(String table, Set<String> ids) async {
  final out = <String, int>{};
  if (ids.isEmpty) return out;
  for (final batch in _chunk(ids.toList(), 300)) {
    try {
      final rows = await _sb
          .from(table)
          .select('post_id')
          .inFilter('post_id', batch);
      for (final r in (rows as List)) {
        final pid = (r as Map)['post_id']?.toString();
        if (pid == null) continue;
        out.update(pid, (v) => v + 1, ifAbsent: () => 1);
      }
    } catch (_) {
      // ربما لا يوجد الجدول — تجاهل
    }
  }
  return out;
}

/// ملء أعلام is_liked / is_saved دفعة واحدة عند نقصها
Future<void> _fillLikeSaveFlagsIfMissing(List<Map<String, dynamic>> list) async {
  final uid = _sb.auth.currentUser?.id;
  if (uid == null || list.isEmpty) return;

  final needLiked = list.any((m) => m['is_liked'] == null);
  final needSaved = list.any((m) => m['is_saved'] == null);
  if (!needLiked && !needSaved) return;

  final ids = <String>{for (final m in list) (m['id'] ?? '').toString()};
  if (ids.isEmpty) return;

  if (needLiked) {
    for (final batch in _chunk(ids.toList(), 300)) {
      try {
        final rows = await _sb
            .from('likes')
            .select('post_id')
            .eq('user_id', uid)
            .inFilter('post_id', batch);
        final set = {
          for (final r in (rows as List)) (r as Map)['post_id']?.toString()
        };
        for (final m in list) {
          if (m['is_liked'] == null) {
            m['is_liked'] = set.contains(m['id']?.toString()) == true;
          }
        }
      } catch (_) {}
    }
  }

  if (needSaved) {
    for (final batch in _chunk(ids.toList(), 300)) {
      try {
        final rows = await _sb
            .from('saves')
            .select('post_id')
            .eq('user_id', uid)
            .inFilter('post_id', batch);
        final set = {
          for (final r in (rows as List)) (r as Map)['post_id']?.toString()
        };
        for (final m in list) {
          if (m['is_saved'] == null) {
            m['is_saved'] = set.contains(m['id']?.toString()) == true;
          }
        }
      } catch (_) {}
    }
  }
}

/// ملء العدادات المفقودة
Future<void> _fillCountsIfMissing(List<Map<String, dynamic>> list) async {
  if (list.isEmpty) return;
  final ids = <String>{for (final m in list) (m['id'] ?? '').toString()};
  if (ids.isEmpty) return;

  final needLikes = list.any((m) => m['likes_count'] == null);
  final needComments = list.any((m) => m['comments_count'] == null);
  final needSaves = list.any((m) => m['saves_count'] == null);
  final needViews = list.any((m) => m['views_count'] == null);
  final needShares = list.any((m) => m['shares_count'] == null);

  if (needLikes) {
    final map = await _bulkCountByPostId('likes', ids);
    for (final m in list) {
      m['likes_count'] = map[m['id']?.toString()] ?? (m['likes_count'] ?? 0);
    }
  }
  if (needComments) {
    final map = await _bulkCountByPostId('comments', ids);
    for (final m in list) {
      m['comments_count'] = map[m['id']?.toString()] ?? (m['comments_count'] ?? 0);
    }
  }
  if (needSaves) {
    final map = await _bulkCountByPostId('saves', ids);
    for (final m in list) {
      m['saves_count'] = map[m['id']?.toString()] ?? (m['saves_count'] ?? 0);
    }
  }
  if (needViews) {
    final map = await _bulkCountByPostId('views', ids);
    for (final m in list) {
      m['views_count'] = map[m['id']?.toString()] ?? (m['views_count'] ?? 0);
    }
  }
  if (needShares) {
    final map = await _bulkCountByPostId('shares', ids);
    for (final m in list) {
      m['shares_count'] = map[m['id']?.toString()] ?? (m['shares_count'] ?? 0);
    }
  }
}

/// تطبيق كل عمليات التنظيف/التعويض على قائمة منشورات
Future<void> _normalizePostsList(List<Map<String, dynamic>> list) async {
  await _postProcessBasic(list);
  await _fillLikeSaveFlagsIfMissing(list);
  await _fillCountsIfMissing(list);
}

/// ========= المنشورات (Feed) =========

/// الإصدار المبسّط المباشر من الـ VIEW
Future<List<Map<String, dynamic>>> fetchPostsWithCounts() async {
  final data = await _sb
      .from('posts_with_counts_view')
      .select('''
        id, author_id, author_name, author_avatar_url,
        content, media_url, media_urls, image_url, created_at,
        likes_count:v_likes_count,
        comments_count:v_comments_count,
        saves_count:v_saves_count,
        views_count:v_views_count,
        shares_count:v_shares_count,
        is_liked, is_saved
      ''')
      .order('created_at', ascending: false);

  final list = _standardizePostsList((data as List).cast<Map<String, dynamic>>());
  await _normalizePostsList(list);
  return list;
}

/// (نسخة آمنة) تجلب من الـ VIEW وإن فشل تعود للجداول
Future<List<Map<String, dynamic>>> fetchPostsWithCountsSafe({
  int limit = 30,
  int offset = 0,
}) async {
  try {
    final rows = await _sb
        .from('posts_with_counts_view')
        .select('''
          id, author_id, author_name, author_avatar_url,
          content, media_url, media_urls, image_url, created_at,
          likes_count:v_likes_count,
          comments_count:v_comments_count,
          saves_count:v_saves_count,
          views_count:v_views_count,
          shares_count:v_shares_count,
          is_liked, is_saved
        ''')
        .order('created_at', ascending: false)
        .range(offset, offset + limit - 1);

    final list = _standardizePostsList((rows as List).cast<Map<String, dynamic>>());
    await _normalizePostsList(list);
    return list;
  } catch (e) {
    if (!_looksLikeMissingViewOrColumn(e)) rethrow;

    // Fallback 1: posts + counts عبر علاقات PostgREST
    try {
      final rows = await _sb
          .from('posts')
          .select(
            'id, author_id, content, body, image_url, media_urls, media_url, privacy, created_at, '
            'comments:comments(count), likes:likes(count), saves:saves(count), views:views(count), shares:shares(count)',
          )
          .order('created_at', ascending: false)
          .range(offset, offset + limit - 1);

      final list = (rows as List).cast<Map<String, dynamic>>();
      for (final m in list) {
        int? _countOf(String key) {
          final v = m[key];
          if (v is List && v.isNotEmpty) {
            final first = v.first;
            if (first is Map && first['count'] is int) return first['count'] as int;
          }
          return null;
        }

        m['comments_count'] = _countOf('comments') ?? 0;
        m['likes_count']    = _countOf('likes') ?? 0;
        m['saves_count']    = _countOf('saves') ?? 0;
        m['views_count']    = _countOf('views') ?? 0;
        m['shares_count']   = _countOf('shares') ?? 0;
      }
      final std = _standardizePostsList(list);
      await _normalizePostsList(std);
      return std;
    } catch (_) {
      // Fallback 2: منشورات فقط بدون عدادات
      final rows = await _sb
          .from('posts')
          .select('id, author_id, content, body, image_url, media_urls, media_url, privacy, created_at')
          .order('created_at', ascending: false)
          .range(offset, offset + limit - 1);

      final std = _standardizePostsList((rows as List).cast<Map<String, dynamic>>());
      await _normalizePostsList(std);
      return std;
    }
  }
}

/// (جلب عنصر واحد آمن) — يفيد لإعادة التحميل في الريال تايم
Future<Map<String, dynamic>?> fetchPostWithCountsByIdSafe(String postId) async {
  try {
    final rows = await _sb
        .from('posts_with_counts_view')
        .select('''
          id, author_id, author_name, author_avatar_url,
          content, media_url, media_urls, image_url, created_at,
          likes_count:v_likes_count,
          comments_count:v_comments_count,
          saves_count:v_saves_count,
          views_count:v_views_count,
          shares_count:v_shares_count,
          is_liked, is_saved
        ''')
        .eq('id', postId)
        .limit(1);

    if (rows is List && rows.isNotEmpty) {
      final list = _standardizePostsList([Map<String, dynamic>.from(rows.first as Map)]);
      await _normalizePostsList(list);
      return list.first;
    }
    return null;
  } catch (e) {
    if (!_looksLikeMissingViewOrColumn(e)) rethrow;

    try {
      final rows = await _sb
          .from('posts')
          .select(
            'id, author_id, content, body, image_url, media_urls, media_url, privacy, created_at, '
            'comments:comments(count), likes:likes(count), saves:saves(count), views:views(count), shares:shares(count)',
          )
          .eq('id', postId)
          .limit(1);

      if (rows is List && rows.isNotEmpty) {
        final m = Map<String, dynamic>.from(rows.first as Map);
        int? _countOf(String key) {
          final v = m[key];
          if (v is List && v.isNotEmpty) {
            final first = v.first;
            if (first is Map && first['count'] is int) return first['count'] as int;
          }
          return null;
        }
        m['comments_count'] = _countOf('comments') ?? 0;
        m['likes_count']    = _countOf('likes') ?? 0;
        m['saves_count']    = _countOf('saves') ?? 0;
        m['views_count']    = _countOf('views') ?? 0;
        m['shares_count']   = _countOf('shares') ?? 0;

        final list = _standardizePostsList([m]);
        await _normalizePostsList(list);
        return list.first;
      }
      return null;
    } catch (_) {
      final rows = await _sb
          .from('posts')
          .select('id, author_id, content, body, image_url, media_urls, media_url, privacy, created_at')
          .eq('id', postId)
          .limit(1);

      if (rows is List && rows.isNotEmpty) {
        final list = _standardizePostsList([Map<String, dynamic>.from(rows.first as Map)]);
        await _normalizePostsList(list);
        return list.first;
      }
      return null;
    }
  }
}

/// ========= التعليقات =========

Future<Map<String, int>> _bulkCountReplies(Set<String> parentIds) async {
  if (parentIds.isEmpty) return {};
  final out = <String, int>{};
  for (final batch in _chunk(parentIds.toList(), 300)) {
    if (batch.isEmpty) continue;
    final rows = await _sb
        .from('comments')
        .select('parent_id')
        .inFilter('parent_id', batch);
    for (final r in (rows as List)) {
      final pid = (r as Map)['parent_id']?.toString();
      if (pid == null) continue;
      out.update(pid, (v) => v + 1, ifAbsent: () => 1);
    }
  }
  return out;
}

Future<List<Map<String, dynamic>>> fetchRootComments(String postId) async {
  try {
    final data = await _sb
        .from('root_comments_with_counts_view')
        .select()
        .eq('post_id', postId)
        .order('created_at', ascending: true);

    final list = (data as List).cast<Map<String, dynamic>>();
    await _ensureProfilesAttached(list);

    final missingRepliesCount =
        list.any((m) => m['replies_count'] == null || m['replies_count'] is! num);
    if (missingRepliesCount) {
      final ids = <String>{for (final m in list) m['id'].toString()};
      final counts = await _bulkCountReplies(ids);
      for (final m in list) {
        m['replies_count'] = counts[m['id'].toString()] ?? 0;
      }
    }
    return list;
  } catch (e) {
    if (!_looksLikeMissingViewOrColumn(e)) rethrow;

    final rows = await _sb
        .from('comments')
        .select('*, profiles!inner(id, name, avatar_url)')
        .eq('post_id', postId)
        .isFilter('parent_id', null)
        .order('created_at', ascending: true);

    final list = (rows as List).cast<Map<String, dynamic>>();
    final ids = <String>{for (final m in list) m['id'].toString()};
    final counts = await _bulkCountReplies(ids);
    for (final m in list) {
      m['replies_count'] = counts[m['id'].toString()] ?? 0;
    }
    return list;
  }
}

Future<List<Map<String, dynamic>>> fetchRootCommentsPaged(
  String postId, {
  int limit = 50,
  String? beforeIso,
  bool ascending = true,
}) async {
  try {
    var qb = _sb
        .from('root_comments_with_counts_view')
        .select()
        .eq('post_id', postId);

    if (beforeIso != null) {
      qb = qb.lt('created_at', beforeIso);
    }

    final data = await qb
        .order('created_at', ascending: ascending)
        .limit(limit);

    final list = (data as List).cast<Map<String, dynamic>>();
    await _ensureProfilesAttached(list);

    final missingRepliesCount =
        list.any((m) => m['replies_count'] == null || m['replies_count'] is! num);
    if (missingRepliesCount) {
      final ids = <String>{for (final m in list) m['id'].toString()};
      final counts = await _bulkCountReplies(ids);
      for (final m in list) {
        m['replies_count'] = counts[m['id'].toString()] ?? 0;
      }
    }
    return list;
  } catch (e) {
    if (!_looksLikeMissingViewOrColumn(e)) rethrow;

    var qb = _sb
        .from('comments')
        .select('*, profiles!inner(id, name, avatar_url)')
        .eq('post_id', postId)
        .isFilter('parent_id', null);

    if (beforeIso != null) qb = qb.lt('created_at', beforeIso);

    final rows = await qb
        .order('created_at', ascending: ascending)
        .limit(limit);

    final list = (rows as List).cast<Map<String, dynamic>>();
    final ids = <String>{for (final m in list) m['id'].toString()};
    final counts = await _bulkCountReplies(ids);
    for (final m in list) {
      m['replies_count'] = counts[m['id'].toString()] ?? 0;
    }
    return list;
  }
}

Future<List<Map<String, dynamic>>> fetchReplies(String parentId) async {
  try {
    final data = await _sb
        .from('comment_replies_view')
        .select()
        .eq('parent_id', parentId)
        .order('created_at', ascending: true);

    final list = (data as List).cast<Map<String, dynamic>>();
    await _ensureProfilesAttached(list);
    return list;
  } catch (e) {
    if (!_looksLikeMissingViewOrColumn(e)) rethrow;

    final rows = await _sb
        .from('comments')
        .select('*, profiles!inner(id, name, avatar_url)')
        .eq('parent_id', parentId)
        .order('created_at', ascending: true);

    return (rows as List).cast<Map<String, dynamic>>();
  }
}

Future<List<Map<String, dynamic>>> fetchRepliesPaged(
  String parentId, {
  int limit = 50,
  String? beforeIso,
  bool ascending = true,
}) async {
  try {
    var qb = _sb
        .from('comment_replies_view')
        .select()
        .eq('parent_id', parentId);

    if (beforeIso != null) qb = qb.lt('created_at', beforeIso);

    final data = await qb
        .order('created_at', ascending: ascending)
        .limit(limit);

    final list = (data as List).cast<Map<String, dynamic>>();
    await _ensureProfilesAttached(list);
    return list;
  } catch (e) {
    if (!_looksLikeMissingViewOrColumn(e)) rethrow;

    var qb = _sb
        .from('comments')
        .select('*, profiles!inner(id, name, avatar_url)')
        .eq('parent_id', parentId);

    if (beforeIso != null) qb = qb.lt('created_at', beforeIso);

    final rows = await qb
        .order('created_at', ascending: ascending)
        .limit(limit);

    return (rows as List).cast<Map<String, dynamic>>();
  }
}

/// ========= منشن: استخراج/حفظ/حذف =========

final RegExp _mentionRx = RegExp(r'@([A-Za-z0-9_.\-\u0600-\u06FF]+)');

List<String> _extractMentionUsernames(String text) {
  final set = <String>{};
  for (final m in _mentionRx.allMatches(text)) {
    final u = m.group(1)?.trim();
    if (u != null && u.isNotEmpty) set.add(u);
  }
  return set.toList();
}

/// يحل usernames -> user_ids من جدول profiles (بالضبط)
Future<Map<String, String>> _resolveUsernamesToIds(Set<String> usernames) async {
  if (usernames.isEmpty) return {};
  final out = <String, String>{};
  for (final batch in _chunk(usernames.toList(), 200)) {
    try {
      final rows = await _sb
          .from('profiles')
          .select('id, username')
          .inFilter('username', batch);
      for (final r in (rows as List)) {
        final m = (r as Map);
        final id = (m['id'] ?? '').toString();
        final uname = (m['username'] ?? '').toString();
        if (id.isNotEmpty && uname.isNotEmpty) {
          out[uname] = id;
        }
      }
    } catch (_) {
      // لو ما فيه username في الجدول، ما راح نقدر نحل — نتجاهل
    }
  }
  return out;
}

/// يحاول حذف المنشن القديمة المرتبطة بتعليق
Future<void> _deleteMentionsForComment(String commentId) async {
  // comment_mentions
  try {
    await _sb.from('comment_mentions').delete().eq('comment_id', commentId);
  } catch (_) {}
  // mentions العام
  try {
    await _sb.from('mentions').delete().match({'source_type': 'comment', 'source_id': commentId});
  } catch (_) {}
  // page_mentions إن وُجد
  try {
    await _sb.from('page_mentions').delete().eq('comment_id', commentId);
  } catch (_) {}
}

/// يحفظ منشن المستخدمين والصفحات بشكل مرن (يتجاهل غياب الجداول)
Future<void> _saveMentionsForComment({
  required String commentId,
  required String text,
}) async {
  final usernames = _extractMentionUsernames(text);
  if (usernames.isEmpty) return;

  // مستخدمون
  final mapping = await _resolveUsernamesToIds(usernames.toSet()); // uname -> user_id

  // حفظ في comment_mentions إن وُجد
  if (mapping.isNotEmpty) {
    final rows = mapping.entries
        .map((e) => {
              'comment_id': commentId,
              'mentioned_user_id': e.value,
              'mentioned_username': e.key,
              'created_at': DateTime.now().toUtc().toIso8601String(),
            })
        .toList();
    try {
      await _sb.from('comment_mentions').insert(rows);
    } catch (_) {
      // جدول عام mentions
      try {
        final general = rows
            .map((r) => {
                  'source_type': 'comment',
                  'source_id': r['comment_id'],
                  'mentioned_user_id': r['mentioned_user_id'],
                  'mentioned_username': r['mentioned_username'],
                  'created_at': r['created_at'],
                })
            .toList();
        await _sb.from('mentions').insert(general);
      } catch (_) {}
    }
  }

  // (اختياري) صفحات @username -> pages.username
  try {
    final pageMap = <String, String>{};
    for (final batch in _chunk(usernames.toList(), 200)) {
      try {
        final rows = await _sb.from('pages').select('id, username').inFilter('username', batch);
        for (final r in (rows as List)) {
          final m = (r as Map);
          final id = (m['id'] ?? '').toString();
          final uname = (m['username'] ?? '').toString();
          if (id.isNotEmpty && uname.isNotEmpty) pageMap[uname] = id;
        }
      } catch (_) {}
    }
    if (pageMap.isNotEmpty) {
      final rows = pageMap.entries
          .map((e) => {
                'comment_id': commentId,
                'mentioned_page_id': e.value,
                'mentioned_username': e.key,
                'created_at': DateTime.now().toUtc().toIso8601String(),
              })
          .toList();
      try {
        await _sb.from('page_mentions').insert(rows);
      } catch (_) {
        try {
          final general = rows
              .map((r) => {
                    'source_type': 'comment',
                    'source_id': r['comment_id'],
                    'mentioned_page_id': r['mentioned_page_id'],
                    'mentioned_username': r['mentioned_username'],
                    'created_at': r['created_at'],
                  })
              .toList();
          await _sb.from('mentions').insert(general);
        } catch (_) {}
      }
    }
  } catch (_) {}
}

/// ========= إنشاء/تعديل/حذف التعليقات =========

Future<void> addComment(String postId, String content) async {
  try {
    final uid = _sb.auth.currentUser?.id;
    if (uid == null) {
      throw Exception('Not authenticated');
    }

    // لا نرسل user_id — نتركه للتريغر من auth.uid()
    String? insertedId;
    try {
      final res = await _sb.from('comments').insert({
        'post_id': postId,
        'body': content,
        'parent_id': null,
        'created_at': DateTime.now().toUtc().toIso8601String(),
      }).select('id').single();
      insertedId = (res as Map)['id']?.toString();
    } catch (_) {
      final res = await _sb.from('comments').insert({
        'post_id': postId,
        'content': content,
        'parent_id': null,
        'created_at': DateTime.now().toUtc().toIso8601String(),
      }).select('id').single();
      insertedId = (res as Map)['id']?.toString();
    }

    if (insertedId != null && insertedId.isNotEmpty) {
      await _saveMentionsForComment(commentId: insertedId, text: content);
    }
  } catch (e) {
    if (e.toString().contains('403')) {
      throw Exception('تعذّر الإضافة: صلاحيات RLS تمنع العملية (403).');
    }
    rethrow;
  }
}

Future<void> addReply(
  String postId,
  String parentCommentId,
  String content,
) async {
  try {
    final uid = _sb.auth.currentUser?.id;
    if (uid == null) {
      throw Exception('Not authenticated');
    }

    // لا نرسل user_id — نتركه للتريغر
    String? insertedId;
    try {
      final res = await _sb.from('comments').insert({
        'post_id': postId,
        'body': content,
        'parent_id': parentCommentId,
        'created_at': DateTime.now().toUtc().toIso8601String(),
      }).select('id').single();
      insertedId = (res as Map)['id']?.toString();
    } catch (_) {
      final res = await _sb.from('comments').insert({
        'post_id': postId,
        'content': content,
        'parent_id': parentCommentId,
        'created_at': DateTime.now().toUtc().toIso8601String(),
      }).select('id').single();
      insertedId = (res as Map)['id']?.toString();
    }

    if (insertedId != null && insertedId.isNotEmpty) {
      await _saveMentionsForComment(commentId: insertedId, text: content);
    }
  } catch (e) {
    if (e.toString().contains('403')) {
      throw Exception('تعذّر الإضافة: صلاحيات RLS تمنع العملية (403).');
    }
    rethrow;
  }
}

Future<void> updateComment(String commentId, String newContent) async {
  try {
    try {
      await _sb.from('comments').update({'body': newContent}).eq('id', commentId);
    } catch (_) {
      await _sb.from('comments').update({'content': newContent}).eq('id', commentId);
    }

    // حدّث المنشن: احذف القديمة ثم أضف الجديدة
    await _deleteMentionsForComment(commentId);
    await _saveMentionsForComment(commentId: commentId, text: newContent);
  } catch (e) {
    if (e.toString().contains('403')) {
      throw Exception('تعذّر التعديل: صلاحيات RLS تمنع العملية (403).');
    }
    rethrow;
  }
}

Future<void> deleteComment(String commentId) async {
  try {
    await _sb.from('comments').delete().eq('id', commentId);
    // تنظيف منشن معلّقة (إن وُجدت الجداول)
    await _deleteMentionsForComment(commentId);
  } catch (e) {
    if (e.toString().contains('403')) {
      throw Exception('تعذّر الحذف: صلاحيات RLS تمنع العملية (403).');
    }
    rethrow;
  }
}

/// ========= إعجاب/حفظ/مشاهدة/مشاركة =========

Future<bool> toggleLike(String postId) async {
  try {
    final res = await _sb.rpc('toggle_like', params: {'p_post': postId});
    if (res is List && res.isNotEmpty) {
      final first = res.first;
      if (first is Map && first['liked'] != null) {
        return first['liked'] == true;
      }
    }
    if (res is Map && res['liked'] != null) {
      return res['liked'] == true;
    }
    return true;
  } catch (_) {
    final uid = _sb.auth.currentUser?.id;
    if (uid == null) {
      throw Exception('Not authenticated');
    }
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
        return true;
      } else {
        await _sb.from('likes').delete().match({'post_id': postId, 'user_id': uid});
        return false;
      }
    } catch (e) {
      rethrow;
    }
  }
}

/// مثل toggleLike لكن للحفظ
Future<bool> toggleSave(String postId) async {
  try {
    final res = await _sb.rpc('toggle_save', params: {'p_post': postId});
    if (res is List && res.isNotEmpty) {
      final first = res.first;
      if (first is Map && first['saved'] != null) {
        return first['saved'] == true;
      }
    }
    if (res is Map && res['saved'] != null) {
      return res['saved'] == true;
    }
    return true;
  } catch (_) {
    final uid = _sb.auth.currentUser?.id;
    if (uid == null) {
      throw Exception('Not authenticated');
    }
    try {
      final existing = await _sb
          .from('saves')
          .select('post_id,user_id')
          .match({'post_id': postId, 'user_id': uid})
          .maybeSingle();

      if (existing == null) {
        await _sb
            .from('saves')
            .upsert({'post_id': postId, 'user_id': uid}, onConflict: 'post_id,user_id');
        return true;
      } else {
        await _sb.from('saves').delete().match({'post_id': postId, 'user_id': uid});
        return false;
      }
    } catch (e) {
      rethrow;
    }
  }
}

/// تسجيل مشاهدة آمن مع fallback 400/409
Future<void> upsertViewSafe(String postId) async {
  try {
    final uid = _sb.auth.currentUser?.id;
    if (uid != null) {
      try {
        await _sb.from('views').upsert(
              {'post_id': postId, 'user_id': uid},
              onConflict: 'post_id,user_id',
            );
      } catch (e) {
        final s = e.toString().toLowerCase();
        if (s.contains('400') || s.contains('bad request')) {
          try {
            await _sb.from('views').insert({'post_id': postId, 'user_id': uid});
          } catch (ee) {
            if (!ee.toString().toLowerCase().contains('conflict') &&
                !ee.toString().contains('409')) {
              rethrow;
            }
          }
        } else if (!s.contains('conflict') && !s.contains('409')) {
          rethrow;
        }
      }
    } else {
      try {
        await _sb.from('views').insert({'post_id': postId});
      } catch (e) {
        final s = e.toString().toLowerCase();
        if (!s.contains('conflict') && !s.contains('409')) rethrow;
      }
    }
  } catch (_) {}
}

/// تسجيل مشاركة آمن مع fallback 400/409
Future<void> upsertShareSafe(String postId) async {
  try {
    final uid = _sb.auth.currentUser?.id;
    if (uid != null) {
      try {
        await _sb.from('shares').upsert(
              {'post_id': postId, 'user_id': uid},
              onConflict: 'post_id,user_id',
            );
      } catch (e) {
        final s = e.toString().toLowerCase();
        if (s.contains('400') || s.contains('bad request')) {
          try {
            await _sb.from('shares').insert({'post_id': postId, 'user_id': uid});
          } catch (ee) {
            if (!ee.toString().toLowerCase().contains('conflict') &&
                !ee.toString().contains('409')) {
              rethrow;
            }
          }
        } else if (!s.contains('conflict') && !s.contains('409')) {
          rethrow;
        }
      }
    } else {
      try {
        await _sb.from('shares').insert({'post_id': postId});
      } catch (e) {
        final s = e.toString().toLowerCase();
        if (!s.contains('conflict') && !s.contains('409')) rethrow;
      }
    }
  } catch (_) {}
}

/// الاشتراك اللحظي في تعليقات منشور
RealtimeChannel openCommentsRealtime(
  String postId, {
  required void Function(PostgresChangePayload payload) onEvent,
}) {
  final ch = _sb.channel('comments_post_$postId');
  ch
      .onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: 'comments',
        filter: PostgresChangeFilter(
          type: PostgresChangeFilterType.eq,
          column: 'post_id',
          value: postId,
        ),
        callback: onEvent,
      )
      .subscribe();
  return ch;
}
