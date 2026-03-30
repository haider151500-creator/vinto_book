// lib/widgets/privacy_guard.dart
//
// PrivacyGuard — طبقة حماية لعرض/إخفاء أجزاء من الواجهة حسب إعدادات الخصوصية
// الخاصة بصاحب الملف الشخصي، مع الأخذ بالحسبان:
//  - قفل الملف الشخصي lock_profile
//  - إظهار الملف للأصدقاء فقط friends_only_profile
//  - الحظر blocks (بالإتجاهين)
//  - التحديث الفوري عبر Realtime عند تغيّر أي حالة
//
// الاستخدام المختصر:
//
// PrivacyGuard(
//   ownerId: profileUserId,
//   allowedBuilder: (ctx) => YourVisibleContent(),
//   // اختياري: واجهة مخصّصة عند المنع
//   lockedBuilder: (ctx, reason) => Center(child: Text(reason)),
// )
//
// المزايا:
//  - يمرّ دائماً إن كان العارض هو مالك الحساب.
//  - إن كان friends_only_profile=true يتأكد من وجود صداقة عبر جدول friends
//    أو كـ Fallback عبر friend_requests بحالة accepted.
//  - يتحقق من وجود حظر blocks بالاتجاهين.
//  - يشترك Realtime لتحديث الحالة فوراً عند تغيّر profiles / friends / friend_requests / blocks.
//
// ملاحظات:
//  - لا يفترض وجود بنية واحدة للصداقة؛ يحاول أولاً جدول friends ثم يسقط إلى friend_requests(status=accepted).

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

typedef PrivacyAllowedBuilder = Widget Function(BuildContext context);
typedef PrivacyLockedBuilder = Widget Function(BuildContext context, String reason);

class PrivacyGuard extends StatefulWidget {
  /// معرّف صاحب المحتوى/الملف الشخصي
  final String ownerId;

  /// معرّف العارض (اختياري). إن لم يُمرّر يُستخدم المستخدم الحالي من Supabase.
  final String? viewerId;

  /// يبنى المحتوى عند السماح بالعرض
  final PrivacyAllowedBuilder allowedBuilder;

  /// يبنى عندما يتم الحجب. يُمرَّر سبب نصي موجز.
  final PrivacyLockedBuilder? lockedBuilder;

  /// واجهة تحميل (اختياري)
  final WidgetBuilder? loadingBuilder;

  /// الاشتراك في Realtime لتحديث الحالة مباشرة
  final bool watchRealtime;

  /// التحقق من الحظر
  final bool checkBlocks;

  const PrivacyGuard({
    super.key,
    required this.ownerId,
    this.viewerId,
    required this.allowedBuilder,
    this.lockedBuilder,
    this.loadingBuilder,
    this.watchRealtime = true,
    this.checkBlocks = true,
  });

  @override
  State<PrivacyGuard> createState() => _PrivacyGuardState();

  /// أداة ثابتة سريعة: هل يمكن للعارض رؤية ملف المالك؟
  /// (منطق مطابق لما في الودجت لكن بدون UI)
  static Future<bool> canView({
    required String ownerId,
    String? viewerId,
    bool checkBlocks = true,
  }) async {
    final sb = Supabase.instance.client;
    final me = viewerId ?? sb.auth.currentUser?.id;

    // مالك المحتوى يرى دائماً
    if (me != null && me == ownerId) return true;

    // حمّل إعدادات المالك
    final prof = await sb
        .from('profiles')
        .select('lock_profile, friends_only_profile')
        .eq('id', ownerId)
        .maybeSingle();

    final lockProfile = (prof?['lock_profile'] as bool?) ?? false;
    final friendsOnly = (prof?['friends_only_profile'] as bool?) ?? false;

    if (lockProfile) return false;

    if (checkBlocks && me != null) {
      final blk = await sb
          .from('blocks')
          .select('blocker_id,blocked_id')
          .or('and(blocker_id.eq.$me,blocked_id.eq.$ownerId),and(blocker_id.eq.$ownerId,blocked_id.eq.$me)');
      if (blk is List && blk.isNotEmpty) return false;
    }

    if (!friendsOnly) return true;
    if (me == null) return false;

    // أصدقاء؟
    final areFr = await _areFriends(sb, me, ownerId);
    return areFr;
  }

  /// فحص صداقة (يجرب friends ثم يسقط إلى friend_requests accepted)
  static Future<bool> _areFriends(SupabaseClient sb, String a, String b) async {
    try {
      final f = await sb
          .from('friends')
          .select('user_a,user_b')
          .or('and(user_a.eq.$a,user_b.eq.$b),and(user_a.eq.$b,user_b.eq.$a)')
          .limit(1);
      if (f is List && f.isNotEmpty) return true;
    } catch (_) {
      // تجاهل، جرّب friend_requests
    }
    try {
      final fr = await sb
          .from('friend_requests')
          .select('id')
          .or('and(sender_id.eq.$a,receiver_id.eq.$b,status.eq.accepted),and(sender_id.eq.$b,receiver_id.eq.$a,status.eq.accepted)')
          .limit(1);
      if (fr is List && fr.isNotEmpty) return true;
    } catch (_) {}
    return false;
  }
}

class _PrivacyGuardState extends State<PrivacyGuard> {
  final _sb = Supabase.instance.client;

  bool _loading = true;
  bool _allowed = false;
  String _reason = 'الملف الشخصي غير متاح';

  RealtimeChannel? _ch;

  @override
  void initState() {
    super.initState();
    _evaluate();
    if (widget.watchRealtime) _subscribeRealtime();
  }

  @override
  void didUpdateWidget(covariant PrivacyGuard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.ownerId != widget.ownerId || oldWidget.viewerId != widget.viewerId) {
      _unsubscribe();
      _evaluate();
      if (widget.watchRealtime) _subscribeRealtime();
    }
  }

  @override
  void dispose() {
    _unsubscribe();
    super.dispose();
  }

  void _unsubscribe() {
    if (_ch != null) {
      _sb.removeChannel(_ch!);
      _ch = null;
    }
  }

  void _subscribeRealtime() {
    _unsubscribe();
    final me = widget.viewerId ?? _sb.auth.currentUser?.id;
    final other = widget.ownerId;

    _ch = _sb.channel('privacy_guard_${other}_${me ?? "anon"}');

    // تغيّر إعدادات بروفايل المالك
    _ch!
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'profiles',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'id',
            value: other,
          ),
          callback: (_) => _evaluate(),
        )
        // تغيّر الحظر
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'blocks',
          callback: (_) => _evaluate(),
        )
        // تغيّر الصداقة (جدول friends)
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'friends',
          callback: (_) => _evaluate(),
        )
        // تغيّر دعوات الصداقة المقبولة (fallback)
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'friend_requests',
          callback: (_) => _evaluate(),
        )
        .subscribe();
  }

  Future<void> _evaluate() async {
    setState(() {
      _loading = true;
    });

    final me = widget.viewerId ?? _sb.auth.currentUser?.id;
    final owner = widget.ownerId;

    // مالك المحتوى يرى دائماً
    if (me != null && me == owner) {
      setState(() {
        _allowed = true;
        _reason = '';
        _loading = false;
      });
      return;
    }

    try {
      // 1) إعدادات المالك
      final prof = await _sb
          .from('profiles')
          .select('lock_profile, friends_only_profile')
          .eq('id', owner)
          .maybeSingle();

      final lockProfile = (prof?['lock_profile'] as bool?) ?? false;
      final friendsOnly = (prof?['friends_only_profile'] as bool?) ?? false;

      if (lockProfile) {
        setState(() {
          _allowed = false;
          _reason = 'الملف الشخصي مقفل من قبل مالك الحساب';
          _loading = false;
        });
        return;
      }

      // 2) الحظر
      if (widget.checkBlocks && me != null) {
        final blk = await _sb
            .from('blocks')
            .select('blocker_id,blocked_id')
            .or('and(blocker_id.eq.$me,blocked_id.eq.$owner),and(blocker_id.eq.$owner,blocked_id.eq.$me)')
            .limit(1);
        if (blk is List && blk.isNotEmpty) {
          setState(() {
            _allowed = false;
            _reason = 'لا يمكنك العرض بسبب الحظر بين الحسابين';
            _loading = false;
          });
          return;
        }
      }

      // 3) الأصدقاء فقط
      if (friendsOnly) {
        if (me == null) {
          setState(() {
            _allowed = false;
            _reason = 'هذا المحتوى مرئي للأصدقاء فقط';
            _loading = false;
          });
          return;
        }
        final areFr = await PrivacyGuard._areFriends(_sb, me, owner);
        if (!areFr) {
          setState(() {
            _allowed = false;
            _reason = 'هذا المحتوى مرئي للأصدقاء فقط';
            _loading = false;
          });
          return;
        }
      }

      // مسموح
      setState(() {
        _allowed = true;
        _reason = '';
        _loading = false;
      });
    } catch (e) {
      setState(() {
        _allowed = false;
        _reason = 'تعذّر تحديد صلاحية العرض: $e';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      if (widget.loadingBuilder != null) return widget.loadingBuilder!(context);
      return const Center(child: Padding(
        padding: EdgeInsets.all(16.0),
        child: CircularProgressIndicator(),
      ));
    }

    if (_allowed) return widget.allowedBuilder(context);

    // Locked UI
    if (widget.lockedBuilder != null) {
      return widget.lockedBuilder!(context, _reason);
    }

    // واجهة افتراضية بسيطة
    return Container(
      margin: const EdgeInsets.all(12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceVariant,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          const Icon(Icons.lock_outline),
          const SizedBox(width: 8),
          Expanded(child: Text(_reason)),
        ],
      ),
    );
  }
}
