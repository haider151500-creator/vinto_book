// AddFriendButton — إدارة الصداقة + الحظر + الإبلاغ + تكامل جدول friends + حماية من النقرات المتكررة
// يعتمد على جدول friend_requests (sender_id, receiver_id, status) + جدول blocks (blocker_id, blocked_id)
// كما يتكامل مع جدول friends (user_a, user_b) عند القبول/فكّ الصداقة.
// الإبلاغ يُسجّل في جدول public.reports (reporter_id, reported_id, reason, details)
// إشعار اختياري في جدول notifications (to_id, from_id, type, data, read_at, created_at).
// جديد: onAction (نداء فوري للشاشة الأم) + Broadcast Realtime (قناة ui_events) لتحديث العدّادات لحظيًا.

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../providers/friends_provider.dart'; // ← لتحديث الكاش محليًا بعد الإجراءات

enum _RelState {
  loading,
  none,          // لا توجد علاقة
  outgoing,      // أنا مرسل الطلب
  incoming,      // وصلتني دعوة
  friends,       // تم القبول
  blockedMe,     // الآخر قام بحظري
  iBlockedOther, // أنا حظرت الآخر
}

class AddFriendButton extends StatefulWidget {
  final String currentUserId;
  final String profileUserId;
  final bool dense;

  /// نداء اختياري يُستدعى بعد *أي* إجراء يغيّر العلاقة
  /// مثال: في PostsScreen مرّرها لاستدعاء _loadIncomingCount() فورًا.
  final void Function(String action, String currentUserId, String profileUserId)? onAction;

  // ✅ Factory تقبل أسماء باراميترات متعددة للتوافق مع نداءات سابقة:
  //   profileUserId / userId / otherUserId / targetUserId
  factory AddFriendButton({
    Key? key,
    required String currentUserId,
    String? profileUserId,
    String? userId,
    String? otherUserId,
    String? targetUserId,
    bool dense = false,
    void Function(String action, String currentUserId, String profileUserId)? onAction,
  }) {
    final resolved = profileUserId ?? userId ?? otherUserId ?? targetUserId;
    assert(
      resolved != null && resolved.isNotEmpty,
      'Provide profileUserId (or alias: userId / otherUserId / targetUserId).',
    );
    return AddFriendButton._internal(
      key: key,
      currentUserId: currentUserId,
      profileUserId: resolved!,
      dense: dense,
      onAction: onAction,
    );
  }

  const AddFriendButton._internal({
    super.key,
    required this.currentUserId,
    required this.profileUserId,
    this.dense = false,
    this.onAction,
  });

  @override
  State<AddFriendButton> createState() => _AddFriendButtonState();
}

class _AddFriendButtonState extends State<AddFriendButton> {
  final _sb = Supabase.instance.client;

  _RelState _state = _RelState.loading;
  Map<String, dynamic>? _lastReq; // آخر سجل علاقة (إن وجد)
  RealtimeChannel? _ch;           // اشتراك خاص بهذه الثنائية
  static RealtimeChannel? _uiEventsCh; // قناة عامة لبث إشعارات واجهة

  bool _busy = false; // لمنع النقرات المتكررة/الطلبات المتداخلة

  String get me => widget.currentUserId;
  String get other => widget.profileUserId;

  // ---------- Style helpers (موحّدة) ----------
  ButtonStyle _btnStyle({bool outlined = false}) {
    final pad = widget.dense
        ? const EdgeInsets.symmetric(horizontal: 12, vertical: 6)
        : const EdgeInsets.symmetric(horizontal: 16, vertical: 10);
    return ButtonStyle(
      padding: MaterialStatePropertyAll(pad),
      visualDensity: widget.dense ? VisualDensity.compact : null,
      shape: MaterialStatePropertyAll(
        RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      side: outlined
          ? const MaterialStatePropertyAll(
              BorderSide(color: Colors.black, width: 1.2),
            )
          : null,
    );
  }

  @override
  void initState() {
    super.initState();
    _ensureUiEventsChannel(); // قناة بث عامة
    _load();
    _subscribeRealtime();
  }

  @override
  void didUpdateWidget(covariant AddFriendButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.currentUserId != widget.currentUserId ||
        oldWidget.profileUserId != widget.profileUserId) {
      _unsubscribe();
      _load();
      _subscribeRealtime();
    }
  }

  @override
  void dispose() {
    _unsubscribe();
    super.dispose();
  }

  // --------------------------------- Realtime (UI Events) ---------------------------------

  void _ensureUiEventsChannel() {
    if (_uiEventsCh != null) return;
    _uiEventsCh = _sb.channel('ui_events');
    _uiEventsCh!.subscribe();
  }

  Future<void> _broadcastUi(String action) async {
    // ✅ بث اختياري — بلا اعتماد على RealtimeListenTypes
    try {
      final ch = _uiEventsCh;
      if (ch != null) {
        try {
          await (ch as dynamic).sendBroadcast(
            event: 'friendship_changed',
            payload: {
              'action': action,
              'by': me,
              'other': other,
              'ts': DateTime.now().toIso8601String(),
            },
          );
        } catch (_) {
          try {
            await (ch as dynamic).send(
              type: 'broadcast',
              event: 'friendship_changed',
              payload: {
                'action': action,
                'by': me,
                'other': other,
                'ts': DateTime.now().toIso8601String(),
              },
            );
          } catch (_) {}
        }
      }
    } catch (_) {}

    // Callback للشاشة الأم
    try {
      widget.onAction?.call(action, me, other);
    } catch (_) {}
  }

  // --------------------------------- Realtime (pair) ---------------------------------

  void _unsubscribe() {
    if (_ch != null) {
      _sb.removeChannel(_ch!);
      _ch = null;
    }
  }

  void _subscribeRealtime() {
    _unsubscribe();
    _ch = _sb.channel('friend_btn_${me}_$other');
    _ch!
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'friend_requests',
          callback: (evt) {
            final nr = evt.newRecord;
            final or = evt.oldRecord;
            bool touchesPair(Map<String, dynamic>? row) {
              if (row == null) return false;
              final f = (row['sender_id'] ?? '').toString();
              final t = (row['receiver_id'] ?? '').toString();
              return (f == me && t == other) || (f == other && t == me);
            }

            if (touchesPair(nr) || touchesPair(or)) {
              _load(); // أعد حساب الحالة
            }
          },
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'blocks',
          callback: (_) => _load(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'friends',
          callback: (evt) {
            final nr = evt.newRecord;
            final or = evt.oldRecord;
            bool touches(Map<String, dynamic>? r) {
              if (r == null) return false;
              final a = (r['user_a'] ?? '').toString();
              final b = (r['user_b'] ?? '').toString();
              return (a == me && b == other) || (a == other && b == me);
            }
            if (touches(nr) || touches(or)) _load();
          },
        )
        .subscribe();
  }

  // --------------------------------- Load relationship ---------------------------------

  Future<void> _load() async {
    if (!mounted) return;
    setState(() => _state = _RelState.loading);
    try {
      // (0) لا تُظهر الزر لنفسك
      if (me.isEmpty || other.isEmpty || me == other) {
        setState(() => _state = _RelState.none);
        return;
      }

      // 1) فحص الحظر
      final blk = await _sb
          .from('blocks')
          .select('blocker_id,blocked_id')
          .or('and(blocker_id.eq.$me,blocked_id.eq.$other),and(blocker_id.eq.$other,blocked_id.eq.$me)');
      for (final r in (blk as List)) {
        if (r['blocker_id'] == me && r['blocked_id'] == other) {
          setState(() => _state = _RelState.iBlockedOther);
          return;
        }
        if (r['blocker_id'] == other && r['blocked_id'] == me) {
          setState(() => _state = _RelState.blockedMe);
          return;
        }
      }

      // 2) هل نحن أصدقاء بالفعل؟ (جدول friends اختياري)
      final fr = await _sb
          .from('friends')
          .select('user_a,user_b')
          .or('and(user_a.eq.$me,user_b.eq.$other),and(user_a.eq.$other,user_b.eq.$me)')
          .limit(1);
      if ((fr as List).isNotEmpty) {
        setState(() {
          _lastReq = null;
          _state = _RelState.friends;
        });
        return;
      }

      // 3) آخر سجل علاقة بيننا (اتجاهين)
      final reqs = await _sb
          .from('friend_requests')
          .select('id,sender_id,receiver_id,status,created_at')
          .or('and(sender_id.eq.$me,receiver_id.eq.$other),and(sender_id.eq.$other,receiver_id.eq.$me)')
          .order('created_at', ascending: false)
          .limit(1);

      if ((reqs as List).isEmpty) {
        setState(() {
          _lastReq = null;
          _state = _RelState.none;
        });
        return;
      }

      final row = Map<String, dynamic>.from(reqs.first as Map);
      _lastReq = row;
      final status = (row['status'] ?? '').toString();
      final from = (row['sender_id'] ?? '').toString();

      if (status == 'pending') {
        _state = (from == me) ? _RelState.outgoing : _RelState.incoming;
      } else if (status == 'accepted') {
        _state = _RelState.friends;
      } else {
        _state = _RelState.none;
      }
      if (mounted) setState(() {});
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذّر تحميل حالة الصداقة: $e')),
        );
      }
      setState(() => _state = _RelState.none);
    }
  }

  // --------------------------------- Helpers (providers/tables) ---------------------------------

  FriendsProvider? get _friendsProviderOrNull {
    try {
      return context.read<FriendsProvider>();
    } catch (_) {
      return null;
    }
  }

  Future<void> _refreshProviderCache() async {
    final fp = _friendsProviderOrNull;
    if (fp != null) {
      await fp.refreshStatus(other);
    }
  }

  Future<void> _ensureFriendsRow() async {
    try {
      // ✅ ترتيب ثابت + upsert آمن مع onConflict
      final u1 = (me.compareTo(other) <= 0) ? me : other;
      final u2 = (me.compareTo(other) <= 0) ? other : me;
      await _sb
          .from('friends')
          .upsert(
            {
              'user_a': u1,
              'user_b': u2,
              'created_at': DateTime.now().toUtc().toIso8601String(),
            },
            onConflict: 'user_a,user_b',
            ignoreDuplicates: true,
          )
          .select('user_a'); // لإجبار الانتظار
    } catch (_) {
      // تجاهل — قد لا يكون جدول friends موجودًا (أو triggers تتكفل)
    }
  }

  Future<void> _cleanupPendingBetween(String a, String b) async {
    try {
      await _sb
          .from('friend_requests')
          .delete()
          .or(
            'and(sender_id.eq.$a,receiver_id.eq.$b,status.eq.pending),'
            'and(sender_id.eq.$b,receiver_id.eq.$a,status.eq.pending)',
          );
    } catch (_) {}
  }

  Future<void> _removeFriendsRow() async {
    try {
      await _sb
          .from('friends')
          .delete()
          .or('and(user_a.eq.$me,user_b.eq.$other),and(user_a.eq.$other,user_b.eq.$me)');
    } catch (_) {
      // تجاهل
    }
  }

  Future<void> _notify(String type, String toUserId, Map<String, dynamic> data) async {
    try {
      await _sb.from('notifications').insert({
        'type': type,
        'to_id': toUserId,          // ✅ توحيد الحقول
        'from_id': me,              // ✅
        'data': data,               // ✅
        'created_at': DateTime.now().toUtc().toIso8601String(),
      });
    } catch (_) {
      // جدول notifications اختياري — تجاهل
    }
  }

  // --------------------------------- Actions ---------------------------------

  Future<void> _sendRequest() async {
    if (_busy || _state == _RelState.incoming || _state == _RelState.blockedMe || _state == _RelState.iBlockedOther) return;
    setState(() => _busy = true);
    try {
      // لا ترسل طلبًا إن كان هناك Pending بأي اتجاه
      final exists = await _sb
          .from('friend_requests')
          .select('id')
          .or(
            'and(sender_id.eq.$me,receiver_id.eq.$other,status.eq.pending),'
            'and(sender_id.eq.$other,receiver_id.eq.$me,status.eq.pending)',
          )
          .limit(1);

      if (exists is List && exists.isNotEmpty) {
        // موجود مسبقًا — نكتفي بتحديث الواجهة
      } else {
        try {
          await _sb.from('friend_requests').insert({
            'sender_id': me,
            'receiver_id': other,
            'status': 'pending',
            'created_at': DateTime.now().toUtc().toIso8601String(),
          });
        } catch (_) {
          // تضارب فريد… نتجاهل
        }
        await _notify('friend_request', other, {'from': me});
      }

      await _refreshProviderCache();
      await _load();

      await _broadcastUi('send'); // << إشعار واجهة
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('تم إرسال طلب الصداقة')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذّر إرسال الطلب: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _cancelOutgoing() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      // توحيد السلوك: لا نحذف السجل، نغيّر الحالة إلى "canceled"
      await _sb
          .from('friend_requests')
          .update({'status': 'canceled'})
          .match({'sender_id': me, 'receiver_id': other, 'status': 'pending'});

      await _refreshProviderCache();
      await _load();

      await _broadcastUi('cancel'); // << إشعار واجهة
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('تم إلغاء الطلب')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذّر الإلغاء: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _acceptIncoming() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      // قد لا يكون لدينا id محليًا؛ نطابق على العلاقة المعلّقة من الآخر إليّ
      if (_lastReq?['status'] != 'pending' || _lastReq?['sender_id'] != other) {
        await _sb
            .from('friend_requests')
            .update({'status': 'accepted'})
            .match({'sender_id': other, 'receiver_id': me, 'status': 'pending'});
      } else {
        final id = _lastReq?['id'];
        if (id != null) {
          await _sb.from('friend_requests').update({'status': 'accepted'}).eq('id', id);
        } else {
          await _sb
              .from('friend_requests')
              .update({'status': 'accepted'})
              .match({'sender_id': other, 'receiver_id': me, 'status': 'pending'});
        }
      }

      // ✅ ثبّت الصداقة بترتيب ثابت + onConflict
      await _ensureFriendsRow();

      // ✅ نظّف أي pending أخرى بين الطرفين بالاتجاهين
      await _cleanupPendingBetween(me, other);

      await _notify('friend_accepted', other, {'by': me});

      await _refreshProviderCache();
      await _load();

      await _broadcastUi('accept'); // << إشعار واجهة
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('تم قبول طلب الصداقة')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذّر القبول: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _rejectIncoming() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      // نحاول "declined" أولًا، ثم نfallback إلى "rejected" لو سكيمك لا يدعم "declined"
      Future<void> _updateTo(String st, {dynamic id}) async {
        if (id != null) {
          await _sb.from('friend_requests').update({'status': st}).eq('id', id);
        } else {
          await _sb
              .from('friend_requests')
              .update({'status': st})
              .match({'sender_id': other, 'receiver_id': me, 'status': 'pending'});
        }
      }

      if (_lastReq?['status'] != 'pending' || _lastReq?['sender_id'] != other) {
        try {
          await _updateTo('declined');
        } catch (_) {
          try {
            await _updateTo('rejected');
          } catch (_) {}
        }
      } else {
        final id = _lastReq?['id'];
        if (id != null) {
          try {
            await _updateTo('declined', id: id);
          } catch (_) {
            try {
              await _updateTo('rejected', id: id);
            } catch (_) {}
          }
        } else {
          try {
            await _updateTo('declined');
          } catch (_) {
            try {
              await _updateTo('rejected');
            } catch (_) {}
          }
        }
      }

      await _refreshProviderCache();
      await _load();

      await _broadcastUi('reject'); // << إشعار واجهة
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('تم رفض الطلب')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذّر الرفض: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _unfriend() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      // احذف أي سجل علاقة بين الطرفين (أي حالة)
      await _sb
          .from('friend_requests')
          .delete()
          .or('and(sender_id.eq.$me,receiver_id.eq.$other),and(sender_id.eq.$other,receiver_id.eq.$me)');

      await _removeFriendsRow();

      await _refreshProviderCache();
      await _load();

      await _broadcastUi('unfriend'); // << إشعار واجهة
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('تم إلغاء الصداقة')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذّر إلغاء الصداقة: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _block() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await _sb.from('blocks').insert({'blocker_id': me, 'blocked_id': other});

      // عند الحظر، ننظّف الصداقة/الطلبات أيضًا
      await _sb
          .from('friend_requests')
          .delete()
          .or('and(sender_id.eq.$me,receiver_id.eq.$other),and(sender_id.eq.$other,receiver_id.eq.$me)');
      await _removeFriendsRow();

      await _refreshProviderCache();
      await _load();

      await _broadcastUi('block'); // << إشعار واجهة
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('تم الحظر')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذّر الحظر: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _unblock() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await _sb
          .from('blocks')
          .delete()
          .match({'blocker_id': me, 'blocked_id': other});
      await _refreshProviderCache();
      await _load();

      await _broadcastUi('unblock'); // << إشعار واجهة
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('تم إلغاء الحظر')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذّر إلغاء الحظر: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // --------------------------------- الإبلاغ ---------------------------------

  Future<void> _openReportSheet() async {
    final formKey = GlobalKey<FormState>();
    String? reason;
    final details = TextEditingController();

    await showModalBottomSheet(
      isScrollControlled: true,
      context: context,
      builder: (ctx) {
        final bottom = MediaQuery.of(ctx).viewInsets.bottom;
        return Directionality(
          textDirection: TextDirection.rtl,
          child: Padding(
            padding: EdgeInsets.only(bottom: bottom),
            child: SafeArea(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Form(
                  key: formKey,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text('الإبلاغ عن المستخدم',
                          style: Theme.of(ctx).textTheme.titleMedium),
                      const SizedBox(height: 12),
                      DropdownButtonFormField<String>(
                        decoration: const InputDecoration(
                          labelText: 'سبب الإبلاغ *',
                        ),
                        items: const [
                          DropdownMenuItem(
                              value: 'spam', child: Text('رسائل مزعجة / إزعاج')),
                          DropdownMenuItem(
                              value: 'abuse', child: Text('محتوى مسيء أو تحرش')),
                          DropdownMenuItem(
                              value: 'fraud', child: Text('احتيال / طلبات مالية')),
                          DropdownMenuItem(
                              value: 'impersonation', child: Text('انتحال شخصية')),
                          DropdownMenuItem(
                              value: 'other', child: Text('سبب آخر')),
                        ],
                        onChanged: (v) => reason = v,
                        validator: (v) => (v == null || v.isEmpty)
                            ? 'اختر سبب الإبلاغ'
                            : null,
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: details,
                        maxLines: 4,
                        decoration: const InputDecoration(
                          labelText: 'تفاصيل (اختياري) — أدخل معلومات إضافية تساعدنا على التحقق',
                        ),
                      ),
                      const SizedBox(height: 16),
                      FilledButton.icon(
                        onPressed: () async {
                          if (!formKey.currentState!.validate()) return;
                          Navigator.pop(ctx);
                          await _submitReport(reason!, details.text.trim());
                        },
                        icon: const Icon(Icons.flag_outlined),
                        label: const Text('إرسال البلاغ'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Future<void> _submitReport(String reason, String details) async {
    try {
      await _sb.from('reports').insert({
        'reporter_id': me,
        'reported_id': other,
        'reason': reason,
        'details': details.isEmpty ? null : details,
      });
    if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('تم إرسال البلاغ')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذّر إرسال البلاغ: $e')),
        );
      }
    }
  }

  // --------------------------------- واجهة الأزرار ---------------------------------

  // يعيد صفًا يحتوي على الزر الأساسي + زر الإبلاغ
  Widget _withReport(Widget main) {
    return Wrap(
      spacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        main,
        OutlinedButton.icon(
          style: _btnStyle(outlined: true),
          onPressed: _busy ? null : _openReportSheet,
          icon: const Icon(Icons.flag_outlined),
          label: const Text('إبلاغ'),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    // لا تعرض شيء لو أنا أشاهد نفسي
    if (me.isEmpty || other.isEmpty || me == other) return const SizedBox.shrink();

    switch (_state) {
      case _RelState.loading:
        return OutlinedButton.icon(
          style: _btnStyle(outlined: true),
          onPressed: null,
          icon: const SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          label: const Text('...'),
        );

      case _RelState.blockedMe:
        // حتى لو كان محظورًا، أبقِ زر الإبلاغ متاحًا
        return _withReport(
          OutlinedButton.icon(
            style: _btnStyle(outlined: true),
            onPressed: null,
            icon: const Icon(Icons.block),
            label: const Text('لا يمكنك التفاعل (محظور)'),
          ),
        );

      case _RelState.iBlockedOther:
        return _withReport(
          FilledButton.icon(
            style: _btnStyle(),
            onPressed: _busy ? null : _unblock,
            icon: const Icon(Icons.block),
            label: const Text('محظور — إلغاء الحظر'),
          ),
        );

      case _RelState.none:
        return _withReport(
          FilledButton.icon(
            style: _btnStyle(),
            onPressed: _busy ? null : _sendRequest,
            icon: const Icon(Icons.person_add_alt),
            label: const Text('إضافة صديق'),
          ),
        );

      case _RelState.outgoing:
        return _withReport(
          OutlinedButton.icon(
            style: _btnStyle(outlined: true),
            onPressed: _busy ? null : _cancelOutgoing,
            icon: const Icon(Icons.hourglass_top),
            label: const Text('قيد الإرسال • إلغاء'),
          ),
        );

      case _RelState.incoming:
        return Wrap(
          spacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            FilledButton(
              style: _btnStyle(),
              onPressed: _busy ? null : _acceptIncoming,
              child: const Text('قبول'),
            ),
            OutlinedButton(
              style: _btnStyle(outlined: true),
              onPressed: _busy ? null : _rejectIncoming,
              child: const Text('رفض'),
            ),
            OutlinedButton.icon(
              style: _btnStyle(outlined: true),
              onPressed: _busy ? null : _openReportSheet,
              icon: const Icon(Icons.flag_outlined),
              label: const Text('إبلاغ'),
            ),
          ],
        );

      case _RelState.friends:
        return _withReport(
          FilledButton.tonalIcon(
            style: _btnStyle(),
            onPressed: _busy ? null : _openFriendsActions,
            icon: const Icon(Icons.check_circle),
            label: const Text('صديقك'),
          ),
        );
    }
  }

  Future<void> _openFriendsActions() async {
    await showModalBottomSheet(
      context: context,
      builder: (_) => Directionality(
        textDirection: TextDirection.rtl,
        child: SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 8),
              ListTile(
                leading: const Icon(Icons.person_remove_outlined),
                title: const Text('إلغاء الصداقة'),
                onTap: () async {
                  Navigator.pop(context);
                  await _unfriend();
                },
              ),
              ListTile(
                leading: const Icon(Icons.block, color: Colors.red),
                title: const Text('حظر'),
                onTap: () async {
                  Navigator.pop(context);
                  await _block();
                },
              ),
              const Divider(),
              ListTile(
                leading: const Icon(Icons.flag_outlined),
                title: const Text('إبلاغ'),
                onTap: () async {
                  Navigator.pop(context);
                  await _openReportSheet();
                },
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
  }
}
