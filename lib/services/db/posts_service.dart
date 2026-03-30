// lib/services/posts_service.dart
import 'dart:typed_data';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../../services/utils/image_utils.dart'; // دالة القص/التصغير إلى 640×640 – جودة 80
import '../shared/post_bridge.dart'; // ← للتطبيع + دعم الريلز

class PostsService {
  final SupabaseClient sb;
  PostsService(this.sb);

  // نعيد استخدام باكِت avatars لتفادي إنشاء باكِت جديد. غيّرها إلى "media" إن أنشأت واحداً.
  static const String _bucket = 'avatars';

  Future<String> _uploadJpegBytes({
    required String path,
    required Uint8List bytes,
  }) async {
    await sb.storage.from(_bucket).uploadBinary(
      path,
      bytes,
      fileOptions: FileOptions(upsert: true, contentType: 'image/jpeg'),
    );
    return sb.storage.from(_bucket).getPublicUrl(path);
  }

  Future<String> _uploadPostImage(String uid, Uint8List bytes) async {
    final id = const Uuid().v4();
    return _uploadJpegBytes(path: 'posts/$uid/$id.jpg', bytes: bytes);
  }

  Future<String> _uploadStoryImage(String uid, Uint8List bytes) async {
    final id = const Uuid().v4();
    return _uploadJpegBytes(path: 'stories/$uid/$id.jpg', bytes: bytes);
  }

  /// إنشاء منشور:
  /// - نص اختياري
  /// - صورة اختيارية (XFile image)
  /// - فيديو اختياري (videoUrl) → يضبط type='reel' ويُعرض كبطاقة ReelCard في صفحة المنشورات
  /// privacy: 'public' | 'friends' | 'private'
  Future<Map<String, dynamic>> createPost({
    String? text,
    XFile? image,
    String? videoUrl,         // ✅ جديد: لو مرّ، يصبح المنشور ريـلز
    String privacy = 'public',
    String? musicUrl,
  }) async {
    final _cur = sb.auth.currentUser;
    assert(_cur != null, 'يجب أن يكون المستخدم مسجّل دخول قبل إنشاء منشور/قصة');
    final uid = _cur!.id;

    String? imageUrl;
    if (image != null) {
      final raw = await image.readAsBytes();
      // قص/مربّع ثم تصغير 640×640 وجودة 80
      final jpeg = await ImageUtils.resizeAndCompressJpeg(
        raw,
        width: 640,
        height: 640,
        quality: 80,
      );
      imageUrl = await _uploadPostImage(uid, jpeg);
    }

    // نحضّر الحمولة — نحافظ على user_id لتوافق المشاريع القديمة.
    final payload = <String, dynamic>{
      'user_id': uid,
      'body': (text ?? '').trim().isEmpty ? null : text!.trim(),
      'image_url': imageUrl,
      'privacy': privacy,
      'music_url': (musicUrl ?? '').trim().isEmpty ? null : musicUrl!.trim(),
      // created_at من قاعدة البيانات (تلقائياً)
    };

    // ✅ دعم الريلز: لو videoUrl موجود → خزّنه + عيّن النوع
    final String? vurl = (videoUrl ?? '').trim().isEmpty ? null : videoUrl!.trim();
    if (vurl != null) {
      payload['video_url'] = vurl;
      payload['type'] = 'reel';
    }

    // الإدراج ثم جلب الصفّ من الـ view لضمان رجوع الحقول الموحَّدة/المجمّعة
    final inserted = await sb.from('posts').insert(payload).select('id').single();
    final String postId = (inserted['id'] ?? '').toString();

    // نقرأ من العرض الموحد (يجب أن يُرجع video_url)
    final row = await sb
        .from('posts_with_counts_view')
        .select(r'''
          id, author_id, author_name, author_avatar_url,
          content, media_url, media_urls, image_url, video_url, created_at,
          v_likes_count, v_comments_count, v_saves_count, v_views_count, v_shares_count,
          likes_count, comments_count, saves_count, views_count, shares_count,
          is_liked, is_saved
        ''')
        .eq('id', postId)
        .maybeSingle();

    // نُطبّع دائمًا قبل الإرجاع — ليتوافق فوراً مع PostCard
    if (row != null) {
      return PostBridge.canonicalizeRead(row);
    }

    // احتياطي: لو ما رجع الصف من الـ view (نادرًا)، طبّع الصف المبسط محليًا
    return PostBridge.canonicalizeRead({
      'id': postId,
      'author_id': uid,
      'content': text,
      'image_url': imageUrl,
      'video_url': vurl,
      'created_at': DateTime.now().toIso8601String(),
    });
  }

  /// إنشاء قصة (تنتهي صلاحيتها تلقائياً عبر RLS/حقل expires_at بعد 24 ساعة)
  Future<Map<String, dynamic>> createStory({
    required XFile image,
    String? musicUrl,
  }) async {
    final _cur = sb.auth.currentUser;
    assert(_cur != null, 'يجب أن يكون المستخدم مسجّل دخول قبل إنشاء منشور/قصة');
    final uid = _cur!.id;

    final raw = await image.readAsBytes();
    final jpeg = await ImageUtils.resizeAndCompressJpeg(
      raw,
      width: 640,
      height: 640,
      quality: 80,
    );
    final imageUrl = await _uploadStoryImage(uid, jpeg);

    final row = await sb.from('stories').insert({
      'user_id': uid,
      'image_url': imageUrl,
      'music_url': (musicUrl ?? '').trim().isEmpty ? null : musicUrl!.trim(),
      // created_at / expires_at من قاعدة البيانات (تلقائياً)
    }).select().single();

    return (row as Map<String, dynamic>);
  }

  /// جلب آخر المنشورات (مطبّعة وجاهزة لـ PostCard)
  /// ✅ القراءة من الـ view + التطبيع عبر PostBridge.canonicalizeRead
  Future<List<Map<String, dynamic>>> fetchFeed({int limit = 20}) async {
    final data = await sb
        .from('posts_with_counts_view')
        .select(r'''
          id, author_id, author_name, author_avatar_url,
          content, media_url, media_urls, image_url, video_url, created_at,
          v_likes_count, v_comments_count, v_saves_count, v_views_count, v_shares_count,
          likes_count, comments_count, saves_count, views_count, shares_count,
          is_liked, is_saved
        ''')
        .order('created_at', ascending: false)
        .limit(limit);

    final list = (data as List).cast<Map>().map((row) {
      return PostBridge.canonicalizeRead(row);
    }).toList();

    return list;
  }
}
