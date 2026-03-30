// lib/services/push_service.dart
//
// غلاف بسيط لاستدعاء Edge Function "push" من داخل التطبيق.
// يرسل إشعار FCM لمستخدم محدد (user_id) استنادًا إلى جدول device_tokens.
//
// الاستخدام السريع:
// await PushService.sendToCurrentUser(title: 'تجربة', body: 'أهلًا 👋');
// أو:
// await PushService.sendToUser(userId: 'xxxxx', title: '...', body: '...', data: {'post_id': '123'});

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class PushService {
  PushService._();
  static final _sb = Supabase.instance.client;

  /// إرسال إشعار للمستخدم الحالي (المسجّل دخول)
  static Future<bool> sendToCurrentUser({
    required String title,
    required String body,
    Map<String, Object?> data = const {},
  }) async {
    final uid = _sb.auth.currentUser?.id;
    if (uid == null) {
      throw Exception('لا يوجد مستخدم مسجّل دخول.');
    }
    return sendToUser(userId: uid, title: title, body: body, data: data);
  }

  /// إرسال إشعار لمستخدم معيّن عبر user_id
  static Future<bool> sendToUser({
    required String userId,
    required String title,
    required String body,
    Map<String, Object?> data = const {},
  }) async {
    try {
      final payload = <String, dynamic>{
        'user_id': userId,
        'title': title,
        'body': body,
        if (data.isNotEmpty) 'data': data,
      };

      // تستدعي الوظيفة edge: push (deno) التي أنشأناها
      final resp = await _sb.functions.invoke('push', body: payload);

      // نحاول قراءة { ok: true, sent: n, ... } من الاستجابة
      final dyn = resp.data;
      if (dyn is Map) {
        final ok = dyn['ok'] == true;
        if (!ok && kDebugMode) {
          debugPrint('PushService response: $dyn');
        }
        return ok;
      }
      return false;
    } catch (e) {
      if (kDebugMode) {
        debugPrint('PushService.send error: $e');
      }
      return false;
    }
  }
}
