// lib/providers/friends_provider.dart
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// حالات العلاقة الموحّدة على مستوى التطبيق
/// (أبقينا تسمياتك كما هي + أضفنا الحظر)
enum FriendStatus {
  loading,
  none,
  pendingSent,
  pendingReceived,
  friends,
  blockedMe,
  iBlockedOther,
}

/// إجراء عام لتسهيل النداء من الواجهات
enum FriendAction { send, accept, reject, cancel, remove }

class FriendsProvider extends ChangeNotifier {
  final String currentUserId;
  final SupabaseClient _sb = Supabase.instance.client;

  FriendsProvider({required this.currentUserId});

  // ----------------- ثوابت الحالات والجداول -----------------
  static const _T_REQ = 'friend_requests';
  static const _T_FRIENDS = 'friends';
  static const _T_BLOCKS = 'blocks';

  static const _C_SENDER = 'sender_id';
  static const _C_RECEIVER = 'receiver_id';
  static const _C_STATUS = 'status';
  static const _C_CREATED = 'created_at';

  static const _ST_PENDING = 'pending';
  static const _ST_ACCEPTED = 'accepted';
  static const _ST_DECLINED = 'declined';
  static const _ST_CANCELED = 'canceled';

  // كاش حالات العلاقات
  final Map<String, FriendStatus> _cache = {};
  // منع النداءات المتوازية لنفس الـ key
  final Map<String, bool> _inflight = {};

  // عدّادات عامة
  int _friendsCountSelf = 0;
  int _pendingIncoming = 0;
  int _pendingOutgoing = 0;

  // قنوات Realtime
  RealtimeChannel? _tablesCh;
  static RealtimeChannel? _uiEventsCh; // قناة بثّ عامّة (ui_events)

  // ===== Getters =====
  int get myFriendsCount => _friendsCountSelf;
  int get pendingIncomingCount => _pendingIncoming;
  int get pendingOutgoingCount => _pendingOutgoing;

  // قد ترغب بالنداء بهذا الاسم… alias مريح
  Future<void> bootstrap() => initRealtime();

  /// استدعِها عند بدء الجلسة (مثلاً داخل initState في الشاشة الرئيسية)
  Future<void> initRealtime() async {
    await _refreshCounts();
    _subscribeTablesRealtime();
    _ensureUiEventsChannel();
  }

  /// لإيقاف الاشتراك عند الخروج
  void disposeRealtime() {
    if (_tablesCh != null) {
      _sb.removeChannel(_tablesCh!);
      _tablesCh = null;
    }
    // لا نلغي ui_events (قناة مشتركة ساكنة).
  }

  @override
  void dispose() {
    disposeRealtime();
    super.dispose();
  }

  // =====================================================================
  //                              STATUS
  // =====================================================================

  /// قراءة الحالة مع مستخدم آخر (مع كاش)
  Future<FriendStatus> getStatus(String otherUserId) async {
    if (otherUserId.isEmpty || otherUserId == currentUserId) {
      return FriendStatus.none;
    }
    if (_cache.containsKey(otherUserId)) {
      return _cache[otherUserId]!;
    }

    _cache[otherUserId] = FriendStatus.loading;

    try {
      // 1) blocks (اتجاهين)
      final blkMine = await _sb
          .from(_T_BLOCKS)
          .select('blocker_id,blocked_id')
          .eq('blocker_id', currentUserId)
          .eq('blocked_id', otherUserId);

      if (blkMine is List && blkMine.isNotEmpty) {
        _cache[otherUserId] = FriendStatus.iBlockedOther;
        return _cache[otherUserId]!;
      }

      final blkTheirs = await _sb
          .from(_T_BLOCKS)
          .select('blocker_id,blocked_id')
          .eq('blocked_id', currentUserId)
          .eq('blocker_id', otherUserId);

      if (blkTheirs is List && blkTheirs.isNotEmpty) {
        _cache[otherUserId] = FriendStatus.blockedMe;
        return _cache[otherUserId]!;
      }

      // 2) friends (اختياري — قد لا يوجد الجدول)
      bool isFriend = false;
      try {
        final frA = await _sb
            .from(_T_FRIENDS)
            .select('user_a,user_b')
            .eq('user_a', currentUserId)
            .eq('user_b', otherUserId)
            .limit(1);

        final frB = await _sb
            .from(_T_FRIENDS)
            .select('user_a,user_b')
            .eq('user_a', otherUserId)
            .eq('user_b', currentUserId)
            .limit(1);

        isFriend =
            (frA is List && frA.isNotEmpty) || (frB is List && frB.isNotEmpty);
      } catch (_) {
        // قد لا يوجد جدول friends — لا مشكلة
      }
      if (isFriend) {
        _cache[otherUserId] = FriendStatus.friends;
        return _cache[otherUserId]!;
      }

      // 3) friend_requests — أحدث سجل بين الطرفين
      final res = await _sb
          .from(_T_REQ)
          .select('$_C_SENDER, $_C_RECEIVER, $_C_STATUS, $_C_CREATED')
          .or(
            'and($_C_SENDER.eq.$currentUserId,$_C_RECEIVER.eq.$otherUserId),'
            'and($_C_SENDER.eq.$otherUserId,$_C_RECEIVER.eq.$currentUserId)',
          )
          .order(_C_CREATED, ascending: false)
          .limit(1)
          .maybeSingle();

      if (res == null) {
        _cache[otherUserId] = FriendStatus.none;
      } else {
        final sender = (res[_C_SENDER] ?? '').toString();
        final receiver = (res[_C_RECEIVER] ?? '').toString();
        final status = (res[_C_STATUS] ?? '').toString();

        if (status == _ST_ACCEPTED) {
          _cache[otherUserId] = FriendStatus.friends;
        } else if (status == _ST_PENDING && sender == currentUserId) {
          _cache[otherUserId] = FriendStatus.pendingSent;
        } else if (status == _ST_PENDING && receiver == currentUserId) {
          _cache[otherUserId] = FriendStatus.pendingReceived;
        } else {
          _cache[otherUserId] = FriendStatus.none;
        }
      }

      return _cache[otherUserId]!;
    } catch (e) {
      debugPrint('FriendsProvider.getStatus error: $e');
      _cache[otherUserId] = FriendStatus.none;
      return FriendStatus.none;
    } finally {
      notifyListeners();
    }
  }

  /// Bulk: أسرع عند بناء شبكات كبيرة (يبقي كاشك محدثًا)
  Future<Map<String, FriendStatus>> getStatusesBulk(List<String> userIds) async {
    final Map<String, FriendStatus> out = {};
    final ids =
        userIds.where((id) => id.isNotEmpty && id != currentUserId).toSet().toList();
    if (ids.isEmpty) return out;

    // أعد من الكاش أولًا
    for (final id in ids) {
      if (_cache.containsKey(id)) out[id] = _cache[id]!;
    }
    final missing = ids.where((id) => !_cache.containsKey(id)).toList();
    if (missing.isEmpty) return out;

    // 1) blocks (اتجاهين) باستخدام inFilter
    try {
      final blkMine = await _sb
          .from(_T_BLOCKS)
          .select('blocker_id,blocked_id')
          .eq('blocker_id', currentUserId)
          .inFilter('blocked_id', missing);

      final blkTheirs = await _sb
          .from(_T_BLOCKS)
          .select('blocker_id,blocked_id')
          .eq('blocked_id', currentUserId)
          .inFilter('blocker_id', missing);

      for (final r in (blkMine as List? ?? const [])) {
        final bd = (r['blocked_id'] ?? '').toString();
        if (bd.isEmpty) continue;
        _cache[bd] = FriendStatus.iBlockedOther;
        out[bd] = FriendStatus.iBlockedOther;
      }
      for (final r in (blkTheirs as List? ?? const [])) {
        final br = (r['blocker_id'] ?? '').toString();
        if (br.isEmpty) continue;
        _cache[br] = FriendStatus.blockedMe;
        out[br] = FriendStatus.blockedMe;
      }
    } catch (_) {}

    // احذف المحجوبين من missing
    final still = missing.where((id) => !_cache.containsKey(id)).toList();
    if (still.isEmpty) return out;

    // 2) friends (اتجاهين) باستخدام inFilter
    try {
      final frA = await _sb
          .from(_T_FRIENDS)
          .select('user_a,user_b')
          .eq('user_a', currentUserId)
          .inFilter('user_b', still);

      final frB = await _sb
          .from(_T_FRIENDS)
          .select('user_a,user_b')
          .eq('user_b', currentUserId)
          .inFilter('user_a', still);

      for (final r in (frA as List? ?? const [])) {
        final other = (r['user_b'] ?? '').toString();
        if (other.isEmpty) continue;
        _cache[other] = FriendStatus.friends;
        out[other] = FriendStatus.friends;
      }
      for (final r in (frB as List? ?? const [])) {
        final other = (r['user_a'] ?? '').toString();
        if (other.isEmpty) continue;
        _cache[other] = FriendStatus.friends;
        out[other] = FriendStatus.friends;
      }
    } catch (_) {}

    final still2 = still.where((id) => !_cache.containsKey(id)).toList();
    if (still2.isEmpty) return out;

    // 3) friend_requests (أحدث سجل باتجاهين)
    try {
      final rowsSent = await _sb
          .from(_T_REQ)
          .select('$_C_SENDER,$_C_RECEIVER,$_C_STATUS,$_C_CREATED')
          .eq(_C_SENDER, currentUserId)
          .inFilter(_C_RECEIVER, still2)
          .order(_C_CREATED, ascending: false);

      final rowsRecv = await _sb
          .from(_T_REQ)
          .select('$_C_SENDER,$_C_RECEIVER,$_C_STATUS,$_C_CREATED')
          .eq(_C_RECEIVER, currentUserId)
          .inFilter(_C_SENDER, still2)
          .order(_C_CREATED, ascending: false);

      final Map<String, Map<String, dynamic>> latest = {};
      void consider(List rs) {
        for (final r in rs) {
          final m = Map<String, dynamic>.from(r as Map);
          final s = (m[_C_SENDER] ?? '').toString();
          final rc = (m[_C_RECEIVER] ?? '').toString();
          String? other;
          if (s == currentUserId && still2.contains(rc)) other = rc;
          if (rc == currentUserId && still2.contains(s)) other = s;
          if (other == null) continue;

          final cur = latest[other];
          if (cur == null) {
            latest[other] = m;
          } else {
            final tNew = DateTime.tryParse((m[_C_CREATED] ?? '').toString()) ??
                DateTime.fromMillisecondsSinceEpoch(0);
            final tCur = DateTime.tryParse((cur[_C_CREATED] ?? '').toString()) ??
                DateTime.fromMillisecondsSinceEpoch(0);
            if (tNew.isAfter(tCur)) latest[other] = m;
          }
        }
      }

      consider(rowsSent as List);
      consider(rowsRecv as List);

      for (final id in still2) {
        final m = latest[id];
        if (m == null) {
          _cache[id] = FriendStatus.none;
        } else {
          final sender = (m[_C_SENDER] ?? '').toString();
          final status = (m[_C_STATUS] ?? '').toString();
          if (status == _ST_ACCEPTED) {
            _cache[id] = FriendStatus.friends;
          } else if (status == _ST_PENDING && sender == currentUserId) {
            _cache[id] = FriendStatus.pendingSent;
          } else if (status == _ST_PENDING && sender != currentUserId) {
            _cache[id] = FriendStatus.pendingReceived;
          } else {
            _cache[id] = FriendStatus.none;
          }
        }
        out[id] = _cache[id]!;
      }
    } catch (e) {
      debugPrint('FriendsProvider.getStatusesBulk error: $e');
    }

    notifyListeners();
    return out;
  }

  Future<bool> areFriends(String otherUserId) async {
    final st = await getStatus(otherUserId);
    return st == FriendStatus.friends;
  }

  /// مسح حالة مستخدم وإعادة قراءتها
  Future<FriendStatus> refreshStatus(String otherUserId) async {
    _cache.remove(otherUserId);
    return getStatus(otherUserId);
  }

  // =====================================================================
  //                              ACTIONS
  // =====================================================================

  Future<void> _guarded(String key, Future<void> Function() fn) async {
    if (_inflight[key] == true) return;
    _inflight[key] = true;
    try {
      await fn();
    } finally {
      _inflight.remove(key);
    }
  }

  /// ترتيب قياسي + upsert آمن للصداقة
  Future<void> ensureFriendship(String a, String b) async {
    final u1 = (a.compareTo(b) <= 0) ? a : b;
    final u2 = (a.compareTo(b) <= 0) ? b : a;
    await _sb
        .from(_T_FRIENDS)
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
  }

  /// تنظيف أي pending متبقية بين الطرفين
  Future<void> _cleanupPendingBetween(String a, String b) async {
    await _sb
        .from(_T_REQ)
        .delete()
        .or(
          'and($_C_SENDER.eq.$a,$_C_RECEIVER.eq.$b,$_C_STATUS.eq.$_ST_PENDING),'
          'and($_C_SENDER.eq.$b,$_C_RECEIVER.eq.$a,$_C_STATUS.eq.$_ST_PENDING)',
        );
  }

  /// إرسال طلب صداقة
  Future<void> sendFriendRequest(String otherUserId) async {
    await _guarded('send:$otherUserId', () async {
      try {
        // منع ازدواج pending باتجاهين
        final exists = await _sb
            .from(_T_REQ)
            .select('id')
            .or(
              'and($_C_SENDER.eq.$currentUserId,$_C_RECEIVER.eq.$otherUserId,$_C_STATUS.eq.$_ST_PENDING),'
              'and($_C_SENDER.eq.$otherUserId,$_C_RECEIVER.eq.$currentUserId,$_C_STATUS.eq.$_ST_PENDING)',
            )
            .limit(1);
        if (exists is List && exists.isNotEmpty) {
          _cache[otherUserId] = FriendStatus.pendingSent;
        } else {
          await _sb.from(_T_REQ).insert({
            _C_SENDER: currentUserId,
            _C_RECEIVER: otherUserId,
            _C_STATUS: _ST_PENDING,
            _C_CREATED: DateTime.now().toUtc().toIso8601String(),
          });
          _cache[otherUserId] = FriendStatus.pendingSent;
        }
        await _refreshCounts();
        notifyListeners();
      } catch (e) {
        debugPrint('FriendsProvider.sendFriendRequest error: $e');
      }
    });
  }

  /// قبول طلب (الطرف الآخر هو المرسل)
  Future<void> acceptFriendRequest(String otherUserId) async {
    await _guarded('accept:$otherUserId', () async {
      try {
        // 1) ثبّت الصداقة بترتيب ثابت + onConflict
        await ensureFriendship(currentUserId, otherUserId);

        // 2) حدّث حالة الطلب إلى accepted (إن وُجد pending)
        final updated = await _sb
            .from(_T_REQ)
            .update({_C_STATUS: _ST_ACCEPTED})
            .match({
              _C_SENDER: otherUserId,
              _C_RECEIVER: currentUserId,
              _C_STATUS: _ST_PENDING,
            })
            .select();

        // 3) في حال عدم وجود pending (اختلاف حالة/تأخير Realtime)، جرّب بدون شرط الحالة
        if (!(updated is List && updated.isNotEmpty)) {
          await _sb
              .from(_T_REQ)
              .update({_C_STATUS: _ST_ACCEPTED})
              .match({_C_SENDER: otherUserId, _C_RECEIVER: currentUserId})
              .select();
        }

        // 4) نظّف أي pending أخرى بين الطرفين بالاتجاهين
        await _cleanupPendingBetween(currentUserId, otherUserId);

        // 5) عدّل الكاش والعدّادات
        _cache[otherUserId] = FriendStatus.friends;
        await _refreshCounts();
        notifyListeners();

        // 6) بثّ داخلي لتحديث باقي الشاشات
        try {
          _uiEventsCh?.sendBroadcastMessage(
            event: 'friendship_changed',
            payload: {
              'action': 'accepted',
              'by': currentUserId,
              'other': otherUserId,
              'ts': DateTime.now().toIso8601String(),
            },
          );
        } catch (_) {}
      } catch (e) {
        debugPrint('FriendsProvider.acceptFriendRequest error: $e');
      }
    });
  }

  /// رفض طلب (الطرف الآخر هو المرسل)
  /// ✅ الآن يدعم الرفض من «الملف الشخصي» أيضًا:
  ///   إن لم يوجد طلب وارد "pending" منك إليه، سيُلغِي أي طلب صادر منك (canceled).
  Future<void> rejectFriendRequest(String otherUserId) async {
    await _guarded('reject:$otherUserId', () async {
      try {
        bool changed = false;
        String actionEmitted = 'rejected';

        // 1) حدّث pending (الوارد) → declined
        final upd1 = await _sb
            .from(_T_REQ)
            .update({_C_STATUS: _ST_DECLINED})
            .match({
              _C_SENDER: otherUserId,
              _C_RECEIVER: currentUserId,
              _C_STATUS: _ST_PENDING,
            })
            .select();
        changed = (upd1 is List && upd1.isNotEmpty);

        // 2) لو لم يتغير شيء، حدّث بدون شرط الحالة
        List? upd2;
        if (!changed) {
          upd2 = await _sb
              .from(_T_REQ)
              .update({_C_STATUS: _ST_DECLINED})
              .match({_C_SENDER: otherUserId, _C_RECEIVER: currentUserId})
              .select();
          changed = (upd2 is List && upd2.isNotEmpty);
        }

        // 3) لو ما زال لا شيء: احذف أي pending وارد كحل أخير (انعدام التناسق)
        if (!changed) {
          final del = await _sb
              .from(_T_REQ)
              .delete()
              .match({
                _C_SENDER: otherUserId,
                _C_RECEIVER: currentUserId,
                _C_STATUS: _ST_PENDING,
              })
              .select();
          changed = (del is List && del.isNotEmpty);
        }

        // 4) لو لم نجد طلبًا واردًا أصلًا، افترض أن الطلب صادر مني → ألغِه
        if (!changed) {
          actionEmitted = 'canceled';
          final updOut = await _sb
              .from(_T_REQ)
              .update({_C_STATUS: _ST_CANCELED})
              .match({
                _C_SENDER: currentUserId,
                _C_RECEIVER: otherUserId,
                _C_STATUS: _ST_PENDING,
              })
              .select();

          if (!(updOut is List && updOut.isNotEmpty)) {
            await _sb
                .from(_T_REQ)
                .update({_C_STATUS: _ST_CANCELED})
                .match({_C_SENDER: currentUserId, _C_RECEIVER: otherUserId})
                .select();
          }
        }

        _cache[otherUserId] = FriendStatus.none;
        await _refreshCounts();
        notifyListeners();

        // بثّ داخلي لتحديث شاشات أخرى
        try {
          _uiEventsCh
              ?.sendBroadcastMessage(event: 'friendship_changed', payload: {
            'action': actionEmitted, // 'rejected' أو 'canceled'
            'by': currentUserId,
            'other': otherUserId,
            'ts': DateTime.now().toIso8601String(),
          });
        } catch (_) {}
      } catch (e) {
        debugPrint('FriendsProvider.rejectFriendRequest error: $e');
      }
    });
  }

  /// إلغاء طلب معلّق (أنا المرسل)
  Future<void> cancelFriendRequest(String otherUserId) async {
    await _guarded('cancel:$otherUserId', () async {
      try {
        // 1) pending → canceled
        final upd1 = await _sb
            .from(_T_REQ)
            .update({_C_STATUS: _ST_CANCELED})
            .match({
              _C_SENDER: currentUserId,
              _C_RECEIVER: otherUserId,
              _C_STATUS: _ST_PENDING,
            })
            .select();

        // 2) لو لم يتغير شيء، حدّث بدون شرط الحالة
        if (!(upd1 is List && upd1.isNotEmpty)) {
          await _sb
              .from(_T_REQ)
              .update({_C_STATUS: _ST_CANCELED})
              .match({_C_SENDER: currentUserId, _C_RECEIVER: otherUserId})
              .select();
        }

        _cache[otherUserId] = FriendStatus.none;
        await _refreshCounts();
        notifyListeners();

        try {
          _uiEventsCh
              ?.sendBroadcastMessage(event: 'friendship_changed', payload: {
            'action': 'canceled',
            'by': currentUserId,
            'other': otherUserId,
            'ts': DateTime.now().toIso8601String(),
          });
        } catch (_) {}
      } catch (e) {
        debugPrint('FriendsProvider.cancelFriendRequest error: $e');
      }
    });
  }

  /// حذف الصداقة (Unfriend)
  Future<void> removeFriendship(String otherUserId) async {
    await _guarded('remove:$otherUserId', () async {
      try {
        // إزالة accepted من friend_requests (لو موجودة)
        await _sb.from(_T_REQ).delete().or(
            'and($_C_SENDER.eq.$currentUserId,$_C_RECEIVER.eq.$otherUserId,$_C_STATUS.eq.$_ST_ACCEPTED),'
            'and($_C_SENDER.eq.$otherUserId,$_C_RECEIVER.eq.$currentUserId,$_C_STATUS.eq.$_ST_ACCEPTED)');

        // إزالة من جدول friends (لو موجود)
        try {
          await _sb.from(_T_FRIENDS).delete().or(
                'and(user_a.eq.$currentUserId,user_b.eq.$otherUserId),'
                'and(user_a.eq.$otherUserId,user_b.eq.$currentUserId)',
              );
        } catch (_) {}
      } catch (e) {
        debugPrint('FriendsProvider.removeFriendship error: $e');
      } finally {
        _cache[otherUserId] = FriendStatus.none;
        await _refreshCounts();
        notifyListeners();

        try {
          _uiEventsCh
              ?.sendBroadcastMessage(event: 'friendship_changed', payload: {
            'action': 'removed',
            'by': currentUserId,
            'other': otherUserId,
            'ts': DateTime.now().toIso8601String(),
          });
        } catch (_) {}
      }
    });
  }

  /// دالة موحّدة (إن احتجتها في الواجهة)
  Future<void> handleFriendAction(String otherUserId, FriendAction action) async {
    switch (action) {
      case FriendAction.send:
        await sendFriendRequest(otherUserId);
        break;
      case FriendAction.accept:
        await acceptFriendRequest(otherUserId);
        break;
      case FriendAction.reject:
        await rejectFriendRequest(otherUserId); // تتكفل بالرفض أو الإلغاء تلقائيًا
        break;
      case FriendAction.cancel:
        await cancelFriendRequest(otherUserId);
        break;
      case FriendAction.remove:
        await removeFriendship(otherUserId);
        break;
    }
  }

  // =====================================================================
  //                          QUERIES FOR UI
  // =====================================================================

  Future<List<Map<String, dynamic>>> fetchPendingRequests({
    int limit = 50,
    int offset = 0,
  }) async {
    try {
      final reqs = await _sb
          .from(_T_REQ)
          .select(
              'id, $_C_SENDER, $_C_RECEIVER, $_C_STATUS, $_C_CREATED, profiles:$_C_SENDER(full_name, avatar_url)')
          .eq(_C_RECEIVER, currentUserId)
          .eq(_C_STATUS, _ST_PENDING)
          .order(_C_CREATED, ascending: false)
          .range(offset, offset + limit - 1);

      return (reqs as List).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    } catch (e) {
      debugPrint('FriendsProvider.fetchPendingRequests error: $e');
      return [];
    }
  }

  Future<List<Map<String, dynamic>>> fetchPendingSentRequests({
    int limit = 50,
    int offset = 0,
  }) async {
    try {
      final reqs = await _sb
          .from(_T_REQ)
          .select(
              'id, $_C_SENDER, $_C_RECEIVER, $_C_STATUS, $_C_CREATED, profiles:$_C_RECEIVER(full_name, avatar_url)')
          .eq(_C_SENDER, currentUserId)
          .eq(_C_STATUS, _ST_PENDING)
          .order(_C_CREATED, ascending: false)
          .range(offset, offset + limit - 1);

      return (reqs as List).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    } catch (e) {
      debugPrint('FriendsProvider.fetchPendingSentRequests error: $e');
      return [];
    }
  }

  /// اقتراحات: تُظهر فقط من **لم تُرسل لهم طلبًا** (وتستبعد الأصدقاء والمحجوبين).
  Future<List<Map<String, dynamic>>> fetchSuggestions({
    int limit = 20,
    int offset = 0,
  }) async {
    try {
      // 0) محجوبين (اتجاهين)
      final blkMine = await _sb
          .from(_T_BLOCKS)
          .select('blocked_id')
          .eq('blocker_id', currentUserId);
      final blkTheirs = await _sb
          .from(_T_BLOCKS)
          .select('blocker_id')
          .eq('blocked_id', currentUserId);

      final Set<String> blocked = {
        for (final r in (blkMine as List? ?? const []))
          (r['blocked_id'] ?? '').toString(),
        for (final r in (blkTheirs as List? ?? const []))
          (r['blocker_id'] ?? '').toString(),
      }..removeWhere((e) => e.isEmpty);

      // 1) بروفايلات
      final profs = await _sb
          .from('profiles')
          .select('id, full_name, avatar_url, created_at')
          .neq('id', currentUserId)
          .order('created_at', ascending: false)
          .range(offset, offset + limit - 1);

      // 2) أصدقائي (مقبول)
      final frA = await _sb
          .from(_T_REQ)
          .select('$_C_SENDER,$_C_RECEIVER,$_C_STATUS')
          .or('$_C_SENDER.eq.$currentUserId,$_C_RECEIVER.eq.$currentUserId')
          .eq(_C_STATUS, _ST_ACCEPTED);

      final Set<String> myFriends = {};
      for (final f in (frA as List)) {
        final s = (f[_C_SENDER] ?? '').toString();
        final r = (f[_C_RECEIVER] ?? '').toString();
        if (s == currentUserId && r.isNotEmpty) myFriends.add(r);
        if (r == currentUserId && s.isNotEmpty) myFriends.add(s);
      }

      // 3) الطلبات الصادرة مني فقط (pending) — حتى لا يظهروا بالمقترحات
      final pendOut = await _sb
          .from(_T_REQ)
          .select('$_C_RECEIVER')
          .eq(_C_SENDER, currentUserId)
          .eq(_C_STATUS, _ST_PENDING);

      final Set<String> sentPending = {
        for (final r in (pendOut as List? ?? const []))
          (r[_C_RECEIVER] ?? '').toString(),
      }..removeWhere((e) => e.isEmpty);

      // 4) خرّج القائمة
      final List<Map<String, dynamic>> out = [];
      for (final p in (profs as List)) {
        final pid = (p['id'] ?? '').toString();
        if (pid.isEmpty) continue;
        if (blocked.contains(pid)) continue;        // محجوب/حابس
        if (myFriends.contains(pid)) continue;      // صديق بالفعل
        if (sentPending.contains(pid)) continue;    // أرسلت له طلبًا بالفعل

        out.add({
          'id': pid,
          'full_name': p['full_name'],
          'avatar_url': p['avatar_url'],
          'mutual_count': 0,
        });
      }
      return out;
    } catch (e) {
      debugPrint('FriendsProvider.fetchSuggestions error: $e');
      return [];
    }
  }

  // =====================================================================
  //                              REALTIME
  // =====================================================================

  void _subscribeTablesRealtime() {
    // ألغِ القديم إن وُجد
    if (_tablesCh != null) {
      _sb.removeChannel(_tablesCh!);
      _tablesCh = null;
    }

    _tablesCh = _sb
        .channel('public:friends_provider')
        // friend_requests
        ..onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: _T_REQ,
          callback: (payload) async {
            final m = payload.newRecord ?? payload.oldRecord;
            if (m == null) return;
            final s = (m[_C_SENDER] ?? '').toString();
            final r = (m[_C_RECEIVER] ?? '').toString();
            if (s == currentUserId || r == currentUserId) {
              await _refreshCounts();
              final other = s == currentUserId ? r : s;
              if (other.isNotEmpty) _cache.remove(other);
              notifyListeners();
            }
          },
        )
        // friends (اختياري)
        ..onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: _T_FRIENDS,
          callback: (payload) async {
            final m = payload.newRecord ?? payload.oldRecord;
            if (m == null) return;
            final a = (m['user_a'] ?? m['user_id'] ?? '').toString();
            final b = (m['user_b'] ?? m['friend_id'] ?? '').toString();
            if (a == currentUserId || b == currentUserId) {
              await _refreshCounts();
              final other = a == currentUserId ? b : a;
              if (other.isNotEmpty) _cache.remove(other);
              notifyListeners();
            }
          },
        )
        // blocks
        ..onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: _T_BLOCKS,
          callback: (payload) async {
            final m = payload.newRecord ?? payload.oldRecord;
            if (m == null) return;
            final br = (m['blocker_id'] ?? '').toString();
            final bd = (m['blocked_id'] ?? '').toString();
            if (br == currentUserId || bd == currentUserId) {
              final other = br == currentUserId ? bd : br;
              if (other.isNotEmpty) _cache.remove(other);
              notifyListeners();
            }
          },
        )
        ..subscribe();
  }

  void _ensureUiEventsChannel() {
    if (_uiEventsCh != null) return;
    _uiEventsCh = _sb.channel('ui_events');
    _uiEventsCh!
        .onBroadcast(
          event: 'friendship_changed',
          // التوقيع الآمن عبر إصدارات supabase_flutter
          callback: (payload, [ref]) async {
            try {
              // {action, by, other, ts}
              final by = (payload['by'] ?? '').toString();
              final other = (payload['other'] ?? '').toString();
              if (by.isEmpty || other.isEmpty) return;
              if (by != currentUserId && other != currentUserId) return;

              await _refreshCounts();
              final target = (by == currentUserId) ? other : by;
              if (target.isNotEmpty) _cache.remove(target);
              notifyListeners();
            } catch (_) {}
          },
        )
        .subscribe();
  }

  // =====================================================================
  //                              COUNTS
  // =====================================================================

  /// يجلب العدّادات (يحاول friends أولًا ثم يسقط على friend_requests)
  Future<void> _refreshCounts() async {
    // friends count
    try {
      int c = 0;
      try {
        final frA =
            await _sb.from(_T_FRIENDS).select('user_a,user_b').eq('user_a', currentUserId);
        final frB =
            await _sb.from(_T_FRIENDS).select('user_a,user_b').eq('user_b', currentUserId);

        if (frA is List) c += frA.length;
        if (frB is List) c += frB.length;
        _friendsCountSelf = c;
      } catch (_) {
        // fallback: accepted in friend_requests
        final acc = await _sb
            .from(_T_REQ)
            .select('id')
            .or('$_C_SENDER.eq.$currentUserId,$_C_RECEIVER.eq.$currentUserId')
            .eq(_C_STATUS, _ST_ACCEPTED);
        _friendsCountSelf = (acc is List) ? acc.length : 0;
      }
    } catch (_) {
      _friendsCountSelf = 0;
    }

    // incoming pending
    try {
      final pendIn = await _sb
          .from(_T_REQ)
          .select('id')
          .eq(_C_RECEIVER, currentUserId)
          .eq(_C_STATUS, _ST_PENDING);
      _pendingIncoming = (pendIn is List) ? pendIn.length : 0;
    } catch (_) {
      _pendingIncoming = 0;
    }

    // outgoing pending
    try {
      final pendOut = await _sb
          .from(_T_REQ)
          .select('id')
          .eq(_C_SENDER, currentUserId)
          .eq(_C_STATUS, _ST_PENDING);
      _pendingOutgoing = (pendOut is List) ? pendOut.length : 0;
    } catch (_) {
      _pendingOutgoing = 0;
    }
  }
}
