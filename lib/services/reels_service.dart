// lib/services/reels_service.dart
import 'dart:async';
import 'package:supabase_flutter/supabase_flutter.dart';

/// خدمة موحّدة لريلز مبنية على جدول posts (post_type='reel')
/// NOTE: تأكّد من وجود RLS وسياسات مناسبة.
class ReelsService {
  ReelsService._();
  static final ReelsService I = ReelsService._();

  final _sb = Supabase.instance.client;

  // ========= Helpers =========

  Map<String, dynamic> _toMap(dynamic r) =>
      (r is Map<String, dynamic>) ? r : Map<String, dynamic>.from(r as Map);

  int _asInt(dynamic v) {
    if (v == null) return 0;
    if (v is int) return v;
    if (v is num) return v.toInt();
    if (v is String) return int.tryParse(v) ?? 0;
    return 0;
  }

  Future<bool> _tableExists(String table) async {
    try {
      // محاولة بسيطة: حد أقصى صف 1 — إن فشل نعتبره غير موجود
      await _sb.from(table).select('count').limit(1);
      return true;
    } catch (_) {
      return false;
    }
  }

  // ========= Fetch / Stream =========

  /// يجلب أحدث الريلز. يحاول أولًا من عرض counts إن وُجد، ثم يرجع إلى posts.
  Future<List<Map<String, dynamic>>> fetchLatest({int limit = 50}) async {
    // نحاول عرض موحّد إن كان موجودًا
    try {
      final hasView = await _tableExists('posts_with_counts_view');
      if (hasView) {
        final rows = await _sb
            .from('posts_with_counts_view')
            .select('*')
            .eq('post_type', 'reel')
            .order('created_at', ascending: false)
            .limit(limit);
        return (rows as List).map(_toMap).toList();
      }
    } catch (_) {
      // سيجري fallback أدناه
    }

    final rows = await _sb
        .from('posts')
        .select('*')
        .eq('post_type', 'reel')
        .order('created_at', ascending: false)
        .limit(limit);

    return (rows as List).map(_toMap).toList();
  }

  /// بث حي للريلز حسب post_type.
  /// ملاحظة: Supabase stream لا يدعم views، لذلك نستند إلى posts مباشرة.
  Stream<List<Map<String, dynamic>>> streamReels() {
    return _sb
        .from('posts')
        .stream(primaryKey: ['id'])
        .eq('post_type', 'reel')
        .order('created_at', ascending: false)
        .map((rows) => rows.map(_toMap).toList());
  }

  /// يجلب صف ريل واحد (يحاول من العرض إن وُجد، وإلا من posts)
  Future<Map<String, dynamic>?> getReelById(String postId) async {
    try {
      final hasView = await _tableExists('posts_with_counts_view');
      if (hasView) {
        final row = await _sb
            .from('posts_with_counts_view')
            .select('*')
            .eq('id', postId)
            .eq('post_type', 'reel')
            .maybeSingle();
        return row == null ? null : _toMap(row);
      }
    } catch (_) {}
    final row = await _sb
        .from('posts')
        .select('*')
        .eq('id', postId)
        .eq('post_type', 'reel')
        .maybeSingle();
    return row == null ? null : _toMap(row);
  }

  // ========= Create / Update / Delete =========

  /// إنشاء ريل جديد على posts
  Future<String> createReel({
    required String videoUrl,
    String? caption,
    bool preferContain = false,
  }) async {
    final uid = _sb.auth.currentUser?.id;
    if (uid == null) throw 'not-authenticated';

    final payload = <String, dynamic>{
      'author_id': uid,
      'post_type': 'reel',
      // (اختياري) بعض الأكواد تستخدم type أيضًا:
      'type': 'reel',
      'media_url': videoUrl.trim(),
      'media_urls': [videoUrl.trim()],
      'prefer_contain': preferContain,
    };
    if (caption != null && caption.trim().isNotEmpty) {
      final c = caption.trim();
      payload['caption'] = c;
      payload['body'] = c;
      payload['content'] = c;
    }

    final row = await _sb.from('posts').insert(payload).select('id').single();
    return row['id'].toString();
  }

  /// تعديل الريل (caption/media_url) — على posts
  Future<void> updateReel({
    required String postId,
    String? caption,
    String? videoUrl,
  }) async {
    final data = <String, dynamic>{
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    };
    if (caption != null) {
      final c = caption.trim().isEmpty ? null : caption.trim();
      data['caption'] = c;
      data['body'] = c;
      data['content'] = c;
    }
    if (videoUrl != null && videoUrl.trim().isNotEmpty) {
      data['media_url'] = videoUrl.trim();
      data['media_urls'] = [videoUrl.trim()];
    }
    await _sb.from('posts').update(data).eq('id', postId).eq('post_type', 'reel');
  }

  Future<void> deleteReel(String postId) async {
    await _sb.from('posts').delete().match({'id': postId, 'post_type': 'reel'});
  }

  // ========= Interactions (likes / saves / shares / views) =========

  /// Toggle like في جدول likes العام (post_id,user_id)
  /// يحاول عبر RPC: rpc_toggle_like(post_id uuid), وإلا fallback.
  Future<void> toggleLike(String postId) async {
    final uid = _sb.auth.currentUser?.id;
    if (uid == null) return;

    // 1) جرّب RPC إن وُجد
    try {
      await _sb.rpc('rpc_toggle_like', params: {'p_post_id': postId});
      return;
    } catch (_) {
      // 2) Fallback: استعلم، ثم احذف/أدرج
    }

    try {
      final liked = await isLiked(postId);
      if (liked) {
        await _sb.from('likes').delete().match({'post_id': postId, 'user_id': uid});
      } else {
        await _sb
            .from('likes')
            .upsert({'post_id': postId, 'user_id': uid}, onConflict: 'post_id,user_id');
      }
    } catch (_) {}
  }

  Future<bool> isLiked(String postId) async {
    final uid = _sb.auth.currentUser?.id;
    if (uid == null) return false;
    final res = await _sb
        .from('likes')
        .select('post_id')
        .eq('post_id', postId)
        .eq('user_id', uid)
        .maybeSingle();
    return res != null;
  }

  /// Toggle save في جدول saves العام (post_id,user_id)
  /// يحاول عبر RPC: rpc_toggle_save(post_id uuid)، وإلا fallback.
  Future<void> toggleSave(String postId) async {
    final uid = _sb.auth.currentUser?.id;
    if (uid == null) return;

    // 1) جرّب RPC إن وُجد
    try {
      await _sb.rpc('rpc_toggle_save', params: {'p_post_id': postId});
      return;
    } catch (_) {
      // 2) Fallback: استعلم، ثم احذف/أدرج
    }

    try {
      final saved = await isSaved(postId);
      if (saved) {
        await _sb.from('saves').delete().match({'post_id': postId, 'user_id': uid});
      } else {
        await _sb
            .from('saves')
            .upsert({'post_id': postId, 'user_id': uid}, onConflict: 'post_id,user_id');
      }
    } catch (_) {}
  }

  Future<bool> isSaved(String postId) async {
    final uid = _sb.auth.currentUser?.id;
    if (uid == null) return false;
    final res = await _sb
        .from('saves')
        .select('post_id')
        .eq('post_id', postId)
        .eq('user_id', uid)
        .maybeSingle();
    return res != null;
  }

  /// زيادة عدّاد المشاركة — يوافق تسمية الحقل في الصفحة: shares_count
  /// يحاول عبر RPC: rpc_increment_share(post_id uuid) ثم fallback.
  Future<void> incrementShare(String postId) async {
    // 1) RPC إن وُجد
    try {
      await _sb.rpc('rpc_increment_share', params: {'p_post_id': postId});
      return;
    } catch (_) {
      // 2) Fallback: قراءة ثم تحديث
    }

    try {
      final row = await _sb
          .from('posts')
          .select('shares_count')
          .eq('id', postId)
          .maybeSingle();
      final current = _asInt(row?['shares_count']);
      await _sb.from('posts').update({'shares_count': current + 1}).eq('id', postId);
    } catch (_) {}
  }

  /// تسجيل مشاهدة — يحاول عبر RPC rpc_add_view(post_id uuid) أولًا؛
  /// ثم fallback إلى جدول views العام (post_id,user_id) مع upsert/insert.
  Future<void> addView(String postId) async {
    // 1) جرّب RPC
    try {
      await _sb.rpc('rpc_add_view', params: {'p_post_id': postId});
      return;
    } catch (_) {
      // 2) Fallback
    }

    try {
      final uid = _sb.auth.currentUser?.id;
      if (uid != null) {
        // upsert ثم fallback insert عند بعض القيود
        try {
          await _sb.from('views').upsert(
                {'post_id': postId, 'user_id': uid},
                onConflict: 'post_id,user_id',
              );
        } catch (_) {
          try {
            await _sb.from('views').insert({'post_id': postId, 'user_id': uid});
          } catch (_) {}
        }
      } else {
        // زائر غير مسجّل
        try {
          await _sb.from('views').insert({'post_id': postId});
        } catch (_) {}
      }
    } catch (_) {}
  }

  // ========= Comments (comments أو reels_comments كاحتياطي) =========

  Future<String> addComment({
    required String postId,
    required String content,
    String? parentId,
  }) async {
    // نحاول جدول comments (post_id)، وإن فشل نستخدم reels_comments (reel_id)
    try {
      final inserted = await _sb
          .from('comments')
          .insert({
            'post_id': postId,
            'content': content,
            if (parentId != null) 'parent_id': parentId,
          })
          .select('id')
          .single();
      return inserted['id'].toString();
    } catch (_) {
      final inserted = await _sb
          .from('reels_comments')
          .insert({
            'reel_id': postId, // ملاحظة: نعامل postId كـ reel_id للتوافق الخلفي
            'content': content,
            if (parentId != null) 'parent_id': parentId,
          })
          .select('id')
          .single();
      return inserted['id'].toString();
    }
  }

  Future<void> deleteComment(String commentId) async {
    try {
      await _sb.from('comments').delete().eq('id', commentId);
    } catch (_) {
      await _sb.from('reels_comments').delete().eq('id', commentId);
    }
  }

  Future<void> updateComment({
    required String commentId,
    required String content,
  }) async {
    try {
      await _sb.from('comments').update({'content': content}).eq('id', commentId);
    } catch (_) {
      await _sb.from('reels_comments').update({'content': content}).eq('id', commentId);
    }
  }

  // ========= Profiles / Search =========

  Future<Map<String, Map<String, dynamic>>> loadProfiles(Set<String> userIds) async {
    if (userIds.isEmpty) return {};
    final rows = await _sb
        .from('profiles')
        .select('id,name,avatar_url')
        .inFilter('id', userIds.toList());
    final list = (rows as List).map(_toMap).toList();
    return {for (final r in list) r['id'].toString(): r};
  }

  /// بحث نصّي في وصف الريلز من posts
  Future<List<Map<String, dynamic>>> searchReels(
    String query, {
    int limit = 50,
  }) async {
    final q = query.trim();
    if (q.isEmpty) return fetchLatest(limit: limit);
    final rows = await _sb
        .from('posts')
        .select('*')
        .eq('post_type', 'reel')
        .or('caption.ilike.%$q%,body.ilike.%$q%,content.ilike.%$q%')
        .order('created_at', ascending: false)
        .limit(limit);
    return (rows as List).map(_toMap).toList();
  }
}
