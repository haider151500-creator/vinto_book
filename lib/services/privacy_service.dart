// lib/services/privacy_service.dart
//
// خدمة موحّدة لإدارة وقراءة خصوصية الملف الشخصي والرسائل.
// تدعم حقول:
//   - lock_messages
//   - hide_message_button
//   - lock_profile
//   - friends_only_profile
//
// كما تتحقق من الصداقة (friend_requests: accepted أو جدول friends)
// ومن الحظر المتبادل (blocks).
//
// توفر دوال تقريرية:
//   - getFlags / updatePrivacyFlags
//   - areFriends
//   - isBlockedEitherWay
//   - canViewProfile / canViewPosts / canMessageUser
//   - watchFlags (Realtime)
//   - ensureMyProfileRow
//
// ملاحظة: الخدمة لا تغيّر RLS، بل تساعد الواجهة على اتخاذ قرار العرض.

import 'package:supabase_flutter/supabase_flutter.dart';

class PrivacyFlags {
  final bool lockMessages;
  final bool hideMessageButton;
  final bool lockProfile;
  final bool friendsOnlyProfile;

  const PrivacyFlags({
    required this.lockMessages,
    required this.hideMessageButton,
    required this.lockProfile,
    required this.friendsOnlyProfile,
  });

  factory PrivacyFlags.fromMap(Map<String, dynamic>? m) {
    final map = m ?? const {};
    return PrivacyFlags(
      lockMessages: (map['lock_messages'] as bool?) ?? false,
      hideMessageButton: (map['hide_message_button'] as bool?) ?? false,
      lockProfile: (map['lock_profile'] as bool?) ?? false,
      friendsOnlyProfile: (map['friends_only_profile'] as bool?) ?? false,
    );
  }

  Map<String, dynamic> toMap() => {
        'lock_messages': lockMessages,
        'hide_message_button': hideMessageButton,
        'lock_profile': lockProfile,
        'friends_only_profile': friendsOnlyProfile,
      };
}

class PrivacyService {
  final SupabaseClient _sb;

  PrivacyService([SupabaseClient? client])
      : _sb = client ?? Supabase.instance.client;

  /// يضمن وجود صف للمالك مع قيم افتراضية.
  Future<void> ensureMyProfileRow() async {
    final uid = _sb.auth.currentUser?.id;
    if (uid == null) return;
    await _sb.from('profiles').upsert({
      'id': uid,
      'lock_messages': false,
      'hide_message_button': false,
      'lock_profile': false,
      'friends_only_profile': false,
    });
  }

  /// قراءة مفاتيح الخصوصية لمالك الملف الشخصي.
  Future<PrivacyFlags> getFlags(String ownerUserId) async {
    final row = await _sb
        .from('profiles')
        .select(
            'lock_messages, hide_message_button, lock_profile, friends_only_profile')
        .eq('id', ownerUserId)
        .maybeSingle();

    return PrivacyFlags.fromMap(row as Map<String, dynamic>?);
  }

  /// تحديث مفاتيح الخصوصية لمالك الحساب الحالي.
  Future<void> updatePrivacyFlags({
    bool? lockMessages,
    bool? hideMessageButton,
    bool? lockProfile,
    bool? friendsOnlyProfile,
  }) async {
    final uid = _sb.auth.currentUser?.id;
    if (uid == null) {
      throw Exception('لا توجد جلسة مستخدم');
    }
    final payload = <String, dynamic>{};
    if (lockMessages != null) payload['lock_messages'] = lockMessages;
    if (hideMessageButton != null) {
      payload['hide_message_button'] = hideMessageButton;
    }
    if (lockProfile != null) payload['lock_profile'] = lockProfile;
    if (friendsOnlyProfile != null) {
      payload['friends_only_profile'] = friendsOnlyProfile;
    }
    if (payload.isEmpty) return;

    await _sb.from('profiles').update(payload).eq('id', uid);
  }

  /// هل هناك حظر متبادل بين [viewerId] و [ownerId]؟
  Future<bool> isBlockedEitherWay(String ownerId, String viewerId) async {
    final rows = await _sb
        .from('blocks')
        .select('blocker_id, blocked_id')
        .or('and(blocker_id.eq.$ownerId,blocked_id.eq.$viewerId),and(blocker_id.eq.$viewerId,blocked_id.eq.$ownerId)');
    return (rows as List).isNotEmpty;
  }

  /// فحص الصداقة: إمّا من جدول friend_requests بحالة accepted لأي اتجاه،
  /// أو (إن كان لديك) جدول friends الذي يحوي صفّين أو صفًا واحدًا.
  Future<bool> areFriends(String a, String b) async {
    if (a == b) return true; // نفس الشخص

    try {
      // 1) friend_requests accepted (اتجاهين)
      final reqs = await _sb
          .from('friend_requests')
          .select('id')
          .or('(sender_id.eq.$a.and(receiver_id.eq.$b).and(status.eq.accepted)),'
              '(sender_id.eq.$b.and(receiver_id.eq.$a).and(status.eq.accepted))')
          .limit(1);
      if ((reqs as List).isNotEmpty) return true;
    } catch (_) {
      // تجاهل إن لم يوجد الجدول/الأعمدة
    }

    try {
      // 2) جدول friends (إن كان موجودًا)
      final fr = await _sb
          .from('friends')
          .select('user_a,user_b')
          .or('(user_a.eq.$a.and(user_b.eq.$b)),(user_a.eq.$b.and(user_b.eq.$a))')
          .limit(1);
      if ((fr as List).isNotEmpty) return true;
    } catch (_) {
      // تجاهل إن لم يوجد الجدول
    }

    return false;
  }

  /// حكم عرض صفحة الملف الشخصي.
  Future<bool> canViewProfile({
    required String ownerId,
    String? viewerId,
  }) async {
    if (viewerId != null && viewerId == ownerId) return true;

    final flags = await getFlags(ownerId);

    // الحظر؟
    if (viewerId != null) {
      final blocked = await isBlockedEitherWay(ownerId, viewerId);
      if (blocked) return false;
    }

    // قفل الملف كليًا
    if (flags.lockProfile) {
      // لا أحد يرى سوى المالك
      return viewerId == ownerId;
    }

    // للأصدقاء فقط؟
    if (flags.friendsOnlyProfile) {
      if (viewerId == null) return false;
      return await areFriends(ownerId, viewerId);
    }

    return true; // عام
  }

  /// نفس منطق الملف الشخصي عادةً.
  Future<bool> canViewPosts({
    required String ownerId,
    String? viewerId,
  }) async {
    return canViewProfile(ownerId: ownerId, viewerId: viewerId);
  }

  /// حكم إظهار/سماح زر الرسائل والمرسلة.
  Future<bool> canMessageUser({
    required String ownerId,
    String? viewerId,
  }) async {
    // المالك نفسه: لا نعرض زر الرسائل لذاته
    if (viewerId != null && viewerId == ownerId) return false;

    final flags = await getFlags(ownerId);

    // إخفاء زر الرسائل؟
    if (flags.hideMessageButton) return false;

    // الحظر؟
    if (viewerId != null) {
      final blocked = await isBlockedEitherWay(ownerId, viewerId);
      if (blocked) return false;
    }

    // قفل الرسائل؟
    if (flags.lockMessages) return false;

    return true;
  }

  /// الاشتراك في تغيّر مفاتيح الخصوصية لمالك معيّن.
  /// يعيد RealtimeChannel لتستطيع إلغاء الاشتراك لاحقًا.
  RealtimeChannel watchFlags(
    String ownerUserId, {
    required void Function(PrivacyFlags flags) onData,
  }) {
    final ch = _sb.channel('privacy_flags_$ownerUserId');

    ch
        .onPostgresChanges(
          event: PostgresChangeEvent.update,
          schema: 'public',
          table: 'profiles',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'id',
            value: ownerUserId,
          ),
          callback: (payload) {
            final newRow = payload.newRecord;
            if (newRow is Map<String, dynamic>) {
              onData(PrivacyFlags.fromMap(newRow));
            }
          },
        )
        .subscribe();

    return ch;
  }
}
