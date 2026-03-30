// lib/services/thread_service.dart
import 'package:supabase_flutter/supabase_flutter.dart';
// لو أردت استخدام ثابت الأدمن الموجود لديك:
import '../providers/message_provider.dart' show kAdminId;

class ThreadService {
  final SupabaseClient sb;
  ThreadService(this.sb);

  /// يُنشئ/يعيد خيط DM مع مستخدم آخر (الأدمن افتراضيًا).
  Future<String> ensureUserThread({String? otherUserId}) async {
    final user = sb.auth.currentUser;
    if (user == null) throw StateError('يجب تسجيل الدخول.');

    final other = otherUserId ?? kAdminId; // استخدم ثابت الأدمن لديك
    final res = await sb.rpc('get_or_create_dm', params: {'other': other});

    // الرِّجاع متوقع كـ jsonb: {"id":"<uuid>"}
    final map = Map<String, dynamic>.from(res as Map);
    final id = map['id'] as String?;
    if (id == null || id.isEmpty) {
      throw Exception('get_or_create_dm لم تُرجع id صالحًا');
    }
    return id;
  }

  /// إرسال رسالة نصية داخل خيط محدد.
  Future<void> sendMessage({
    required String threadId,
    required String text,
  }) async {
    final uid = sb.auth.currentUser?.id;
    if (uid == null) throw StateError('يجب تسجيل الدخول.');

    final body = text.trim();
    if (body.isEmpty) return;

    await sb.from('messages').insert({
      'thread_id': threadId,
      'sender_id': uid,
      'body': body, // ✅ تأكد أن عمودك اسمه body (وليس content)
      'sent_at': DateTime.now().toUtc().toIso8601String(),
    });
  }
}
