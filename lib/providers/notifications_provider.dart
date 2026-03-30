// lib/providers/notifications_provider.dart
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// نموذج مبسّط للإشعار جاهز للعرض (يتضمن اسم وصورة صاحب الإشعار)
class NotificationItem {
  final int id; // bigint
  final String type; // action: like/comment/mention/message/friend_request/friend_accept/share/save/...
  final String? actorId; // uuid
  final DateTime createdAt;
  final DateTime? readAt;

  /// حقل JSON إضافي يحمل تفاصيل مثل post_id/thread_id/… (يأتي من عمود extra)
  final Map<String, dynamic>? extra;

  /// معلومات العرض
  final String actorName;        // اسم صاحب الإشعار (افتراضي: "مستخدم")
  final String? actorAvatarUrl;  // صورة صاحب الإشعار (قد تكون null)

  NotificationItem({
    required this.id,
    required this.type,
    required this.createdAt,
    required this.actorName,
    this.actorId,
    this.readAt,
    this.extra,
    this.actorAvatarUrl,
  });

  bool get isUnread => readAt == null;

  NotificationItem copyWith({
    String? actorName,
    String? actorAvatarUrl,
    DateTime? readAt,
    Map<String, dynamic>? extra,
  }) {
    return NotificationItem(
      id: id,
      type: type,
      actorId: actorId,
      createdAt: createdAt,
      readAt: readAt ?? this.readAt,
      extra: extra ?? this.extra,
      actorName: actorName ?? this.actorName,
      actorAvatarUrl: actorAvatarUrl ?? this.actorAvatarUrl,
    );
  }

  // ====== دعم التحويل للكاش ======
  Map<String, dynamic> toMap() => {
        'id': id,
        'type': type,
        'actorId': actorId,
        'createdAt': createdAt.toIso8601String(),
        'readAt': readAt?.toIso8601String(),
        'extra': extra,
        'actorName': actorName,
        'actorAvatarUrl': actorAvatarUrl,
      };

  factory NotificationItem.fromMap(Map<String, dynamic> m) {
    return NotificationItem(
      id: (m['id'] is int) ? m['id'] as int : int.tryParse('${m['id']}') ?? 0,
      type: (m['type'] ?? '').toString(),
      actorId: (m['actorId']?.toString().trim().isEmpty ?? true)
          ? null
          : m['actorId'].toString(),
      createdAt: DateTime.tryParse('${m['createdAt']}') ?? DateTime.now(),
      readAt:
          (m['readAt'] == null) ? null : DateTime.tryParse('${m['readAt']}'),
      extra: (m['extra'] is Map)
          ? Map<String, dynamic>.from(m['extra'])
          : (m['extra'] is String)
              ? (() {
                  try {
                    final d = jsonDecode(m['extra']);
                    return (d is Map) ? Map<String, dynamic>.from(d) : null;
                  } catch (_) {
                    return null;
                  }
                })()
              : null,
      actorName: (m['actorName'] ?? 'مستخدم').toString(),
      actorAvatarUrl: (m['actorAvatarUrl']?.toString().trim().isEmpty ?? true)
          ? null
          : m['actorAvatarUrl'].toString(),
    );
  }
}

class NotificationsProvider extends ChangeNotifier {
  final _sb = Supabase.instance.client;

  // مفاتيح الكاش المحلي
  static const _kNotifCache = 'cache.notifications.v1';
  static const _kUnreadCache = 'cache.notifications.unread.v1';

  // حالة عامة
  bool _loading = false;
  String? _errorMessage;

  bool get loading => _loading;
  String? get errorMessage => _errorMessage;

  // للتوافق مع الشاشات القديمة التي تستخدم p.error
  String? get error => _errorMessage;

  // قائمة الإشعارات
  final List<NotificationItem> _items = [];
  List<NotificationItem> get items => List.unmodifiable(_items);

  // عدّاد غير المقروء محليًا
  int get unreadCount => _items.where((e) => e.isUnread).length;
  bool get hasUnread => unreadCount > 0;

  // عدّاد غير المقروء من الخادم
  int _unreadServerCount = 0;
  int get unreadServerCount => _unreadServerCount;

  // ترقيم (صفحات)
  bool _hasMoreOlder = true;
  bool _hasMoreNewer = false;
  bool get hasMoreOlder => _hasMoreOlder;
  bool get hasMoreNewer => _hasMoreNewer;

  // حارسات تحميل
  bool _loadingGuard = false;
  bool _loadingGuardNewer = false;
  bool _loadingGuardOlder = false;

  // Realtime
  RealtimeChannel? _chan;       // notifications table
  RealtimeChannel? _uiEventsCh; // اختياري
  bool _subscribed = false;
  bool get isSubscribed => _subscribed;

  // بثّ Heads-up داخل التطبيق
  final StreamController<NotificationItem> _inAppCtrl =
      StreamController<NotificationItem>.broadcast();
  Stream<NotificationItem> get onInApp => _inAppCtrl.stream;

  // كاش بروفايل الممثل
  final Map<String, Map<String, String?>> _profileCache = {};

  // ---------------- أدوات مساعدة: مهلة + كاش ----------------
  Future<T> _withTimeout<T>(Future<T> future,
      {Duration timeout = const Duration(seconds: 3)}) {
    return future.timeout(timeout);
  }

  Future<void> _saveNotifCache(List<NotificationItem> list) async {
    try {
      final sp = await SharedPreferences.getInstance();
      final enc = jsonEncode(list.map((e) => e.toMap()).toList());
      await sp.setString(_kNotifCache, enc);
    } catch (_) {}
  }

  Future<List<NotificationItem>> _loadNotifCache() async {
    try {
      final sp = await SharedPreferences.getInstance();
      final txt = sp.getString(_kNotifCache);
      if (txt == null || txt.isEmpty) return [];
      final arr = jsonDecode(txt);
      if (arr is List) {
        return arr
            .whereType<Map>()
            .map((e) => NotificationItem.fromMap(Map<String, dynamic>.from(e)))
            .toList();
      }
    } catch (_) {}
    return [];
  }

  Future<void> _saveUnreadCache(int count) async {
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setInt(_kUnreadCache, count);
    } catch (_) {}
  }

  Future<int?> _loadUnreadCache() async {
    try {
      final sp = await SharedPreferences.getInstance();
      return sp.getInt(_kUnreadCache);
    } catch (_) {
      return null;
    }
  }

  void _sortDescByCreated() {
    _items.sort((a, b) => b.createdAt.compareTo(a.createdAt));
  }

  // ---------------- Bootstrap / Auth ----------------

  /// استدعِها بعد تسجيل الدخول أو عند تشغيل التطبيق
  Future<void> init() async {
    final uid = _sb.auth.currentUser?.id;
    if (uid == null) return;
    await loadLatest();
    await refreshUnreadCount();
    await startRealtime();
  }

  Future<void> bootstrap() => init();

  /// تشغيل قنوات Realtime بأمان (لن يكرّر الاشتراك)
  Future<void> startRealtime() async {
    final uid = _sb.auth.currentUser?.id;
    if (uid == null || _subscribed) return;
    _subscribe(uid);
    _subscribeUiEvents(); // اختياري
    _subscribed = true;
  }

  /// إيقاف Realtime
  Future<void> stopRealtime() => disposeRealtime();

  /// تنظيف
  void clear() {
    _items.clear();
    _errorMessage = null;
    _loading = false;
    _hasMoreOlder = true;
    _hasMoreNewer = false;
    notifyListeners();
  }

  Future<void> disposeRealtime() async {
    try {
      if (_chan != null) {
        await _sb.removeChannel(_chan!);
        _chan = null;
      }
    } catch (_) {}
    try {
      if (_uiEventsCh != null) {
        await _sb.removeChannel(_uiEventsCh!);
        _uiEventsCh = null;
      }
    } catch (_) {}
    _subscribed = false;
  }

  @override
  void dispose() {
    disposeRealtime();
    _inAppCtrl.close();
    super.dispose();
  }

  // ---------------- تحميل أساسي ----------------

  /// تحميل أحدث 50 إشعارًا للمستخدم الحالي (أوفلاين-جاهز)
  Future<void> loadLatest() async {
    final uid = _sb.auth.currentUser?.id;
    if (uid == null || _loadingGuard) return;

    _loadingGuard = true;
    _loading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final res = await _withTimeout(
        _sb
            .from('notifications')
            .select(
                'id, action, to_type, to_id, extra, actor, created_at, read_at')
            .eq('to_user', uid)
            .order('created_at', ascending: false)
            .limit(50),
      );

      final list = List<Map<String, dynamic>>.from(res as List);
      final initial = list.map(_mapRowToItem).toList();

      // تحميل ملفات تعريف الممثلين (batch)
      final ids = {
        for (final n in initial)
          if (n.actorId != null && n.actorId!.isNotEmpty) n.actorId!
      };
      if (ids.isNotEmpty) {
        await _ensureProfilesLoaded(ids);
      }

      // إثراء الأسماء/الصور
      final enriched = initial.map(_enrichFromProfileCache).toList();

      _items
        ..clear()
        ..addAll(enriched);

      // قصّ الحجم لمنع التضخم
      if (_items.length > 400) {
        _items.removeRange(400, _items.length);
      }

      _sortDescByCreated();
      _loading = false;
      _loadingGuard = false;

      // وجود المزيد أقدم؟
      _hasMoreOlder = list.length >= 50;
      _hasMoreNewer = false;

      notifyListeners();

      // خزّن الكاش
      unawaited(_saveNotifCache(_items));
    } catch (e) {
      // فشل الشبكة: نحمّل من الكاش بدلًا من إظهار خطأ
      _loading = false;
      _loadingGuard = false;

      final cached = await _loadNotifCache();
      if (cached.isNotEmpty) {
        _items
          ..clear()
          ..addAll(cached);
        _sortDescByCreated();
        _hasMoreOlder = false; // لا نعرف، لكن نتجنّب تحميل أقدم فورًا
        _hasMoreNewer = false;
        notifyListeners();
      } else {
        _errorMessage = e.toString();
        notifyListeners();
        debugPrint('notifications load error: $e');
      }
    }
  }

  Future<void> refresh() async {
    await loadLatest();
    await refreshUnreadCount();
  }

  // ---------------- ترقيم (صفحات) ----------------

  /// تحميل أقدم من أقدم عنصر لدينا
  Future<void> fetchOlder({int limit = 20}) async {
    final uid = _sb.auth.currentUser?.id;
    if (uid == null || _loadingGuardOlder || !_hasMoreOlder) return;

    _loadingGuardOlder = true;
    try {
      final oldest = _items.isNotEmpty ? _items.last.createdAt : null;

      var qb = _sb
          .from('notifications')
          .select(
              'id, action, to_type, to_id, extra, actor, created_at, read_at')
          .eq('to_user', uid);

      if (oldest != null) {
        qb = qb.lt('created_at', oldest.toIso8601String());
      }

      final res = await _withTimeout(
        qb.order('created_at', ascending: false).limit(limit),
      );

      final rows = List<Map<String, dynamic>>.from(res as List);
      if (rows.isEmpty) {
        _hasMoreOlder = false;
        return;
      }

      final mapped = rows.map(_mapRowToItem).toList();

      final ids = {
        for (final n in mapped)
          if (n.actorId != null && n.actorId!.isNotEmpty) n.actorId!
      };
      if (ids.isNotEmpty) await _ensureProfilesLoaded(ids);

      final enr = mapped.map(_enrichFromProfileCache).toList();

      _items.addAll(enr);
      if (_items.length > 400) {
        _items.removeRange(400, _items.length);
      }
      _sortDescByCreated();

      _hasMoreOlder = rows.length >= limit;
      notifyListeners();

      unawaited(_saveNotifCache(_items));
    } catch (e) {
      debugPrint('fetchOlder error: $e');
      // لا شيء: نترك الحالة كما هي
    } finally {
      _loadingGuardOlder = false;
    }
  }

  /// تحميل أحدث من أحدث عنصر لدينا
  Future<void> fetchNewer({int limit = 20}) async {
    final uid = _sb.auth.currentUser?.id;
    if (uid == null || _loadingGuardNewer) return;

    _loadingGuardNewer = true;
    try {
      final newest = _items.isNotEmpty ? _items.first.createdAt : null;

      var qb = _sb
          .from('notifications')
          .select(
              'id, action, to_type, to_id, extra, actor, created_at, read_at')
          .eq('to_user', uid);

      if (newest != null) {
        qb = qb.gt('created_at', newest.toIso8601String());
      }

      final res = await _withTimeout(
        qb.order('created_at', ascending: true).limit(limit),
      );

      final rowsAsc = List<Map<String, dynamic>>.from(res as List);

      if (rowsAsc.isEmpty) {
        _hasMoreNewer = false;
        return;
      }

      final rows =
          rowsAsc.reversed.map((e) => Map<String, dynamic>.from(e)).toList();

      final mapped = rows.map(_mapRowToItem).toList();
      final ids = {
        for (final n in mapped)
          if (n.actorId != null && n.actorId!.isNotEmpty) n.actorId!
      };
      if (ids.isNotEmpty) await _ensureProfilesLoaded(ids);

      final enr = mapped.map(_enrichFromProfileCache).toList();

      _items.insertAll(0, enr);
      if (_items.length > 400) {
        _items.removeRange(400, _items.length);
      }
      _sortDescByCreated();

      _hasMoreNewer = rows.length >= limit;
      notifyListeners();

      unawaited(_saveNotifCache(_items));
    } catch (e) {
      debugPrint('fetchNewer error: $e');
    } finally {
      _loadingGuardNewer = false;
    }
  }

  // ---------------- عدّاد غير المقروء من الخادم ----------------

  Future<int> refreshUnreadCount() async {
    final uid = _sb.auth.currentUser?.id;
    if (uid == null) {
      _unreadServerCount = 0;
      notifyListeners();
      return 0;
    }
    try {
      final res = await _withTimeout(
        _sb
            .from('notifications')
            .select('id')
            .eq('to_user', uid)
            .filter('read_at', 'is', null),
      );

      _unreadServerCount = (res as List).length;
      notifyListeners();
      unawaited(_saveUnreadCache(_unreadServerCount));
      return _unreadServerCount;
    } catch (e) {
      debugPrint('refreshUnreadCount error: $e');
      final cached = await _loadUnreadCache();
      if (cached != null) {
        _unreadServerCount = cached;
        notifyListeners();
      }
      return _unreadServerCount;
    }
  }

  // ---------------- تعليم كمقروء/غير مقروء ----------------

  Future<void> markAllRead() async {
    final uid = _sb.auth.currentUser?.id;
    if (uid == null) return;
    try {
      final nowIso = DateTime.now().toIso8601String();
      await _withTimeout(_sb
          .from('notifications')
          .update({'read_at': nowIso}).eq('to_user', uid));
      final now = DateTime.tryParse(nowIso);
      bool changed = false;
      for (var i = 0; i < _items.length; i++) {
        if (_items[i].readAt == null) {
          _items[i] = _items[i].copyWith(readAt: now);
          changed = true;
        }
      }
      if (changed) {
        await refreshUnreadCount();
        notifyListeners();
        unawaited(_saveNotifCache(_items));
      }
    } catch (e) {
      debugPrint('markAllRead error: $e');
    }
  }

  Future<void> markRead(int id) async {
    try {
      final nowIso = DateTime.now().toIso8601String();
      await _withTimeout(
          _sb.from('notifications').update({'read_at': nowIso}).eq('id', id));
      final idx = _items.indexWhere((e) => e.id == id);
      if (idx != -1) {
        _items[idx] = _items[idx].copyWith(readAt: DateTime.tryParse(nowIso));
        await refreshUnreadCount();
        notifyListeners();
        unawaited(_saveNotifCache(_items));
      }
    } catch (e) {
      debugPrint('markRead error: $e');
    }
  }

  Future<void> markReadBulk(Iterable<int> ids) async {
    if (ids.isEmpty) return;
    try {
      final nowIso = DateTime.now().toIso8601String();
      await _withTimeout(_sb
          .from('notifications')
          .update({'read_at': nowIso}).inFilter('id', ids.toList()));
      final now = DateTime.tryParse(nowIso);
      bool changed = false;
      for (var id in ids) {
        final idx = _items.indexWhere((e) => e.id == id);
        if (idx != -1) {
          _items[idx] = _items[idx].copyWith(readAt: now);
          changed = true;
        }
      }
      if (changed) {
        await refreshUnreadCount();
        notifyListeners();
        unawaited(_saveNotifCache(_items));
      }
    } catch (e) {
      debugPrint('markReadBulk error: $e');
    }
  }

  Future<void> markAsUnread(int id) async {
    try {
      await _withTimeout(
          _sb.from('notifications').update({'read_at': null}).eq('id', id));
      final idx = _items.indexWhere((e) => e.id == id);
      if (idx != -1) {
        _items[idx] = _items[idx].copyWith(readAt: null);
        await refreshUnreadCount();
        notifyListeners();
        unawaited(_saveNotifCache(_items));
      }
    } catch (e) {
      debugPrint('markAsUnread error: $e');
    }
  }

  /// تمييز جميع إشعارات منشور معيّن كمقروءة
  Future<void> markThreadReadByPost(String postId) async {
    final uid = _sb.auth.currentUser?.id;
    if (uid == null) return;
    try {
      final nowIso = DateTime.now().toIso8601String();

      bool updated = false;
      // 1) استهداف JSONB (extra->>post_id)
      try {
        await _withTimeout(_sb
            .from('notifications')
            .update({'read_at': nowIso})
            .eq('to_user', uid)
            .filter('extra->>post_id', 'eq', postId));
        updated = true;
      } catch (_) {}

      // 2) استهداف أعمدة to_type/to_id (إن وُجدت)
      try {
        await _withTimeout(_sb
            .from('notifications')
            .update({'read_at': nowIso})
            .eq('to_user', uid)
            .eq('to_type', 'post')
            .eq('to_id', postId));
        updated = true;
      } catch (_) {}

      // 3) Fallback: contains على extra
      try {
        await _withTimeout(_sb
            .from('notifications')
            .update({'read_at': nowIso})
            .eq('to_user', uid)
            .contains('extra', {'post_id': postId}));
        updated = true;
      } catch (_) {}

      if (updated) {
        final when = DateTime.tryParse(nowIso);
        for (var i = 0; i < _items.length; i++) {
          final ex = _items[i].extra ?? const {};
          if (ex['post_id'] == postId ||
              (_items[i].extra?['_raw']?.toString().contains(postId) ?? false)) {
            _items[i] = _items[i].copyWith(readAt: when);
          }
        }
        await refreshUnreadCount();
        notifyListeners();
        unawaited(_saveNotifCache(_items));
      }
    } catch (e) {
      debugPrint('markThreadReadByPost error: $e');
    }
  }

  // ---------------- حذف / مسح ----------------

  Future<void> deleteNotification(int id) async {
    try {
      // لو عندك عمود deleted_at نجرّب soft-delete أولًا
      bool deleted = false;
      try {
        await _withTimeout(_sb
            .from('notifications')
            .update({'deleted_at': DateTime.now().toIso8601String()})
            .eq('id', id));
        deleted = true;
      } catch (_) {}
      if (!deleted) {
        await _withTimeout(
            _sb.from('notifications').delete().eq('id', id));
      }
      final idx = _items.indexWhere((e) => e.id == id);
      if (idx != -1) {
        _items.removeAt(idx);
        await refreshUnreadCount();
        notifyListeners();
        unawaited(_saveNotifCache(_items));
      }
    } catch (e) {
      debugPrint('deleteNotification error: $e');
    }
  }

  /// مسح كل الإشعارات (Soft إن توفّر، وإلا حذف فعلي)
  Future<void> clearAll({bool soft = true}) async {
    final uid = _sb.auth.currentUser?.id;
    if (uid == null) return;
    try {
      if (soft) {
        try {
          await _withTimeout(_sb
              .from('notifications')
              .update({'deleted_at': DateTime.now().toIso8601String()})
              .eq('to_user', uid));
        } catch (_) {
          await _withTimeout(
              _sb.from('notifications').delete().eq('to_user', uid));
        }
      } else {
        await _withTimeout(
            _sb.from('notifications').delete().eq('to_user', uid));
      }
      clear();
      await refreshUnreadCount();
      unawaited(_saveNotifCache(_items));
    } catch (e) {
      debugPrint('clearAll error: $e');
    }
  }

  // ---------------- Realtime ----------------

  void _subscribe(String uid) {
    // قناة جدول الإشعارات
    _chan = _sb.channel('public:notifications')
      // INSERT
      ..onPostgresChanges(
        event: PostgresChangeEvent.insert,
        schema: 'public',
        table: 'notifications',
        filter: PostgresChangeFilter(
          column: 'to_user', // ✅ العمود الصحيح للمستلم
          type: PostgresChangeFilterType.eq,
          value: uid,
        ),
        callback: (payload) async {
          try {
            final m = payload.newRecord;
            if (m == null) return;
            final item = _mapRowToItem(m);

            // إن وصل ممثل غير موجود في الكاش، نحاول جلبه سريعًا ثم نغني العنصر
            if ((item.actorId ?? '').isNotEmpty &&
                !_profileCache.containsKey(item.actorId)) {
              await _ensureProfilesLoaded({item.actorId!});
            }
            final enriched = _enrichFromProfileCache(item);

            _insertOrUpdate(enriched);
            await refreshUnreadCount();
            notifyListeners();

            // خزّن الكاش
            unawaited(_saveNotifCache(_items));

            // بثّ حدث داخل التطبيق لعرض Heads-up مباشرة
            try {
              _inAppCtrl.add(enriched);
            } catch (_) {}
          } catch (e) {
            debugPrint('realtime insert error: $e');
          }
        },
      )
      // UPDATE
      ..onPostgresChanges(
        event: PostgresChangeEvent.update,
        schema: 'public',
        table: 'notifications',
        filter: PostgresChangeFilter(
          column: 'to_user',
          type: PostgresChangeFilterType.eq,
          value: uid,
        ),
        callback: (payload) async {
          try {
            final m = payload.newRecord;
            if (m == null) return;
            final item = _mapRowToItem(m);
            final enriched = _enrichFromProfileCache(item);
            _insertOrUpdate(enriched);
            await refreshUnreadCount();
            notifyListeners();
            unawaited(_saveNotifCache(_items));
          } catch (e) {
            debugPrint('realtime update error: $e');
          }
        },
      )
      // DELETE
      ..onPostgresChanges(
        event: PostgresChangeEvent.delete,
        schema: 'public',
        table: 'notifications',
        filter: PostgresChangeFilter(
          column: 'to_user',
          type: PostgresChangeFilterType.eq,
          value: uid,
        ),
        callback: (payload) async {
          try {
            final old = payload.oldRecord;
            if (old == null) return;
            final id = (old['id'] is int)
                ? old['id'] as int
                : int.tryParse('${old['id']}') ?? -1;
            if (id != -1) {
              final idx = _items.indexWhere((e) => e.id == id);
              if (idx != -1) {
                _items.removeAt(idx);
                await refreshUnreadCount();
                notifyListeners();
                unawaited(_saveNotifCache(_items));
              }
            }
          } catch (e) {
            debugPrint('realtime delete error: $e');
          }
        },
      )
      ..subscribe();
  }

  // قناة واجهة عامة (اختياري)
  void _subscribeUiEvents() {
    try {
      _uiEventsCh = _sb.channel('ui_events')
        ..onBroadcast(
          event: 'friendship_changed',
          callback: (payload, [ref]) async {
            // مجرد تنشيط بسيط—يمكنك توسيعها لو أردت
            await refreshUnreadCount();
          },
        )
        ..subscribe();
    } catch (_) {
      // اختياري
    }
  }

  // ---------------- Helpers ----------------

  /// تحويل صف قاعدة البيانات إلى NotificationItem
  NotificationItem _mapRowToItem(Map<String, dynamic> m) {
    final id = (m['id'] is int) ? m['id'] as int : int.tryParse('${m['id']}') ?? 0;

    // السكيما الحالية تستخدم "action"، مع fallback إلى "type" لو موجودة
    final type = ((m['action'] ?? m['type']) ?? '').toString();

    // الممثل الحالي في العمود "actor" (uuid) — مع fallback لـ from_id إن وُجد
    final actorIdRaw = (m['actor'] ?? m['from_id']);
    final actorId = (actorIdRaw == null || '$actorIdRaw'.trim().isEmpty)
        ? null
        : '$actorIdRaw';

    final createdAt = DateTime.tryParse('${m['created_at']}') ?? DateTime.now();
    final readAt =
        (m['read_at'] != null) ? DateTime.tryParse('${m['read_at']}') : null;

    // JSON: العمود الحالي "extra" مع fallback لـ "data"
    Map<String, dynamic>? extra;
    final raw = (m['extra'] ?? m['data']);
    if (raw is Map) {
      extra = Map<String, dynamic>.from(raw as Map);
    } else if (raw is String) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          extra = Map<String, dynamic>.from(decoded);
        } else {
          extra = {'_raw': raw};
        }
      } catch (_) {
        extra = {'_raw': raw};
      }
    } else if (raw != null) {
      extra = {'_raw': raw.toString()};
    }

    final fallbackName = ((extra?['actor_name'] ?? '') as String).trim();
    final fallbackAvatar = (extra?['actor_avatar'] as String?);

    return NotificationItem(
      id: id,
      type: type,
      actorId: actorId,
      createdAt: createdAt,
      readAt: readAt,
      extra: extra,
      actorName: fallbackName.isNotEmpty ? fallbackName : 'مستخدم',
      actorAvatarUrl: fallbackAvatar,
    );
  }

  NotificationItem _enrichFromProfileCache(NotificationItem n) {
    if (n.actorId != null && _profileCache.containsKey(n.actorId)) {
      final p = _profileCache[n.actorId]!;
      final nameA = (p['name'] ?? '').toString().trim();
      final nameB = (p['full_name'] ?? '').toString().trim();
      final display =
          nameB.isNotEmpty ? nameB : (nameA.isNotEmpty ? nameA : n.actorName);
      final avatar = p['avatar_url'];
      return n.copyWith(
        actorName: display,
        actorAvatarUrl: avatar ?? n.actorAvatarUrl,
      );
    }
    return n;
  }

  Future<void> _ensureProfilesLoaded(Set<String> ids) async {
    if (ids.isEmpty) return;
    final missing = ids.where((id) => !_profileCache.containsKey(id)).toList();
    if (missing.isEmpty) return;
    try {
      final res = await _withTimeout(
        _sb
            .from('profiles')
            .select('id, name, full_name, avatar_url')
            .inFilter('id', missing),
      );
      for (final m in res) {
        _profileCache[m['id'] as String] = {
          'name': (m['name'] ?? '').toString(),
          'full_name': (m['full_name'] ?? '').toString(),
          'avatar_url': m['avatar_url'] as String?,
        };
      }
    } catch (e) {
      debugPrint('_ensureProfilesLoaded error: $e');
    }
  }

  void _insertOrUpdate(NotificationItem item) {
    final idx = _items.indexWhere((e) => e.id == item.id);
    if (idx != -1) {
      final old = _items[idx];
      final same =
          old.type == item.type &&
          old.actorId == item.actorId &&
          old.createdAt == item.createdAt &&
          old.readAt == item.readAt &&
          (old.extra?.toString() ?? '') == (item.extra?.toString() ?? '') &&
          old.actorName == item.actorName &&
          old.actorAvatarUrl == item.actorAvatarUrl;
      if (!same) {
        _items[idx] = item;
      }
    } else {
      _items.insert(0, item);
    }
    _sortDescByCreated();
  }
}
