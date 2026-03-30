// lib/services/push_api.dart
import 'package:supabase_flutter/supabase_flutter.dart';

class PushApi {
  static final _fn = Supabase.instance.client.functions;

  static Future<void> _call(Map<String, dynamic> body) async {
    try {
      await _fn.invoke('push', body: body);
    } catch (_) {/* تجاهل بصمت */}
  }

  // تعليق
  static Future<void> sendComment({
    required String toUserId, // صاحب المنشور
    required String postId,
    required String actorName, // اسم المعلّق
  }) async {
    await _call({
      'type': 'comment',
      'to_user_id': toUserId,
      'post_id': postId,
      'actor_name': actorName,
      // بإمكانك تمرير data إضافية إن حبيت
      'data': {'action': 'comment', 'postId': postId, 'actor_name': actorName},
    });
  }

  // إعجاب
  static Future<void> sendLike({
    required String toUserId,
    required String postId,
    required String actorName,
  }) async {
    await _call({
      'type': 'like',
      'to_user_id': toUserId,
      'post_id': postId,
      'actor_name': actorName,
      'data': {'action': 'like', 'postId': postId, 'actor_name': actorName},
    });
  }

  // مشاركة
  static Future<void> sendShare({
    required String toUserId,
    required String postId,
    required String actorName,
  }) async {
    await _call({
      'type': 'share',
      'to_user_id': toUserId,
      'post_id': postId,
      'actor_name': actorName,
      'data': {'action': 'share', 'postId': postId, 'actor_name': actorName},
    });
  }

  // حفظ
  static Future<void> sendSave({
    required String toUserId,
    required String postId,
    required String actorName,
  }) async {
    await _call({
      'type': 'save',
      'to_user_id': toUserId,
      'post_id': postId,
      'actor_name': actorName,
      'data': {'action': 'save', 'postId': postId, 'actor_name': actorName},
    });
  }

  // مخصّص لو احتجت
  static Future<void> sendCustom({
    required String toUserId,
    required String title,
    required String body,
    Map<String, String>? data,
  }) async {
    await _call({
      'user_id': toUserId,
      'title': title,
      'body': body,
      'data': data ?? const {},
    });
  }
}
