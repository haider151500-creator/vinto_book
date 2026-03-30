// lib/shared/post_bridge.dart
//
// جسر موحّد لقراءة/نشر/الاستماع للمنشورات مع تطبيع الصور
// - يحل اختلاف صيغ الصور (List / JSON String / Comma / Lines).
// - يمنع التكرار ويكتب media_urls (List) و media_url (JSON String) عند النشر.
// - يضيف images_count + prefer_contain لعرض الصور بلا قص (BoxFit.contain).
// - قوي ضد الحالات المشوّهة مثل: ["\"https://...\""] أو JSON متداخل.
// - ✅ القراءة في البروفايل تتحمّل سجلات user_id القديمة وتدمجها مع author_id.
// - ✅ Realtime للبروفايل الآن باشتراك واحد مع فلترة محلية (لا تكرار).
// - ✅ updatePostContent: تعديل نص المنشور وإرجاع الصفّ المحدّث.
// - ✅ subscribeToFeed: بثّ حيّ للـ Feed عند INSERT/UPDATE/DELETE على posts.
// - ✅ canonicalizeRead تُوحِّد النص في حقل content لمنع رجوع نص قديم.
// - ✅ جديد: دعم الفيديو/الريلز عبر video_url + type: 'reel' (فصل الفيديو عن الصور)

import 'dart:convert';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:postgrest/postgrest.dart'; // لإتاحة PostgrestException و PostgrestFilterBuilder

class PostBridge {
  static final SupabaseClient _sb = Supabase.instance.client;

  // أعمدة القراءة القياسية من الـ view
  static const String _selectCols = r'''
    id, author_id, author_name, author_avatar_url,
    content, media_url, media_urls, image_url, created_at,
    likes_count:v_likes_count,
    comments_count:v_comments_count,
    saves_count:v_saves_count,
    views_count:v_views_count,
    shares_count:v_shares_count,
    is_liked, is_saved
  ''';

  // نلتقط http/https حتى قبل محارف الإغلاق / الفواصل الشائعة
  static final RegExp _urlRx = RegExp(r"""https?:\/\/[^\s'"\]\)\}\>,]+""");

  // ✅ تمييز روابط الفيديو بالامتدادات الشائعة
  static final RegExp _videoExtRx = RegExp(
    r'\.(mp4|mov|m4v|webm|mkv|avi|m3u8)(\?.*)?$',
    caseSensitive: false,
  );

  static bool _isVideoUrl(String u) => _videoExtRx.hasMatch(u);
  static bool _isHttp(String u) => u.startsWith('http://') || u.startsWith('https://');

  static String _stripEdgeJunk(String s) {
    var t = s.trim();
    while (t.isNotEmpty &&
        (t.startsWith('"') ||
            t.startsWith("'") ||
            t.startsWith('\\') ||
            t.startsWith('[') ||
            t.startsWith('(') ||
            t.startsWith('{') ||
            t.startsWith('<'))) {
      t = t.substring(1).trimLeft();
    }
    while (t.isNotEmpty &&
        (t.endsWith('"') ||
            t.endsWith("'") ||
            t.endsWith('\\') ||
            t.endsWith(']') ||
            t.endsWith(')') ||
            t.endsWith('}') ||
            t.endsWith('>') ||
            t.endsWith(',') ||
            t.endsWith(';') ||
            t.endsWith('.'))) {
      t = t.substring(0, t.length - 1).trimRight();
    }
    t = t.replaceAll(r'\"', '"');
    t = t.replaceAll(r"\'", "'");
    t = t.replaceAll(r'\\', '\\');
    t = t.replaceAll(r'\/', '/');
    return t.trim();
  }

  static String _dedupeKey(String u) {
    var s = _stripEdgeJunk(u);
    final i = s.indexOf('?');
    if (i > 0) s = s.substring(0, i);
    return s;
  }

  static List<String> _dedupeUrlsSmart(Iterable<String> urls) {
    final map = <String, String>{};
    for (final u in urls) {
      final cleaned = _stripEdgeJunk(u);
      if (cleaned.isEmpty) continue;
      final k = _dedupeKey(cleaned);
      map.putIfAbsent(k, () => cleaned);
    }
    return map.values.toList();
  }

  static dynamic _deepJsonDecode(dynamic v) {
    dynamic cur = v;
    for (var i = 0; i < 3; i++) {
      if (cur is String) {
        final s = cur.trim();
        if ((s.startsWith('[') && s.endsWith(']')) ||
            (s.startsWith('{') && s.endsWith('}')) ||
            (s.startsWith('"[') && s.endsWith(']"'))) {
          try {
            cur = jsonDecode(s);
            continue;
          } catch (_) {
            return v;
          }
        }
      } else if (cur is List || cur is Map) {
        return cur;
      }
      break;
    }
    return cur;
  }

  static String? _normalizeUrl(String? u) {
    if (u == null) return null;
    var s = u.trim();
    if (s.isEmpty) return null;

    final dj = _deepJsonDecode(s);
    if (dj is List && dj.isNotEmpty) {
      s = dj.first.toString();
    } else if (dj is String) {
      s = dj;
    }

    final m = _urlRx.firstMatch(s);
    if (m != null) s = m.group(0)!;

    s = _stripEdgeJunk(s);

    if (s.startsWith('http://') || s.startsWith('https://')) return s;
    if (s.startsWith('//')) return 'https:$s';
    if (s.contains('.supabase.co/')) {
      return s.startsWith('https://') ? s : 'https://$s';
    }
    return null;
  }

  static List<String> _extractUrlsAny(dynamic raw) {
    final out = <String>[];

    void addOne(dynamic v) {
      if (v == null) return;

      final dj = _deepJsonDecode(v);
      if (dj is Iterable) {
        for (final x in dj) addOne(x);
        return;
      } else if (dj is Map) {
        final cand =
            (dj['url'] ?? dj['path'] ?? dj['downloadUrl'] ?? dj['href'])?.toString();
        final n = _normalizeUrl(cand);
        if (n != null) out.add(n);
        return;
      } else if (dj is! String) {
        final n = _normalizeUrl(dj.toString());
        if (n != null) out.add(n);
        return;
      }

      final s = (dj as String).trim();
      if (s.isEmpty) return;

      final matches = _urlRx.allMatches(s);
      if (matches.isNotEmpty) {
        for (final mm in matches) {
          final n = _normalizeUrl(mm.group(0));
          if (n != null) out.add(n);
        }
        return;
      }

      final n = _normalizeUrl(s);
      if (n != null) out.add(n);
    }

    addOne(raw);
    return _dedupeUrlsSmart(out);
  }

  static String? _pickLeadImage(Map<String, dynamic> p) {
    final iu = _normalizeUrl(p['image_url']?.toString());
    if (iu != null) return iu;

    final mu = p['media_urls'];
    if (mu is List && mu.isNotEmpty) {
      final s = _normalizeUrl(mu.first?.toString());
      if (s != null) return s;
    }

    final raw = p['media_url']?.toString();
    if (raw != null && raw.trim().isNotEmpty) {
      final urls = _extractUrlsAny(raw);
      if (urls.isNotEmpty) return urls.first;
    }
    return null;
  }

  static int _int(dynamic v) {
    if (v == null) return 0;
    if (v is int) return v;
    if (v is num) return v.toInt();
    return int.tryParse('$v') ?? 0;
  }

  static bool _bool(dynamic v) {
    if (v == null) return false;
    if (v is bool) return v;
    if (v is int) return v != 0;
    if (v is String) return v == '1' || v.toLowerCase() == 'true';
    return false;
  }

  /// تطبيع صف واحد ليتوافق مع PostCard/الواجهات
  static Map<String, dynamic> canonicalizeRead(
    Map row, {
    String? fallbackAuthorName,
    String? fallbackAuthorAvatar,
    bool preferContain = true,
  }) {
    final m = Map<String, dynamic>.from(row);

    // هوية الكاتب (توافق قديم)
    m['author_id'] = (m['author_id'] ?? m['user_id'] ?? m['uid'])?.toString();
    m['author_name'] =
        (m['author_name'] ?? m['full_name'] ?? m['name'] ?? fallbackAuthorName ?? 'المستخدم')
            .toString();
    m['author_avatar_url'] =
        (m['author_avatar_url'] ?? m['avatar_url'] ?? fallbackAuthorAvatar)?.toString();

    // توحيد النص داخل content دائمًا لمنع رجوع نص قديم من caption/body
    final text = (m['content'] ?? m['caption'] ?? m['body'])?.toString();
    m['content'] = (text == null || text.trim().isEmpty) ? null : text.trim();

    // ===== الصور/الفيديو =====
    // التقط video_url إن كان موجودًا أصلاً في الصف (من view/جدول)
    final String? existingVideo = _normalizeUrl(m['video_url']?.toString());

    // اجمع كل الروابط من الحقول الممكنة
    List<String> urls = [];
    urls.addAll(_extractUrlsAny(m['media_urls']));
    if (urls.isEmpty) urls.addAll(_extractUrlsAny(m['media_url']));
    if (urls.isEmpty) {
      urls.addAll(_extractUrlsAny(m['content']));
      urls.addAll(_extractUrlsAny(m['caption']));
      urls.addAll(_extractUrlsAny(m['body']));
    }
    urls = _dedupeUrlsSmart(urls).where(_isHttp).toList();

    // حدّد فيديو أول إن وجد (أولوية لـ existingVideo)
    String? firstVideo = existingVideo;
    if (firstVideo == null) {
      final idx = urls.indexWhere((u) => _isVideoUrl(u));
      if (idx != -1) {
        firstVideo = urls[idx];
      }
    }

    // صَفِّ الصور فقط
    final List<String> imageUrls = urls.where((u) => !_isVideoUrl(u)).toList();
    final lead = imageUrls.isNotEmpty ? imageUrls.first : _pickLeadImage(m);

    m['images'] = imageUrls;
    m['media_urls'] = imageUrls;
    m['image_url'] = lead;

    // مرّر الفيديو + النوع
    final incomingType = (m['type'] ?? '').toString().toLowerCase();
    if (firstVideo != null) {
      m['video_url'] = firstVideo;
      if (incomingType.isEmpty) {
        m['type'] = 'reel';
      } else {
        m['type'] = incomingType;
      }
    } else if (incomingType.isNotEmpty) {
      m['type'] = incomingType;
    }

    // العدادات + حالات التفاعل
    m['likes_count'] = _int(m['likes_count'] ?? m['v_likes_count']);
    m['comments_count'] = _int(m['comments_count'] ?? m['v_comments_count']);
    m['saves_count'] = _int(m['saves_count'] ?? m['v_saves_count']);
    m['views_count'] = _int(m['views_count'] ?? m['v_views_count']);
    m['shares_count'] = _int(m['shares_count'] ?? m['v_shares_count']);
    m['is_liked'] = _bool(m['is_liked']);
    m['is_saved'] = _bool(m['is_saved']);

    m['images_count'] = imageUrls.length;
    m['prefer_contain'] = preferContain;

    return m;
  }

  // ===== Reads =====

  static Future<List<Map<String, dynamic>>> fetchUserPosts(
    String userId, {
    String? q,
    String? fallbackAuthorName,
    String? fallbackAuthorAvatar,
    bool preferContain = true,
  }) async {
    // A) حيث author_id == userId من الـ view
    PostgrestFilterBuilder qbA = _sb
        .from('posts_with_counts_view')
        .select(_selectCols)
        .eq('author_id', userId);

    if (q != null && q.trim().isNotEmpty) {
      qbA = qbA.filter('content', 'ilike', '%${q.trim()}%');
    }

    final resA = await qbA.order('created_at', ascending: false);
    final rowsA = (resA as List).cast<Map>();

    // B) IDs من جدول posts حيث user_id == userId (توافق قديم) أو author_id == userId
    final resIds = await _sb
        .from('posts')
        .select('id, author_id, user_id')
        .or('user_id.eq.$userId,author_id.eq.$userId')
        .order('created_at', ascending: false);

    final idsAll = (resIds as List)
        .cast<Map>()
        .map((r) => (r['id'] ?? '').toString())
        .where((s) => s.isNotEmpty)
        .toList();

    final haveA = rowsA.map((m) => (m['id'] ?? '').toString()).toSet();
    final extraIds = idsAll.where((id) => !haveA.contains(id)).toList();

    List<Map> rowsB = const <Map>[];
    if (extraIds.isNotEmpty) {
      PostgrestFilterBuilder qbB = _sb
          .from('posts_with_counts_view')
          .select(_selectCols)
          // ✅ الصيغة الصحيحة مع postgrest ^2.4.x
          .inFilter('id', extraIds);

      if (q != null && q.trim().isNotEmpty) {
        qbB = qbB.filter('content', 'ilike', '%${q.trim()}%');
      }

      final resB = await qbB.order('created_at', ascending: false);
      rowsB = (resB as List).cast<Map>();
    }

    final byId = <String, Map<String, dynamic>>{};
    void addAll(List<Map> src) {
      for (final r in src) {
        final n = canonicalizeRead(
          r,
          fallbackAuthorName: fallbackAuthorName,
          fallbackAuthorAvatar: fallbackAuthorAvatar,
          preferContain: preferContain,
        );
        final id = (n['id'] ?? '').toString();
        if (id.isNotEmpty) byId[id] = n;
      }
    }

    addAll(rowsA);
    addAll(rowsB);

    final list = byId.values.toList()
      ..sort((a, b) => (b['created_at'] ?? '').toString().compareTo(
            (a['created_at'] ?? '').toString(),
          ));
    return list;
  }

  // ===== Realtime (Profile) =====
  static RealtimeChannel subscribeToUserPosts({
    required String userId,
    required void Function(String evt, Map<String, dynamic> row) onData,
    bool preferContain = true,
  }) {
    final ch = _sb.channel('post_bridge_user_$userId');

    ch.onPostgresChanges(
      event: PostgresChangeEvent.all,
      schema: 'public',
      table: 'posts',
      callback: (payload) async {
        final evtStr = _evtToString(payload.eventType);
        final raw = Map<String, dynamic>.from(
          payload.newRecord ?? payload.oldRecord ?? const {},
        );

        final aid = (raw['author_id'] ?? '').toString();
        final uid = (raw['user_id'] ?? '').toString();

        if (aid != userId && uid != userId) return;

        final id = (raw['id'] ?? '').toString();
        if (id.isEmpty) return;

        final rows = await _sb
            .from('posts_with_counts_view')
            .select(_selectCols)
            .eq('id', id)
            .limit(1);

        if (rows is List && rows.isNotEmpty) {
          final m = Map<String, dynamic>.from(rows.first as Map);
          final n = canonicalizeRead(m, preferContain: preferContain);
          onData(evtStr, n);
        } else {
          final n = canonicalizeRead(raw, preferContain: preferContain);
          onData(evtStr, n);
        }
      },
    );

    ch.subscribe();
    return ch;
  }

  // ===== Realtime (Feed) =====
  static RealtimeChannel subscribeToFeed({
    required void Function(String evt, Map<String, dynamic> row) onData,
    bool preferContain = true,
  }) {
    final ch = _sb.channel('post_bridge_feed');

    ch.onPostgresChanges(
      event: PostgresChangeEvent.all,
      schema: 'public',
      table: 'posts',
      callback: (payload) async {
        final evtStr = _evtToString(payload.eventType);
        final id = (payload.newRecord ?? payload.oldRecord)?['id']?.toString();
        if (id == null || id.isEmpty) return;

        final rows = await _sb
            .from('posts_with_counts_view')
            .select(_selectCols)
            .eq('id', id)
            .limit(1);

        if (rows is List && rows.isNotEmpty) {
          final m = Map<String, dynamic>.from(rows.first as Map);
          final n = canonicalizeRead(m, preferContain: preferContain);
          onData(evtStr, n);
        } else if (payload.newRecord != null) {
          final m = Map<String, dynamic>.from(payload.newRecord!);
          final n = canonicalizeRead(m, preferContain: preferContain);
          onData(evtStr, n);
        }
      },
    );

    ch.subscribe();
    return ch;
  }

  static String _evtToString(PostgresChangeEvent evt) {
    switch (evt) {
      case PostgresChangeEvent.insert:
        return 'INSERT';
      case PostgresChangeEvent.update:
        return 'UPDATE';
      case PostgresChangeEvent.delete:
        return 'DELETE';
      case PostgresChangeEvent.all:
        return 'ALL';
    }
  }

  // ===== Writes =====

  static Future<void> publishPost({
    required String authorId,
    String? content,
    List<String>? media,
    String? videoUrl,          // ✅ جديد
    String privacy = 'public',
    String? type,              // ✅ جديد
  }) async {
    final urls = _dedupeUrlsSmart(
      (media ?? [])
          .where((u) => u is String && u.toString().trim().isNotEmpty)
          .map((u) => u.toString().trim()),
    ).where(_isHttp).toList();

    final String? vurl = _normalizeUrl(videoUrl);
    final bool hasVideo = vurl != null && _isVideoUrl(vurl);

    final payload = <String, dynamic>{
      'author_id': authorId,
      'content': (content?.trim().isNotEmpty ?? false) ? content!.trim() : null,
      'image_url': (!hasVideo && urls.isNotEmpty) ? urls.first : null,
      'media_urls': urls,                          // jsonb نظيف (صور فقط)
      'media_url': urls.isNotEmpty ? jsonEncode(urls) : null, // توافق قديم
      'privacy': privacy,
    };

    if (hasVideo) {
      payload['video_url'] = vurl;
      payload['type'] = (type ?? 'reel');
    } else if ((type ?? '').isNotEmpty) {
      payload['type'] = type;
    }

    await _sb.from('posts').insert(payload);
  }

  static Future<Map<String, dynamic>?> updatePostContent({
    required String postId,
    required String editorId, // احتفظنا به للتوافق إن احتجته للمراجعة/سجل
    required String newContent,
  }) async {
    final content = newContent.trim();
    await _sb.from('posts').update({'content': content}).eq('id', postId);

    final rows = await _sb
        .from('posts_with_counts_view')
        .select(_selectCols)
        .eq('id', postId)
        .limit(1);

    if (rows is List && rows.isNotEmpty) {
      final m = Map<String, dynamic>.from(rows.first as Map);
      return canonicalizeRead(m);
    }
    return null;
  }

  /// ===== Delete =====
  /// يحذف منشورًا يملكه المستخدم الحالي. يتطلب RLS:
  ///   using (auth.uid() = author_id)
  static Future<bool> deletePost({
    required String postId,
    required String currentUserId,
  }) async {
    // محاولة حذف مباشرة — تعمل إذا كانت سياسة RLS تسمح لصاحب المنشور بالحذف.
    try {
      await _sb
          .from('posts')
          .delete()
          .eq('id', postId)
          .eq('author_id', currentUserId);
      return true;
    } on PostgrestException catch (_) {
      // في حال رفض RLS أو خطأ، نعيد false
      return false;
    } catch (_) {
      return false;
    }
  }
}
