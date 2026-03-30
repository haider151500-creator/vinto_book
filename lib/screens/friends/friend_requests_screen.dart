// lib/screens/friends/friend_requests_screen.dart
//
// نسخة مع تحديث تلقائي + سحب للتحديث:
// - تعرض الطلبات المعلّقة فقط (pending) بتبويبَين (الواردة/الصادرة).
// - بعد أي إجراء (إرسال/قبول/رفض/إلغاء) يتم تحديث القوائم فورًا + تحديث الكاش/نتائج البحث.
// - Realtime مفعّل لتلقّي تغييرات الطرف الآخر.
// - سحب للتحديث أعلى الصفحة لتحديث الطلبات والاقتراحات.
// - زر نتيجة البحث يتكيّف مع العلاقة: إضافة صديق / بانتظار القبول / لديك طلب وارد / صديقك.

import 'dart:math';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../widgets/user_link.dart';
import '../../utils/nav.dart';

class FriendRequestsScreen extends StatefulWidget {
  const FriendRequestsScreen({super.key});

  @override
  State<FriendRequestsScreen> createState() => _FriendRequestsScreenState();
}

enum _ReqTab { incoming, outgoing }
enum _Rel { friend, pendingOutgoing, pendingIncoming, none }

class _FriendRequestsScreenState extends State<FriendRequestsScreen> {
  final _sb = Supabase.instance.client;
  String? _me;

  // تبويب
  _ReqTab _activeTab = _ReqTab.incoming;

  // بحث
  final TextEditingController _searchCtrl = TextEditingController();
  bool _loadingSearch = false;
  List<Map<String, dynamic>> _searchResults = [];
  final Map<String, _Rel> _relCache = {}; // كاش علاقة نتائج البحث

  // الطلبات
  bool _loadingPending = false;
  List<Map<String, dynamic>> _incoming = []; // receiver = me
  List<Map<String, dynamic>> _outgoing = []; // sender   = me
  RealtimeChannel? _channel;

  // اقتراحات
  bool _loadingSuggestions = false;
  final int _suggestPageSize = 20;
  int _suggestPage = 0;
  int _suggestSeed = DateTime.now().millisecondsSinceEpoch;
  List<_FriendSuggestion> _suggestedAll = [];
  List<_FriendSuggestion> _suggestedPage = [];

  int get _incomingCount => _incoming.length;

  @override
  void initState() {
    super.initState();
    _me = _sb.auth.currentUser?.id;
    _loadPending();
    _subscribeRealtime();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    if (_channel != null) _sb.removeChannel(_channel!);
    super.dispose();
  }

  // ===================== Realtime =====================
  void _subscribeRealtime() {
    final me = _me;
    if (me == null) return;

    _channel = _sb
        .channel('public:friend_requests(screen)')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'friend_requests',
          callback: (payload) {
            final data = payload.newRecord ?? payload.oldRecord;
            if (data == null) return;
            final rcv = (data['receiver_id'] ?? '').toString();
            final snd = (data['sender_id'] ?? '').toString();
            if (rcv == me || snd == me) {
              _loadPending();
              _refreshVisibleRelations(); // حدّث أزرار نتيجة البحث إن كانت ظاهرة
            }
          },
        )
        .subscribe();
  }

  // ===================== تحميل الطلبات (pending فقط) =====================
  Future<void> _loadPending() async {
    setState(() {
      _loadingPending = true;
      _incoming = [];
      _outgoing = [];
    });

    final me = _me;
    if (me == null) {
      setState(() => _loadingPending = false);
      return;
    }

    try {
      final reqs = await _sb
          .from('friend_requests')
          .select('id, sender_id, receiver_id, status, created_at')
          .or('and(receiver_id.eq.$me,status.eq.pending),and(sender_id.eq.$me,status.eq.pending)')
          .order('created_at', ascending: false) as List;

      final otherIds = <String>{};
      for (final r in reqs) {
        final row = Map<String, dynamic>.from(r as Map);
        final sid = (row['sender_id'] ?? '').toString();
        final rid = (row['receiver_id'] ?? '').toString();
        final other = (rid == me) ? sid : rid;
        if (other.isNotEmpty) otherIds.add(other);
      }

      final profilesMap = <String, Map<String, dynamic>>{};
      if (otherIds.isNotEmpty) {
        final quoted = otherIds.map((e) => '"$e"').join(',');
        final rows = await _sb
            .from('profiles')
            .select('id,name,avatar_url')
            .filter('id', 'in', '($quoted)');
        for (final r in (rows as List)) {
          final m = Map<String, dynamic>.from(r as Map);
          profilesMap[m['id'].toString()] = m;
        }
      }

      final incoming = <Map<String, dynamic>>[];
      final outgoing = <Map<String, dynamic>>[];

      for (final r in reqs) {
        final row = Map<String, dynamic>.from(r as Map);
        final sid = (row['sender_id'] ?? '').toString();
        final rid = (row['receiver_id'] ?? '').toString();
        final otherId = (rid == me) ? sid : rid;
        final item = {'req': row, 'other': profilesMap[otherId]};
        if (rid == me) {
          incoming.add(item);
        } else {
          outgoing.add(item);
        }
      }

      if (!mounted) return;
      setState(() {
        _incoming = incoming;
        _outgoing = outgoing;
        _loadingPending = false;
      });

      await _buildSuggestions(reset: true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _loadingPending = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('تعذّر تحميل الطلبات: $e')));
    }
  }

  // ===================== سحب للتحديث =====================
  Future<void> _refreshAll() async {
    await _loadPending();
    await _buildSuggestions(reset: true);
    _refreshVisibleRelations();
  }

  // ===================== بحث =====================
  Future<void> _search() async {
    final q = _searchCtrl.text.trim();
    setState(() {
      _loadingSearch = true;
      _searchResults = [];
    });

    if (_me == null || q.isEmpty) {
      setState(() => _loadingSearch = false);
      return;
    }

    try {
      final rows = await _sb
          .from('profiles')
          .select('id, name, avatar_url')
          .ilike('name', '%$q%')
          .limit(10);

      final list = (rows as List)
          .map((x) => Map<String, dynamic>.from(x as Map))
          .where((p) => (p['id'] as String?) != _me)
          .toList();

      if (!mounted) return;
      setState(() {
        _searchResults = list;
        _loadingSearch = false;
      });

      _prefetchRelations(list.map((e) => (e['id'] ?? '').toString()).toList());
    } catch (e) {
      if (!mounted) return;
      setState(() => _loadingSearch = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('فشل البحث: $e')));
    }
  }

  void _cancelSearch() {
    _searchCtrl.clear();
    setState(() {
      _searchResults = [];
    });
  }

  // ===================== Helpers لطلبات القبول/الرفض/الإلغاء =====================

  /// يحاول تحديث السجل بالـ id، وإن فشل يحدث بناءً على الزوج (sender/receiver + status=pending).
  /// يعيد عدد الصفوف المتأثرة. (في الإلغاء، نحاول الحذف كـ fallback أخير)
  Future<int> _updateStatusFlexible({
    required Map<String, dynamic> row,
    required String newStatus,
    bool allowDeleteFallback = false,
  }) async {
    final id = row['id'];
    final senderId = (row['sender_id'] ?? '').toString();
    final receiverId = (row['receiver_id'] ?? '').toString();

    // 1) محاولة بواسطة id
    try {
      final res = await _sb
          .from('friend_requests')
          .update({'status': newStatus})
          .eq('id', id)
          .select('id');
      final list = (res as List);
      if (list.isNotEmpty) return list.length;
    } catch (_) {
      // نتجاهل — سنجرب خطة بديلة
    }

    // 2) مطابقة الزوج مع status=pending
    try {
      final res = await _sb
          .from('friend_requests')
          .update({'status': newStatus})
          .match({
            'sender_id': senderId,
            'receiver_id': receiverId,
            'status': 'pending',
          })
          .select('id');
      final list = (res as List);
      if (list.isNotEmpty) return list.length;
    } catch (_) {}

    // 3) (اختياري) — حذف السجل المعلّق لضمان اختفائه من القوائم عند عدم السماح بالتحديث
    if (allowDeleteFallback) {
      try {
        final res = await _sb
            .from('friend_requests')
            .delete()
            .match({
              'sender_id': senderId,
              'receiver_id': receiverId,
              'status': 'pending',
            })
            .select('id');
        final list = (res as List);
        if (list.isNotEmpty) return list.length;
      } catch (_) {}
    }

    return 0;
  }

  // إزالة متفائلة محليًا
  Map<String, dynamic>? _removeLocallyByRow(Map<String, dynamic> row) {
    bool _eq(Map<String, dynamic> it) {
      final r = Map<String, dynamic>.from(it['req'] as Map);
      final idA = r['id']?.toString();
      final idB = row['id']?.toString();
      if (idA != null && idB != null && idA == idB) return true;
      // مطابقة بالزوج
      return (r['sender_id']?.toString() == row['sender_id']?.toString()) &&
          (r['receiver_id']?.toString() == row['receiver_id']?.toString());
    }

    final iIdx = _incoming.indexWhere(_eq);
    if (iIdx >= 0) return _incoming.removeAt(iIdx);

    final oIdx = _outgoing.indexWhere(_eq);
    if (oIdx >= 0) return _outgoing.removeAt(oIdx);

    return null;
  }

  void _insertBack(Map<String, dynamic> item) {
    final row = Map<String, dynamic>.from(item['req'] as Map);
    if (row['receiver_id']?.toString() == _me) {
      _incoming.insert(0, item);
    } else {
      _outgoing.insert(0, item);
    }
    setState(() {});
  }

  // ========= إرسال طلب صداقة من نتائج البحث/الاقتراحات =========
  Future<bool> _sendRequest(String receiverId) async {
    final me = _me;
    if (me == null || receiverId.isEmpty || receiverId == me) return false;
    try {
      // لو يوجد pending بأي اتجاه لا نُكرر
      final exists = await _sb
          .from('friend_requests')
          .select('id')
          .or('and(sender_id.eq.$me,receiver_id.eq.$receiverId,status.eq.pending),and(sender_id.eq.$receiverId,receiver_id.eq.$me,status.eq.pending)')
          .limit(1);

      if (exists is List && exists.isNotEmpty) {
        _relCache[receiverId] = _Rel.pendingOutgoing;
        setState(() {});
        await _loadPending();
        return true;
      }

      await _sb.from('friend_requests').insert({
        'sender_id': me,
        'receiver_id': receiverId,
        'status': 'pending',
        'created_at': DateTime.now().toUtc().toIso8601String(),
      });

      _relCache[receiverId] = _Rel.pendingOutgoing;
      setState(() {});
      await _loadPending(); // ← حدّث الصفحة والعدادات
      return true;
    } catch (_) {
      return false;
    }
  }

  // ===================== منطق الصداقة (جديد) =====================

  String _otherFromRow(Map<String, dynamic> row) {
    final sid = (row['sender_id'] ?? '').toString();
    final rid = (row['receiver_id'] ?? '').toString();
    return (rid == _me) ? sid : rid;
  }

  Future<void> _ensureFriendship(String a, String b) async {
    // ترتيب قياسي لضمان فهرس/قيد فريد موحّد
    final u1 = (a.compareTo(b) <= 0) ? a : b;
    final u2 = (a.compareTo(b) <= 0) ? b : a;

    // upsert مع onConflict على (user_a,user_b) لمنع التكرار
    await _sb
        .from('friends')
        .upsert(
          {'user_a': u1, 'user_b': u2, 'created_at': DateTime.now().toUtc().toIso8601String()},
          onConflict: 'user_a,user_b',
          ignoreDuplicates: true,
        )
        .select('user_a'); // لإجبار التنفيذ والانتظار
  }

  Future<void> _cleanupPendingBetween(String a, String b) async {
    // نحذف أي pending بين الطرفين بأي اتجاه حتى لا تبقى معلّقة
    await _sb
        .from('friend_requests')
        .delete()
        .or('and(sender_id.eq.$a,receiver_id.eq.$b,status.eq.pending),and(sender_id.eq.$b,receiver_id.eq.$a,status.eq.pending)');
  }

  // ===================== أفعال الطلبات (متفائلة + قبول صحيح) =====================
  Future<void> _accept(Map<String, dynamic> row) async {
    final removed = _removeLocallyByRow(row);
    setState(() {});
    try {
      final me = _me;
      if (me == null) throw 'لا يوجد مستخدم حالياً';

      final otherId = _otherFromRow(row);

      // 1) أنشئ/ثبّت علاقة الصداقة
      await _ensureFriendship(me, otherId);

      // 2) حدّث حالة الطلب إلى accepted (مع محاولات fallback)
      final n = await _updateStatusFlexible(row: row, newStatus: 'accepted');
      if (n == 0) {
        // في بعض السياسات قد لا يُسمح بالتحديث — لا نعتبرها فشلًا طالما أنشأنا الصداقة.
        // لكن نحاول تنظيف أي pendings.
      }

      // 3) نظّف أي pending أخرى بين الطرفين
      await _cleanupPendingBetween(me, otherId);

      // 4) حدّث الكاش المحلي لعلاقات نتائج البحث
      _relCache[otherId] = _Rel.friend;

      await _loadPending();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم قبول الطلب وإضافة الصديق')));
    } catch (e) {
      if (removed != null) _insertBack(removed);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذّر القبول: $e')));
    }
  }

  Future<void> _reject(Map<String, dynamic> row) async {
    final removed = _removeLocallyByRow(row);
    setState(() {});
    try {
      // بعض الجداول تستخدم declined وأخرى rejected
      var n = await _updateStatusFlexible(
        row: row,
        newStatus: 'declined',
        allowDeleteFallback: true, // ← للسماح بالحذف إذا كانت سياسات RLS تمنع التحديث
      );
      if (n == 0) {
        n = await _updateStatusFlexible(
          row: row,
          newStatus: 'rejected',
          allowDeleteFallback: true, // ← نفس الشيء هنا
        );
      }
      if (n == 0) throw 'لم يُحدَّث/يُحذف أي سجل';
      await _loadPending();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم رفض الطلب')));
    } catch (e) {
      if (removed != null) _insertBack(removed);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذّر الرفض: $e')));
    }
  }

  Future<void> _cancel(Map<String, dynamic> row) async {
    final removed = _removeLocallyByRow(row);
    setState(() {});
    try {
      // نحدّث إلى canceled، وإن لم ينجح نحذف السجل المعلّق كحل أخير
      final n = await _updateStatusFlexible(
        row: row,
        newStatus: 'canceled',
        allowDeleteFallback: true,
      );
      if (n == 0) throw 'لم يُحدَّث/يُحذف أي سجل';
      await _loadPending();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم إلغاء الطلب')));
    } catch (e) {
      if (removed != null) _insertBack(removed);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذّر الإلغاء: $e')));
    }
  }

  // ===================== علاقات نتائج البحث =====================
  Future<void> _prefetchRelations(List<String> ids) async {
    final me = _me;
    if (me == null || ids.isEmpty) return;

    final targets = ids.where((id) => !_relCache.containsKey(id)).toList();
    if (targets.isEmpty) return;

    try {
      // أصدقائي
      final friendsRows = await _sb
          .from('friends')
          .select('user_a,user_b')
          .or('user_a.eq.$me,user_b.eq.$me');

      final myFriends = <String>{};
      for (final r in (friendsRows as List)) {
        final a = (r['user_a'] ?? '').toString();
        final b = (r['user_b'] ?? '').toString();
        if (a == me && b.isNotEmpty) myFriends.add(b);
        if (b == me && a.isNotEmpty) myFriends.add(a);
      }

      // الطلبات بيني وبينهم
      final quoted = targets.map((e) => '"$e"').join(',');
      final reqRows = await _sb
          .from('friend_requests')
          .select('sender_id,receiver_id,status')
          .or('sender_id.eq.$me,receiver_id.eq.$me')
          .filter('receiver_id', 'in', '($quoted)')
          .or('sender_id.eq.$me,receiver_id.in.($quoted)');

      for (final id in targets) {
        if (myFriends.contains(id)) {
          _relCache[id] = _Rel.friend;
          continue;
        }
        _Rel rel = _Rel.none;
        for (final r in (reqRows as List)) {
          final s = (r['sender_id'] ?? '').toString();
          final t = (r['receiver_id'] ?? '').toString();
          final st = (r['status'] ?? '').toString();
          if ((s == me && t == id) || (s == id && t == me)) {
            if (st == 'pending') {
              rel = (s == me) ? _Rel.pendingOutgoing : _Rel.pendingIncoming;
            }
          }
        }
        _relCache[id] = rel;
      }

      if (mounted) setState(() {});
    } catch (_) {}
  }

  Future<_Rel> _ensureRel(String otherId) async {
    if (_relCache.containsKey(otherId)) return _relCache[otherId]!;
    final rel = await _fetchRel(otherId);
    _relCache[otherId] = rel;
    return rel;
  }

  Future<_Rel> _fetchRel(String otherId) async {
    final me = _me;
    if (me == null || otherId.isEmpty) return _Rel.none;
    try {
      final fr = await _sb
          .from('friends')
          .select('user_a,user_b')
          .or('and(user_a.eq.$me,user_b.eq.$otherId),and(user_a.eq.$otherId,user_b.eq.$me)')
          .limit(1);
      if (fr is List && fr.isNotEmpty) return _Rel.friend;

      final req = await _sb
          .from('friend_requests')
          .select('sender_id,receiver_id,status')
          .or('and(sender_id.eq.$me,receiver_id.eq.$otherId,status.eq.pending),and(sender_id.eq.$otherId,receiver_id.eq.$me,status.eq.pending)')
          .limit(1);
      if (req is List && req.isNotEmpty) {
        final s = (req.first['sender_id'] ?? '').toString();
        return s == me ? _Rel.pendingOutgoing : _Rel.pendingIncoming;
      }
      return _Rel.none;
    } catch (_) {
      return _Rel.none;
    }
  }

  void _refreshVisibleRelations() {
    for (final p in _searchResults) {
      final id = (p['id'] ?? '').toString();
      _relCache.remove(id);
    }
    setState(() {});
  }

  // ===================== اقتراحات =====================
  Future<void> _buildSuggestions({bool reset = false}) async {
    final me = _me;
    if (me == null) return;

    if (reset) {
      _suggestPage = 0;
      _suggestSeed = DateTime.now().millisecondsSinceEpoch;
      _suggestedAll = [];
      _suggestedPage = [];
    }

    setState(() => _loadingSuggestions = true);

    try {
      final excludes = <String>{me};

      final pairs = await _sb
          .from('friends')
          .select('user_a,user_b')
          .or('user_a.eq.$me,user_b.eq.$me');
      final myFriends = <String>{};
      for (final r in (pairs as List)) {
        final a = r['user_a']?.toString();
        final b = r['user_b']?.toString();
        if (a == null || b == null) continue;
        final other = (a == me) ? b : a;
        if (other != null) myFriends.add(other);
      }
      excludes.addAll(myFriends);

      final rel = await _sb
          .from('friend_requests')
          .select('sender_id,receiver_id,status')
          .or('sender_id.eq.$me,receiver_id.eq.$me');
      for (final r in (rel as List)) {
        final s = (r['sender_id'] ?? '').toString();
        final t = (r['receiver_id'] ?? '').toString();
        final st = (r['status'] ?? '').toString();
        // ✅ استبعد فقط pending & accepted
        if (st == 'pending' || st == 'accepted') {
          if (s.isNotEmpty) excludes.add(s);
          if (t.isNotEmpty) excludes.add(t);
        }
      }

      final fof = await _collectFoF(me, myFriends, excludes);

      final recentRows = await _sb
          .from('profiles')
          .select('id,name,avatar_url,created_at')
          .order('created_at', ascending: false)
          .limit(80);
      final recent = _mapProfiles(recentRows).where((e) => !excludes.contains(e.id)).toList();

      final rndOffset = Random(_suggestSeed).nextInt(200);
      final othersRows = await _sb
          .from('profiles')
          .select('id,name,avatar_url,created_at')
          .order('created_at', ascending: true)
          .range(rndOffset, rndOffset + 79);
      final others = _mapProfiles(othersRows).where((e) => !excludes.contains(e.id)).toList();

      final all = <String, _FriendSuggestion>{};
      for (final x in [...fof, ...recent, ...others]) {
        if (x.id == me) continue;
        all[x.id] = all[x.id] ?? x;
      }
      final list = all.values.toList();
      list.shuffle(Random(_suggestSeed));

      _suggestedAll = list;
      _applySuggestionsPage();
    } catch (_) {}

    if (!mounted) return;
    setState(() => _loadingSuggestions = false);
  }

  List<_FriendSuggestion> _mapProfiles(dynamic rows) {
    final list = <_FriendSuggestion>[];
    if (rows is! List) return list;
    for (final r in rows) {
      final m = (r as Map).cast<String, dynamic>();
      final name = (m['name'] as String?)?.trim();
      list.add(_FriendSuggestion(
        id: (m['id'] ?? '').toString(),
        name: (name != null && name.isNotEmpty) ? name : 'مستخدم',
        avatarUrl: m['avatar_url'] as String?,
        mutualCount: 0,
      ));
    }
    return list;
  }

  Future<List<_FriendSuggestion>> _collectFoF(
    String me,
    Set<String> myFriends,
    Set<String> excludes,
  ) async {
    final out = <_FriendSuggestion>[];
    if (myFriends.isEmpty) return out;

    final quoted = myFriends.map((e) => '"$e"').join(',');
    final fofPairs = await _sb
        .from('friends')
        .select('user_a,user_b')
        .or('user_a.in.($quoted),user_b.in.($quoted)');

    final mutualsCount = <String, int>{};
    for (final r in (fofPairs as List)) {
      final a = r['user_a']?.toString();
      final b = r['user_b']?.toString();
      if (a == null || b == null) continue;

      void bump(String? f, String? other) {
        if (f == null || other == null) return;
        if (other == me) return;
        if (myFriends.contains(other)) return;
        mutualsCount[other] = (mutualsCount[other] ?? 0) + 1;
      }

      if (myFriends.contains(a)) bump(a, b);
      if (myFriends.contains(b)) bump(b, a);
    }

    if (mutualsCount.isEmpty) return out;

    final candidates = mutualsCount.keys.where((id) => !excludes.contains(id)).toList();
    if (candidates.isEmpty) return out;

    final quotedC = candidates.map((e) => '"$e"').join(',');
    final rows = await _sb
        .from('profiles')
        .select('id,name,avatar_url')
        .filter('id', 'in', '($quotedC)');

    final map = <String, Map<String, dynamic>>{};
    for (final r in (rows as List)) {
      final m = (r as Map).cast<String, dynamic>();
      map[m['id'] as String] = m;
    }

    for (final id in candidates) {
      final p = map[id];
      if (p == null) continue;
      final name = (p['name'] as String?)?.trim();
      out.add(_FriendSuggestion(
        id: id,
        name: (name != null && name.isNotEmpty) ? name : 'مستخدم',
        avatarUrl: p['avatar_url'] as String?,
        mutualCount: (mutualsCount[id] ?? 0),
      ));
    }

    out.sort((a, b) => b.mutualCount.compareTo(a.mutualCount));
    final rnd = Random(_suggestSeed);
    for (int i = 0; i < min(10, out.length); i++) {
      final j = rnd.nextInt(out.length);
      final tmp = out[i];
      out[i] = out[j];
      out[j] = tmp;
    }
    return out;
  }

  void _applySuggestionsPage() {
    final start = _suggestPage * _suggestPageSize;
    final end = min(start + _suggestPageSize, _suggestedAll.length);
    _suggestedPage = (start < end) ? _suggestedAll.sublist(start, end) : [];
    setState(() {});
  }

  Future<void> _nextSuggestionsPage() async {
    _suggestPage++;
    if (_suggestPage * _suggestPageSize >= _suggestedAll.length) {
      await _buildSuggestions(reset: true);
    } else {
      _applySuggestionsPage();
    }
  }

  // ===================== UI =====================
  @override
  Widget build(BuildContext context) {
    final pendingIncoming = _incomingCount;

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          title: Row(
            children: [
              const Text('طلبات الصداقة'),
              const SizedBox(width: 8),
              if (pendingIncoming > 0)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: Colors.red,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '$pendingIncoming',
                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                  ),
                ),
            ],
          ),
        ),
        body: RefreshIndicator(
          onRefresh: _refreshAll, // ← سحب للتحديث
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(), // يتيح السحب حتى لو القائمة قصيرة
            padding: const EdgeInsets.all(16),
            children: [
              // ===== بحث =====
              Row(
                children: [
                  ElevatedButton(
                    onPressed: _loadingSearch ? null : _search,
                    child: _loadingSearch
                        ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Text('بحث'),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _searchCtrl,
                      decoration: InputDecoration(
                        hintText: 'ابحث عن مستخدم بالاسم',
                        border: const OutlineInputBorder(),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        suffixIcon: (_searchCtrl.text.isEmpty && _searchResults.isEmpty)
                            ? null
                            : IconButton(
                                tooltip: 'إلغاء البحث',
                                onPressed: _cancelSearch,
                                icon: const Icon(Icons.close),
                              ),
                      ),
                      onChanged: (_) => setState(() {}), // لتحديث زر الإلغاء
                      onSubmitted: (_) => _search(),
                    ),
                  ),
                ],
              ),

              if (_searchResults.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text('نتائج البحث', style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 8),
                ..._searchResults.map((p) {
                  final pid = (p['id'] as String?) ?? '';
                  final name = (p['name'] as String?)?.trim().isNotEmpty == true ? p['name'] as String : 'مستخدم';
                  final avatar = p['avatar_url'] as String?;

                  return Card(
                    child: ListTile(
                      leading: UserLink(
                        userId: pid,
                        avatarUrl: avatar,
                        name: name,
                        showName: false,
                        dense: true,
                      ),
                      title: GestureDetector(
                        onTap: () => openProfile(context, pid),
                        child: Text(name),
                      ),
                      onTap: () => openProfile(context, pid),
                      trailing: FutureBuilder<_Rel>(
                        future: _ensureRel(pid),
                        builder: (ctx, snap) {
                          final rel = snap.data;
                          if (rel == _Rel.friend) {
                            return _statusPill(context, 'صديقك');
                          } else if (rel == _Rel.pendingOutgoing) {
                            return _statusPill(context, 'بانتظار القبول');
                          } else if (rel == _Rel.pendingIncoming) {
                            return _statusPill(context, 'لديك طلب وارد');
                          }
                          return TextButton(
                            onPressed: () async {
                              final ok = await _sendRequest(pid);
                              if (!mounted) return;
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text(ok ? 'أُرسل الطلب إلى $name' : 'تعذّر إرسال الطلب')),
                              );
                            },
                            child: const Text('إضافة صديق'),
                          );
                        },
                      ),
                    ),
                  );
                }),
              ],

              const SizedBox(height: 16),

              // ===== أزرار التبديل =====
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => setState(() => _activeTab = _ReqTab.incoming),
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        side: BorderSide(
                          color: _activeTab == _ReqTab.incoming
                              ? Theme.of(context).colorScheme.primary
                              : Theme.of(context).dividerColor,
                        ),
                        backgroundColor: _activeTab == _ReqTab.incoming
                            ? Theme.of(context).colorScheme.primary.withOpacity(0.08)
                            : null,
                      ),
                      child: const Text('الطلبات'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => setState(() => _activeTab = _ReqTab.outgoing),
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        side: BorderSide(
                          color: _activeTab == _ReqTab.outgoing
                              ? Theme.of(context).colorScheme.primary
                              : Theme.of(context).dividerColor,
                        ),
                        backgroundColor: _activeTab == _ReqTab.outgoing
                            ? Theme.of(context).colorScheme.primary.withOpacity(0.08)
                            : null,
                      ),
                      child: const Text('الطلبات المعلّقة'),
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 12),

              // ===== قائمة حسب التبويب =====
              if (_loadingPending)
                const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator()))
              else
                ..._buildRequestsList(context),

              const SizedBox(height: 20),
              Text('الحسابات المقترّحة', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 8),

              if (_loadingSuggestions)
                const Center(child: Padding(padding: EdgeInsets.all(16), child: CircularProgressIndicator()))
              else if (_suggestedPage.isEmpty)
                Text('لا توجد اقتراحات الآن', style: Theme.of(context).textTheme.bodySmall)
              else ...[
                _horizontalPeople(
                  context: context,
                  people: _suggestedPage,
                  onAdd: (id) async {
                    final ok = await _sendRequest(id);
                    if (!mounted) return;
                    if (ok) {
                      setState(() => _suggestedPage.removeWhere((e) => e.id == id));
                      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('أُرسل طلب صداقة')));
                    } else {
                      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تعذّر إرسال الطلب')));
                    }
                  },
                  onOpen: (id) => openProfile(context, id),
                ),
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: _nextSuggestionsPage,
                    child: const Text('المزيد من الأشخاص'),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _statusPill(BuildContext context, String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(999),
        color: Theme.of(context).colorScheme.surfaceVariant,
      ),
      child: Text(text, style: const TextStyle(fontWeight: FontWeight.w600)),
    );
  }

  List<Widget> _buildRequestsList(BuildContext context) {
    final list = _activeTab == _ReqTab.incoming ? _incoming : _outgoing;

    if (list.isEmpty) {
      return [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surfaceVariant,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Text(
            _activeTab == _ReqTab.incoming ? 'لا توجد طلبات واردة' : 'لا توجد طلبات معلّقة',
          ),
        ),
      ];
    }

    return list.map((it) {
      final row = Map<String, dynamic>.from(it['req'] as Map);
      final other = it['other'] as Map<String, dynamic>?;

      final otherId = (() {
        final sid = (row['sender_id'] ?? '').toString();
        final rid = (row['receiver_id'] ?? '').toString();
        return (rid == _me) ? sid : rid;
      })();

      final otherName =
          (other?['name'] as String?)?.trim().isNotEmpty == true ? other!['name'] as String : 'مستخدم';
      final avatar = other?['avatar_url'] as String?;
      final isIncoming = (row['receiver_id']?.toString() == _me);

      return Card(
        child: ListTile(
          leading: UserLink(
            userId: otherId,
            avatarUrl: avatar,
            name: otherName,
            showName: false,
            dense: true,
          ),
          title: GestureDetector(
            onTap: () => openProfile(context, otherId),
            child: Text(otherName),
          ),
          onTap: () => openProfile(context, otherId),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (isIncoming) ...[
                IconButton(
                  tooltip: 'قبول',
                  onPressed: () => _accept(row),
                  icon: const Icon(Icons.check_circle_outline),
                ),
                IconButton(
                  tooltip: 'رفض',
                  onPressed: () => _reject(row),
                  icon: const Icon(Icons.cancel_outlined),
                ),
              ] else ...[
                IconButton(
                  tooltip: 'إلغاء الطلب',
                  onPressed: () => _cancel(row),
                  icon: const Icon(Icons.cancel, color: Colors.orange),
                ),
              ],
            ],
          ),
        ),
      );
    }).toList();
  }

  // ===== ويدجت أفقية للاقتراحات =====
  Widget _horizontalPeople({
    required BuildContext context,
    required List<_FriendSuggestion> people,
    required Future<void> Function(String id) onAdd,
    required void Function(String id) onOpen,
  }) {
    return SizedBox(
      height: 120,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: people.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (_, i) {
          final p = people[i];
          return Container(
            width: 220,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Theme.of(context).dividerColor),
            ),
            child: Row(
              children: [
                CircleAvatar(
                  radius: 26,
                  backgroundImage: (p.avatarUrl?.isNotEmpty ?? false) ? NetworkImage(p.avatarUrl!) : null,
                  child: (p.avatarUrl?.isEmpty ?? true) ? const Icon(Icons.person) : null,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: InkWell(
                    onTap: () => onOpen(p.id),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
                        const SizedBox(height: 4),
                        Text('${p.mutualCount} صديق مشترك', style: Theme.of(context).textTheme.bodySmall),
                        const Spacer(),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: ElevatedButton(
                            onPressed: () => onAdd(p.id),
                            child: const Text('إضافة'),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

// ===== نموذج محلي للاقتراح =====
class _FriendSuggestion {
  final String id;
  final String name;
  final String? avatarUrl;
  final int mutualCount;
  _FriendSuggestion({
    required this.id,
    required this.name,
    required this.avatarUrl,
    required this.mutualCount,
  });
}
