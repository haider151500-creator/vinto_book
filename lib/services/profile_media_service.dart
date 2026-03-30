// lib/services/profile_media_service.dart
//
// خدمة موحّدة لإدارة وسائط الملف الشخصي:
// - رفع وتحديث صورة الملف (Avatar) وصورة الغلاف (Cover)
// - سجلّ تاريخ للصور مع تعديل الوصف/حذف/تعيين الحالية
// - إنشاء منشور "قام X بتحديث صورة الملف/الغلاف" مع احترام الخصوصية
// - فحص حالة القصص (عام/أصدقاء)
// تعتمد على جداول:
//   profiles(id, avatar_url, cover_url, cover_align_y, friends_only_profile, name)
//   profile_photos(id, user_id, url, caption, created_at)
//   cover_photos(id, user_id, url, caption, created_at)
//   posts(...)
//   stories(user_id, privacy, created_at, expires_at)
//
// ملاحظات:
// - جميع الدوال تتحمل الأخطاء ولا ترمي إلا عند الضرورة.
// - الدوال تُعيد قيمًا مفيدة وتحرص على عدم كسر الواجهة عند غياب أعمدة/جداول.

import 'dart:typed_data';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class ProfileMediaService {
  ProfileMediaService._();
  static final ProfileMediaService I = ProfileMediaService._();

  final SupabaseClient _sb = Supabase.instance.client;

  // Buckets
  static const String _avatarsBucket = 'avatars';
  static const String _coversBucket = 'covers';

  // ======= أدوات داخلية =======

  String _bust(String url) =>
      '$url?v=${DateTime.now().microsecondsSinceEpoch}';

  bool _looksMissing(Object e) {
    final s = e.toString().toLowerCase();
    return s.contains('pgrst204') ||
        s.contains('could not find') ||
        s.contains('does not exist') ||
        s.contains('schema cache') ||
        (s.contains('column') && s.contains('not find'));
  }

  Future<String?> _currentUserId() async {
    return _sb.auth.currentUser?.id;
  }

  Future<Map<String, dynamic>?> _loadProfile(String uid) async {
    try {
      final row = await _sb
          .from('profiles')
          .select(
              'id, name, avatar_url, cover_url, cover_align_y, friends_only_profile')
          .eq('id', uid)
          .maybeSingle();
      return row;
    } catch (_) {
      return null;
    }
  }

  // ======= جلب سجلّ الصور =======

  Future<List<Map<String, dynamic>>> fetchAvatarHistory(String userId) async {
    try {
      final rows = await _sb
          .from('profile_photos')
          .select('id, url, caption, created_at')
          .eq('user_id', userId)
          .order('created_at', ascending: false);
      return (rows as List).cast<Map<String, dynamic>>();
    } catch (_) {
      return <Map<String, dynamic>>[];
    }
  }

  Future<List<Map<String, dynamic>>> fetchCoverHistory(String userId) async {
    try {
      final rows = await _sb
          .from('cover_photos')
          .select('id, url, caption, created_at')
          .eq('user_id', userId)
          .order('created_at', ascending: false);
      return (rows as List).cast<Map<String, dynamic>>();
    } catch (_) {
      return <Map<String, dynamic>>[];
    }
  }

  // ======= رفع الأفاتار =======

  Future<String> uploadAvatarXFile(XFile file, {String? caption}) async {
    final bytes = await file.readAsBytes();
    return uploadAvatarBytes(bytes, caption: caption);
  }

  Future<String> uploadAvatarBytes(Uint8List bytes, {String? caption}) async {
    final uid = await _currentUserId();
    if (uid == null) {
      throw Exception('لا توجد جلسة مستخدم');
    }
    final path = '$uid/${DateTime.now().microsecondsSinceEpoch}.jpg';
    await _sb.storage.from(_avatarsBucket).uploadBinary(
          path,
          bytes,
          fileOptions:
              const FileOptions(upsert: false, contentType: 'image/jpeg'),
        );
    final url = _bust(_sb.storage.from(_avatarsBucket).getPublicUrl(path));

    // أضف إلى سجلّ الأفاتار
    try {
      await _sb.from('profile_photos').insert({
        'user_id': uid,
        'url': url,
        'caption': caption,
        'created_at': DateTime.now().toUtc().toIso8601String(),
      });
    } catch (_) {}

    // حدّث بروفايل
    try {
      await _sb.from('profiles').update({'avatar_url': url}).eq('id', uid);
    } catch (_) {}

    // منشور تحديث
    try {
      await _createUpdatePost(type: 'avatar_update', imgUrl: url, uid: uid);
    } catch (_) {}

    return url;
  }

  // ======= رفع الغلاف =======

  Future<String> uploadCoverXFile(XFile file, {String? caption}) async {
    final bytes = await file.readAsBytes();
    return uploadCoverBytes(bytes, caption: caption);
  }

  Future<String> uploadCoverBytes(Uint8List bytes, {String? caption}) async {
    final uid = await _currentUserId();
    if (uid == null) {
      throw Exception('لا توجد جلسة مستخدم');
    }
    final path = '$uid/${DateTime.now().microsecondsSinceEpoch}.jpg';
    await _sb.storage.from(_coversBucket).uploadBinary(
          path,
          bytes,
          fileOptions:
              const FileOptions(upsert: false, contentType: 'image/jpeg'),
        );
    final url = _bust(_sb.storage.from(_coversBucket).getPublicUrl(path));

    // أضف إلى سجلّ الغلاف
    try {
      await _sb.from('cover_photos').insert({
        'user_id': uid,
        'url': url,
        'caption': caption,
        'created_at': DateTime.now().toUtc().toIso8601String(),
      });
    } catch (_) {}

    // حدّث البروفايل
    try {
      await _sb
          .from('profiles')
          .update({'cover_url': url, 'cover_align_y': 0.0}).eq('id', uid);
    } catch (_) {}

    // منشور تحديث
    try {
      await _createUpdatePost(type: 'cover_update', imgUrl: url, uid: uid);
    } catch (_) {}

    return url;
  }

  // ======= تعيين الحالية/تعديل/حذف =======

  Future<void> setCurrentAvatar(String url, {String? uid}) async {
    uid ??= await _currentUserId();
    if (uid == null) return;
    try {
      await _sb.from('profiles').update({'avatar_url': url}).eq('id', uid);
    } catch (_) {}
  }

  Future<void> setCurrentCover(String url,
      {double alignY = 0.0, String? uid}) async {
    uid ??= await _currentUserId();
    if (uid == null) return;
    try {
      await _sb
          .from('profiles')
          .update({'cover_url': url, 'cover_align_y': alignY}).eq('id', uid);
    } catch (_) {}
  }

  Future<void> updateAvatarCaption(String historyId, String? caption) async {
    try {
      await _sb
          .from('profile_photos')
          .update({'caption': caption}).eq('id', historyId);
    } catch (_) {}
  }

  Future<void> updateCoverCaption(String historyId, String? caption) async {
    try {
      await _sb
          .from('cover_photos')
          .update({'caption': caption}).eq('id', historyId);
    } catch (_) {}
  }

  Future<void> deleteAvatarHistoryItem(String historyId) async {
    try {
      await _sb.from('profile_photos').delete().eq('id', historyId);
    } catch (_) {}
  }

  Future<void> deleteCoverHistoryItem(String historyId) async {
    try {
      await _sb.from('cover_photos').delete().eq('id', historyId);
    } catch (_) {}
  }

  // ======= منشور “تحديث صورة …” =======

  Future<void> _createUpdatePost({
    required String type, // 'avatar_update' | 'cover_update'
    required String imgUrl,
    required String uid,
  }) async {
    try {
      final prof = await _loadProfile(uid);
      final meNameRaw = (prof?['name'] as String?)?.trim();
      final meName = (meNameRaw == null || meNameRaw.isEmpty)
          ? 'المستخدم'
          : meNameRaw;

      final friendsOnly = (prof?['friends_only_profile'] as bool?) ?? false;
      final privacy = friendsOnly ? 'friends' : 'public';

      final text = type == 'avatar_update'
          ? 'قام $meName بتحديث صورة ملفه الشخصي'
          : 'قام $meName بتحديث صورة الغلاف';

      final payload = {
        'author_id': uid,
        'content': text,
        'image_url': imgUrl,
        'media_urls': [imgUrl],
        'privacy': privacy,
        'created_at': DateTime.now().toUtc().toIso8601String(),
      };

      await _sb.from('posts').insert(payload);
    } catch (_) {
      // تجاهل — أعمدة/جداول قد تكون غير موجودة في بعض البيئات
    }
  }

  // ======= فحص حالة القصص (عام/أصدقاء) =======
  /// يعيد:
  ///   hasPublic: وجود قصص privacy=public
  ///   hasFriends: لا يوجد public لكن يوجد friends/friends_only
  Future<(bool hasPublic, bool hasFriends)> checkStoriesState(
      String userId) async {
    try {
      final nowIso = DateTime.now().toUtc().toIso8601String();
      final rows = await _sb
          .from('stories')
          .select('privacy, expires_at')
          .eq('user_id', userId)
          .gt('expires_at', nowIso)
          .order('created_at', ascending: false);

      var hasPub = false;
      var hasFrd = false;
      if (rows is List && rows.isNotEmpty) {
        for (final r in rows) {
          final privacy =
              (r['privacy'] ?? 'public').toString().toLowerCase().trim();
          if (privacy == 'public') {
            hasPub = true;
          } else if (privacy == 'friends' || privacy == 'friends_only') {
            hasFrd = true;
          }
        }
      }
      // لو في عام نُرجّح الحلقة العامة، وإلا لو لم يوجد عام ونوجد أصدقاء نعيد (false, true)
      return (hasPub, !hasPub && hasFrd);
    } catch (_) {
      return (false, false);
    }
  }
}
