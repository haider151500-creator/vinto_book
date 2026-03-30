// lib/providers/message_provider.dart
import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:postgrest/postgrest.dart'; // لالتقاط PostgrestException

/// 👈 حدّد هنا UID حساب الأدمن الحقيقي الموجود في auth.users (يُستخدم فقط عند الحاجة)
const String kAdminId = '6bcbffc6-d5f5-4a10-8e9a-534b8703eecf';

final _supa = Supabase.instance.client;

/// لتقليل مفاجآت "لا تظهر إلا بعد التحديث" عند تعطل Realtime على المشروع
/// سنفعّل polling خفيف كل عدة ثوانٍ (آمن ومفيد في بيئات التطوير).
const bool _kEnablePollingFallback = true;
const Duration _kPollEvery = Duration(seconds: 12);

/// ✅ كاش داخلي لمعرفة هل جدول messages يحتوي عمود private أم لا
bool? _colPrivateSupported; // null=غير معروف، true/false=محفوظ
bool get _supportsPrivateColumn => _colPrivateSupported != false;

/// ===== نماذج البيانات =====
class ChatMessage {
  final String id;
  final String threadId;
  final String senderId;

  final String? body;
  final String? attachmentUrl;

  final DateTime createdAt;
  final DateTime? sentAt;
  final DateTime? readAt;

  final String? topic;
  /// يتوافق مع عمود JSONB في قاعدة البيانات
  final Map<String, dynamic>? extension_;
  final Map<String, dynamic>? payload;
  final String? event;
  final bool? isPrivate;

  ChatMessage({
    required this.id,
    required this.threadId,
    required this.senderId,
    required this.body,
    required this.attachmentUrl,
    required this.createdAt,
    this.sentAt,
    this.readAt,
    this.topic,
    this.extension_,
    this.payload,
    this.event,
    this.isPrivate,
  });

  static DateTime _bestDate(Map<String, dynamic> m) {
    DateTime? tryParse(dynamic v) {
      if (v == null) return null;
      final s = v.toString();
      if (s.isEmpty || s == 'null') return null;
      return DateTime.tryParse(s);
    }

    return tryParse(m['created_at']) ??
        tryParse(m['sent_at']) ??
        DateTime.now().toUtc();
  }

  static Map<String, dynamic>? _mapOrNull(dynamic v) {
    if (v == null) return null;
    if (v is Map<String, dynamic>) return v;
    if (v is Map) return Map<String, dynamic>.from(v);
    return null;
  }

  factory ChatMessage.fromMap(Map<String, dynamic> m) {
    return ChatMessage(
      id: (m['id'] ?? '').toString(),
      threadId: (m['thread_id'] ?? '').toString(),
      senderId: (m['sender_id'] ?? '').toString(),
      body: m['body']?.toString(),
      attachmentUrl: m['attachment_url']?.toString(),
      createdAt: _bestDate(m),
      sentAt: DateTime.tryParse((m['sent_at'] ?? '').toString()),
      readAt: DateTime.tryParse((m['read_at'] ?? '').toString()),
      topic: m['topic']?.toString(),
      extension_: _mapOrNull(m['extension']),
      payload: _mapOrNull(m['payload']),
      event: m['event']?.toString(),
      isPrivate: m['private'] == null ? null : (m['private'] as bool?),
    );
  }

  ChatMessage copyWith({
    String? id,
    String? threadId,
    String? senderId,
    String? body,
    String? attachmentUrl,
    DateTime? createdAt,
    DateTime? sentAt,
    DateTime? readAt,
    String? topic,
    Map<String, dynamic>? extension_,
    Map<String, dynamic>? payload,
    String? event,
    bool? isPrivate,
  }) {
    return ChatMessage(
      id: id ?? this.id,
      threadId: threadId ?? this.threadId,
      senderId: senderId ?? this.senderId,
      body: body ?? this.body,
      attachmentUrl: attachmentUrl ?? this.attachmentUrl,
      createdAt: createdAt ?? this.createdAt,
      sentAt: sentAt ?? this.sentAt,
      readAt: readAt ?? this.readAt,
      topic: topic ?? this.topic,
      extension_: extension_ ?? this.extension_,
      payload: payload ?? this.payload,
      event: event ?? this.event,
      isPrivate: isPrivate ?? this.isPrivate,
    );
  }
}

class ThreadSummary {
  final String threadId;
  final int unreadCount;
  final String? lastText;
  final DateTime? lastAt;

  ThreadSummary({
    required this.threadId,
    required this.unreadCount,
    this.lastText,
    this.lastAt,
  });

  ThreadSummary copyWith({
    int? unreadCount,
    String? lastText,
    DateTime? lastAt,
  }) {
    return ThreadSummary(
      threadId: threadId,
      unreadCount: unreadCount ?? this.unreadCount,
      lastText: lastText ?? this.lastText,
      lastAt: lastAt ?? this.lastAt,
    );
  }
}

/// ====== المزود الرئيسي ======
class MessageProvider with ChangeNotifier {
  final List<ThreadSummary> _threads = [];
  final List<ChatMessage> _messages = [];
  String? _activeThreadId;

  RealtimeChannel? _channel;

  // كاش الطرف الآخر لكل خيط + كاش بروفايل المستخدمين
  final Map<String, String> _otherByThread = {}; // threadId -> otherUserId
  final Map<String, _UserProfileMini> _profileByUser = {}; // userId -> profile

  // Polling fallback
  Timer? _pollTimer;

  // ====== Getters ======
  List<ThreadSummary> get threads => _threads;
  List<ChatMessage> get messages => _messages;
  String? get activeThreadId => _activeThreadId;
  String get currentUserId => _supa.auth.currentUser!.id;

  // مكشوفة للواجهات (اختيارية)
  String? otherUserIdForThread(String threadId) => _otherByThread[threadId];
  _UserProfileMini? profileForUser(String userId) => _profileByUser[userId];

  List<dynamic> get adminUnreadByUser => const [];
  int get userPendingUnread => 0;

  bool get isLoggedIn => _supa.auth.currentUser != null;
  String? get currentUserIdOrNull => _supa.auth.currentUser?.id;

  // ====== Auth ======
  Future<void> signUpWithEmail({
    required String email,
    required String password,
  }) async {
    await _supa.auth.signUp(email: email, password: password);
  }

  Future<void> signInWithEmail({
    required String email,
    required String password,
  }) async {
    await _supa.auth.signInWithPassword(email: email, password: password);
    notifyListeners();
  }

  Future<void> signOut() async {
    await _supa.auth.signOut();
    _threads.clear();
    _messages.clear();
    _activeThreadId = null;
    _otherByThread.clear();
    _profileByUser.clear();
    _teardownRealtime();
    _stopPolling();
    notifyListeners();
  }

  void listenAuthChanges(void Function(AuthChangeEvent) onChange) {
    _supa.auth.onAuthStateChange.listen((data) {
      onChange(data.event);
    });
  }

  // ====== Helpers ======
  String _orEq(String col, List<String> values) =>
      values.map((v) => '$col.eq.$v').join(',');

  String? _publicUrlFromStorage(String? value) {
    if (value == null || value.trim().isEmpty) return null;
    final v = value.trim();
    if (v.startsWith('http://') || v.startsWith('https://')) return v;
    final parts = v.split('/');
    if (parts.length < 2) return null;
    final bucket = parts.first;
    final path = parts.skip(1).join('/');
    try {
      return _supa.storage.from(bucket).getPublicUrl(path);
    } catch (_) {
      return null;
    }
  }

  void _startPolling(String threadId) {
    if (!_kEnablePollingFallback) return;
    _stopPolling();
    _pollTimer = Timer.periodic(_kPollEvery, (_) async {
      if (_activeThreadId == threadId) {
        try {
          await loadMessages(threadId);
        } catch (_) {
          // تجاهل في حال فشل مؤقت
        }
      }
    });
  }

  void _stopPolling() {
    _pollTimer?.cancel();
    _pollTimer = null;
  }

  /// ✅ upsert هادئ لتثبيت العضوية في threads_users
  Future<void> _ensureMembership(String threadId, String userId) async {
    if (threadId.isEmpty || userId.isEmpty) return;
    try {
      await _supa
          .from('threads_users')
          .upsert({'thread_id': threadId, 'user_id': userId},
              onConflict: 'thread_id,user_id');
    } catch (_) {
      // نتجاهل الأخطاء الطفيفة (موجودة مسبقًا/تعارض مؤقت)
    }
  }

  /// ✅ تلميح الطرف الآخر + prefetch للبروفايل + إشعار الواجهات
  Future<void> _hintOtherAndPrefetch(String threadId, String otherUserId) async {
    if (threadId.isEmpty || otherUserId.isEmpty) return;
    _otherByThread[threadId] = otherUserId;
    notifyListeners(); // حتى يظهر الاسم/الصورة فورًا لو كانت محملة مسبقًا
    await fetchUserProfile(otherUserId); // سيؤدي لnotify لاحقًا بعد التحميل
  }

  /// اجلب جميع thread_ids الخاصة بمستخدم كـ Set
  Future<Set<String>> _threadIdsForUser(String userId) async {
    final rows = await _supa
        .from('threads_users')
        .select('thread_id')
        .eq('user_id', userId);

    final ids = <String>{};
    if (rows is List) {
      for (final r in rows) {
        final id = (r['thread_id'] ?? '').toString();
        if (id.isNotEmpty) ids.add(id);
      }
    }
    return ids;
  }

  /// ابحث عن خيط ثنائي موجود بيني وبين otherUserId (إن وجد)
  Future<String?> findExistingDmWith(String otherUserId) async {
    final me = _supa.auth.currentUser?.id;
    if (me == null) return null;

    final mySet = await _threadIdsForUser(me);
    if (mySet.isEmpty) return null;

    final hisSet = await _threadIdsForUser(otherUserId);
    final common = mySet.intersection(hisSet);

    return common.isNotEmpty ? common.first : null;
  }

  // ====== Threads ======
  Future<void> loadThreads() async {
    final uid = _supa.auth.currentUser?.id;
    if (uid == null) return;

    // 1) كل الخيوط التي أنا عضو فيها
    final membershipRows =
        await _supa.from('threads_users').select('thread_id,user_id').eq('user_id', uid);

    final ids = <String>[];
    if (membershipRows is List) {
      for (final r in membershipRows) {
        final id = (r['thread_id'] ?? '').toString();
        if (id.isNotEmpty) ids.add(id);
      }
    }

    _threads.clear();

    if (ids.isEmpty) {
      notifyListeners();
      return;
    }

    // 2) معلومات الخيوط
    final threadRows = await _supa
        .from('threads')
        .select('id, created_at')
        .or(_orEq('id', ids))
        .order('created_at', ascending: false);

    final base = (threadRows as List).map((e) {
      final m = Map<String, dynamic>.from(e as Map);
      return ThreadSummary(
        threadId: m['id'].toString(),
        unreadCount: 0,
        lastText: null,
        lastAt: m['created_at'] != null
            ? DateTime.tryParse(m['created_at'].toString())
            : null,
      );
    }).toList();

    _threads.addAll(base);

    // 3) أحدث رسالة لكل خيط (فعال حتى مع عدد كبير)
    final latestRows = await _fetchLatestForThreads(ids);
    final Map<String, Map<String, dynamic>> latestByTid = {};
    for (final r in latestRows) {
      final tid = r['thread_id'].toString();
      latestByTid.putIfAbsent(tid, () => r);
    }
    for (var i = 0; i < _threads.length; i++) {
      final t = _threads[i];
      final lm = latestByTid[t.threadId];
      if (lm != null) {
        _threads[i] = t.copyWith(
          lastText: lm['body']?.toString(),
          lastAt: lm['created_at'] != null
              ? DateTime.tryParse(lm['created_at'].toString())
              : t.lastAt,
        );
      }
    }

    notifyListeners();
  }

  // بديل لـ in_(): نبني or-filter آمنًا
  Future<List<Map<String, dynamic>>> _fetchLatestForThreads(List<String> ids) async {
    if (ids.isEmpty) return const [];
    const chunk = 40;
    final List<Map<String, dynamic>> all = [];
    for (var i = 0; i < ids.length; i += chunk) {
      final slice = ids.sublist(i, i + chunk > ids.length ? ids.length : i + chunk);
      final orExpr = slice.map((id) => 'thread_id.eq.$id').join(',');
      final rows = await _supa
          .from('messages')
          .select('thread_id, body, created_at')
          .or(orExpr)
          .order('created_at', ascending: false);
      all.addAll(List<Map<String, dynamic>>.from(rows as List));
    }
    return all;
  }

  /// إحضار هوية الطرف الآخر لخيط ثنائي (كاش) مع Fallback من messages + تصحيح عضوية
  Future<String?> fetchOtherUserIdForThread(String threadId) async {
    if (_otherByThread.containsKey(threadId)) return _otherByThread[threadId];

    final me = _supa.auth.currentUser?.id;
    if (me == null) return null;

    // 1) المحاولة الأساسية: threads_users
    final tu = await _supa
        .from('threads_users')
        .select('user_id')
        .eq('thread_id', threadId)
        .neq('user_id', me)
        .limit(1);

    if (tu is List && tu.isNotEmpty) {
      final other = (tu.first['user_id'] ?? '').toString();
      if (other.isNotEmpty) {
        await _hintOtherAndPrefetch(threadId, other);
        return other;
      }
    }

    // 2) Fallback: آخر رسالة لشخص غيري في نفس الخيط
    final mm = await _supa
        .from('messages')
        .select('sender_id, created_at')
        .eq('thread_id', threadId)
        .neq('sender_id', me)
        .order('created_at', ascending: false)
        .limit(1);

    if (mm is List && mm.isNotEmpty) {
      final other = (mm.first['sender_id'] ?? '').toString();
      if (other.isNotEmpty) {
        await _hintOtherAndPrefetch(threadId, other);
        // نحاول تصحيح عضوية الطرف الآخر بصمت
        _ensureMembership(threadId, other);
        return other;
      }
    }

    return null;
  }

  /// جلب بروفايل مستخدم (اسم + صورة) مع تحويل الصورة إلى رابط عام إن كانت مسار Storage
  Future<_UserProfileMini?> fetchUserProfile(String userId) async {
    if (_profileByUser.containsKey(userId)) return _profileByUser[userId];
    final r = await _supa
        .from('profiles')
        .select('id,name,avatar_url')
        .eq('id', userId)
        .maybeSingle();
    if (r == null) return null;
    final name = (r['name'] as String?)?.trim();
    final avatar = (r['avatar_url'] as String?)?.trim();
    final public = _publicUrlFromStorage(avatar) ?? avatar;
    final p = _UserProfileMini(userId: userId, name: name, avatarUrl: public);
    _profileByUser[userId] = p;
    notifyListeners(); // 🔔 مهم لإعادة بناء الواجهة بعد توفر الاسم/الصورة
    return p;
  }

  /// يُعيد اسم/صورة الطرف الآخر لخيط معين (مفيد لعنوان شاشة المحادثة)
  Future<_UserProfileMini?> fetchPeerProfileForThread(String threadId) async {
    final other = await fetchOtherUserIdForThread(threadId);
    if (other == null) return null;
    return fetchUserProfile(other);
  }

  Future<void> openThread(String threadId) async {
    _activeThreadId = threadId;
    // محاولة تهيئة الاسم/الصورة مبكرًا لو متوفرة عضوية
    unawaited(fetchPeerProfileForThread(threadId));
    await loadMessages(threadId);
    await watchMessages(threadId);
    _startPolling(threadId); // fallback إن تعطل Realtime
  }

  // ====== Direct Message مع أي مستخدم ======

  /// ابحث أولًا عن خيط موجود ثم استعمل RPC للإنشاء عند عدم وجوده.
  Future<String> getOrCreateDmWith(String otherUserId) async {
    // جرّب الموجود
    final existing = await findExistingDmWith(otherUserId);
    if (existing != null && existing.isNotEmpty) {
      // ثبّت العضوية احترازياً + جهّز الاسم/الصورة
      final me = _supa.auth.currentUser?.id;
      if (me != null) {
        _ensureMembership(existing, me);
        _ensureMembership(existing, otherUserId);
      }
      await _hintOtherAndPrefetch(existing, otherUserId);
      return existing;
    }

    // أنشئ عبر الـ RPC
    final res = await _supa.rpc('get_or_create_dm', params: {'other': otherUserId});
    final map = Map<String, dynamic>.from(res as Map);
    final id = map['id'] as String?;
    if (id == null || id.isEmpty) {
      throw Exception('get_or_create_dm لم تُرجع id صالحًا');
    }

    // ثبّت العضوية للطرفين + خزّن التلميح وPrefetch
    final me = _supa.auth.currentUser?.id;
    if (me != null) {
      _ensureMembership(id, me);
      _ensureMembership(id, otherUserId);
    }
    await _hintOtherAndPrefetch(id, otherUserId);

    return id;
  }

  /// افتح أو أنشئ DM ثم افتح الخيط مباشرة
  Future<String> openOrCreateDmWith(String otherUserId) async {
    final id = await getOrCreateDmWith(otherUserId);
    await openThread(id);
    return id;
  }

  /// إرسال رسالة لمستخدم (ينشئ/يسترجع الخيط تلقائيًا) — مع إرجاع معرّف الخيط
  Future<String> sendMessageToUser({
    required String otherUserId,
    required String text,
    String? attachmentUrl,
    String? topic,
    String? event,
    Map<String, dynamic>? payload,
    Map<String, dynamic>? extensionData, // اختياري
    bool? isPrivate,
  }) async {
    final uid = _supa.auth.currentUser?.id;
    if (uid == null) {
      throw StateError('يجب تسجيل الدخول لإرسال الرسائل.');
    }
    final threadId = await getOrCreateDmWith(otherUserId);

    final insert = <String, dynamic>{
      'thread_id': threadId,
      'sender_id': uid,
      'body': text,
      'attachment_url': attachmentUrl,
      'topic': topic,
      'event': event,
      'payload': payload,
      'extension': extensionData,
      'sent_at': DateTime.now().toUtc().toIso8601String(),
    }..removeWhere((k, v) => v == null);

    // أضف private فقط إذا كنا نعلم أن العمود مدعوم
    if (_supportsPrivateColumn && isPrivate != null) {
      insert['private'] = isPrivate;
    }

    Map row;
    try {
      row = await _supa.from('messages').insert(insert).select().single();
    } on PostgrestException catch (e) {
      // في حال العمود private غير موجود
      if (e.code == '42703' && insert.containsKey('private')) {
        _colPrivateSupported = false;
        insert.remove('private');
        row = await _supa.from('messages').insert(insert).select().single();
      } else {
        rethrow;
      }
    }

    final msg = ChatMessage.fromMap(Map<String, dynamic>.from(row));

    // ثبّت العضوية للطرفين + خزّن التلميح
    _ensureMembership(threadId, uid);
    _ensureMembership(threadId, otherUserId);
    unawaited(_hintOtherAndPrefetch(threadId, otherUserId));

    if (_activeThreadId == threadId) {
      _messages.add(msg);
      _messages.sort((a, b) => a.createdAt.compareTo(b.createdAt));
      // حدّث الملخص
      final idx = _threads.indexWhere((t) => t.threadId == threadId);
      if (idx != -1) {
        _threads[idx] = _threads[idx].copyWith(lastText: msg.body, lastAt: msg.createdAt);
      }
      notifyListeners();
    }

    return threadId;
  }

  // ====== واجهات سابقة ======
  Future<void> sendText(String text, {String? threadId}) async {
    await sendMessage(text, threadId: threadId);
  }

  Future<String> createOrGetThreadWithAdmin() async {
    return getOrCreateDmWith(kAdminId);
  }

  Future<void> startChatWithAdmin() async {
    if (_supa.auth.currentUser == null) {
      throw StateError('يجب تسجيل الدخول أولًا لبدء المحادثة.');
    }
    final threadId = await createOrGetThreadWithAdmin();
    await openThread(threadId);
  }

  // ====== Messages ======

  /// قالب select لجدول الرسائل مع دعم اختياري لـ private
  String _messagesSelectClause({required bool includePrivate}) => '''
          id,
          thread_id,
          sender_id,
          body,
          attachment_url,
          created_at,
          sent_at,
          read_at,
          topic,
          extension,
          payload,
          event${includePrivate ? ',\n          private' : ''}
        ''';

  Future<List> _fetchMessagesRows(String threadId) async {
    try {
      final rows = await _supa
          .from('messages')
          .select(_messagesSelectClause(includePrivate: _supportsPrivateColumn))
          .eq('thread_id', threadId)
          .order('created_at', ascending: true); // ✅ ترتيب تصاعدي (الأقدم أولاً)
      return rows as List;
    } on PostgrestException catch (e) {
      if (e.code == '42703') {
        // العمود private غير موجود — ثبّت الكاش وأعد المحاولة بدون العمود
        _colPrivateSupported = false;
        final rows = await _supa
            .from('messages')
            .select(_messagesSelectClause(includePrivate: false))
            .eq('thread_id', threadId)
            .order('created_at', ascending: true); // ✅ ترتيب تصاعدي (الأقدم أولاً)
        return rows as List;
      }
      rethrow;
    }
  }

  Future<void> loadMessages(String threadId) async {
    final rows = await _fetchMessagesRows(threadId);

    _messages
      ..clear()
      ..addAll((rows).map((e) => ChatMessage.fromMap(
            Map<String, dynamic>.from(e as Map),
          )));

    // ✅ ترتيب تصاعدي (الأقدم أولاً) - هذا هو الترتيب الطبيعي للمحادثات
    _messages.sort((a, b) => a.createdAt.compareTo(b.createdAt));
    notifyListeners();
  }

  /// ✅ Realtime بدون فلتر API (فلتر محلي) + منع التكرار + تثبيت التلميح عند أول استلام من الطرف الآخر
  Future<void> watchMessages(String threadId) async {
    // لو نفس الخيط ومشتركين مسبقًا، لا نعيد الاشتراك
    if (_channel != null && _activeThreadId == threadId) return;

    _teardownRealtime();

    final me = _supa.auth.currentUser?.id;
    _channel = _supa.channel('messages_thread_$threadId');

    // INSERT
    _channel!
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'public',
          table: 'messages',
          callback: (payload) {
            final newRow = payload.newRecord;
            if (newRow == null) return;
            final row = Map<String, dynamic>.from(newRow as Map);
            if (row['thread_id']?.toString() != threadId) return;

            final msg = ChatMessage.fromMap(row);
            if (_messages.any((m) => m.id == msg.id)) return;

            // لو أول رسالة من الطرف الآخر وما عندنا تلميح — خزّنه وPrefetch
            final sender = (row['sender_id'] ?? '').toString();
            if (me != null && sender.isNotEmpty && sender != me && !_otherByThread.containsKey(threadId)) {
              unawaited(_hintOtherAndPrefetch(threadId, sender));
            }

            _messages.add(msg);
            _messages.sort((a, b) => a.createdAt.compareTo(b.createdAt)); // ✅ ترتيب تصاعدي

            final idx = _threads.indexWhere((t) => t.threadId == threadId);
            if (idx != -1) {
              _threads[idx] = _threads[idx].copyWith(
                lastText: msg.body,
                lastAt: msg.createdAt,
              );
            }
            notifyListeners();
          },
        )
        // UPDATE
        .onPostgresChanges(
          event: PostgresChangeEvent.update,
          schema: 'public',
          table: 'messages',
          callback: (payload) {
            final newRow = payload.newRecord;
            if (newRow == null) return;
            final row = Map<String, dynamic>.from(newRow as Map);
            if (row['thread_id']?.toString() != threadId) return;

            final id = (row['id'] ?? '').toString();
            final i = _messages.indexWhere((m) => m.id == id);
            if (i != -1) {
              _messages[i] = ChatMessage.fromMap(row);
              _messages.sort((a, b) => a.createdAt.compareTo(b.createdAt)); // ✅ ترتيب تصاعدي
              notifyListeners();
            }
          },
        )
        // DELETE
        .onPostgresChanges(
          event: PostgresChangeEvent.delete,
          schema: 'public',
          table: 'messages',
          callback: (payload) {
            final oldRow = payload.oldRecord;
            if (oldRow == null) return;
            final row = Map<String, dynamic>.from(oldRow as Map);
            if (row['thread_id']?.toString() != threadId) return;

            final id = (row['id'] ?? '').toString();
            _messages.removeWhere((m) => m.id == id);
            notifyListeners();
          },
        )
        .subscribe();
  }

  /// إرسال رسالة نصية للخيط الحالي (أو الأدمن عند عدم تمرير threadId) — مع إرجاع الرسالة المُضافة فورًا
  Future<ChatMessage?> sendMessage(String text, {String? threadId}) async {
    final uid = _supa.auth.currentUser?.id;
    if (uid == null) {
      throw StateError('يجب تسجيل الدخول لإرسال الرسائل.');
    }
    final tid = threadId ?? await createOrGetThreadWithAdmin();

    // إدراج + استرجاع الصف مباشرة
    final row = await _supa.from('messages').insert({
      'thread_id': tid,
      'sender_id': uid,
      'body': text,
      'sent_at': DateTime.now().toUtc().toIso8601String(),
    }).select().single();

    final msg = ChatMessage.fromMap(Map<String, dynamic>.from(row as Map));

    // ثبّت عضويتي في هذا الخيط
    _ensureMembership(tid, uid);
    // وحاول تثبيت عضوية الطرف الآخر إن عرفناه
    fetchOtherUserIdForThread(tid).then((other) {
      if (other != null && other.isNotEmpty) {
        _ensureMembership(tid, other);
        _hintOtherAndPrefetch(tid, other);
      }
    });

    if (_activeThreadId == tid) {
      _messages.add(msg);
      _messages.sort((a, b) => a.createdAt.compareTo(b.createdAt)); // ✅ ترتيب تصاعدي

      // حدث ملخص الخيط
      final idx = _threads.indexWhere((t) => t.threadId == tid);
      if (idx != -1) {
        _threads[idx] =
            _threads[idx].copyWith(lastText: msg.body, lastAt: msg.createdAt);
      }
      notifyListeners();
    }

    return msg;
  }

  // ✅ ====== دوال جديدة لإدارة الرسائل ======

  /// إرسال رسالة تحتوي منشور مشارك (مُحسّنة)
  Future<ChatMessage?> sendMessageWithPost({
    required String threadId,
    required String content,
    String? postId,
    String? mediaUrl,
    Map<String, dynamic>? extraData,
  }) async {
    final uid = _supa.auth.currentUser?.id;
    if (uid == null) {
      throw StateError('يجب تسجيل الدخول لإرسال الرسائل.');
    }

    // تحضير بيانات المنشور
    final postData = <String, dynamic>{
      'type': 'shared_post',
      'post_id': postId,
      'content': content,
      if (mediaUrl != null) 'media_url': mediaUrl,
      if (extraData != null) ...extraData,
    };

    // إدراج الرسالة مع الـ payload
    final row = await _supa.from('messages').insert({
      'thread_id': threadId,
      'sender_id': uid,
      'body': content.isNotEmpty ? content : 'شارك منشوراً', // نص مختصر
      'payload': postData, // البيانات الكاملة في حقل payload
      'sent_at': DateTime.now().toUtc().toIso8601String(),
    }).select().single();

    final msg = ChatMessage.fromMap(Map<String, dynamic>.from(row as Map));

    // ثبّت عضويتي في هذا الخيط
    _ensureMembership(threadId, uid);
    
    // حاول تثبيت عضوية الطرف الآخر
    fetchOtherUserIdForThread(threadId).then((other) {
      if (other != null && other.isNotEmpty) {
        _ensureMembership(threadId, other);
      }
    });

    if (_activeThreadId == threadId) {
      _messages.add(msg);
      _messages.sort((a, b) => a.createdAt.compareTo(b.createdAt)); // ✅ ترتيب تصاعدي

      // حدث ملخص الخيط
      final idx = _threads.indexWhere((t) => t.threadId == threadId);
      if (idx != -1) {
        _threads[idx] =
            _threads[idx].copyWith(lastText: 'شارك منشوراً', lastAt: msg.createdAt);
      }
      notifyListeners();
    }

    return msg;
  }

  /// ✅ تعديل رسالة موجودة
  Future<ChatMessage?> editMessage({
    required String messageId,
    required String newText,
  }) async {
    final uid = _supa.auth.currentUser?.id;
    if (uid == null) {
      throw StateError('يجب تسجيل الدخول لتعديل الرسائل.');
    }

    // التحقق من وجود الرسالة
    final messageIndex = _messages.indexWhere((m) => m.id == messageId);
    if (messageIndex == -1) {
      throw StateError('الرسالة غير موجودة');
    }

    final message = _messages[messageIndex];
    
    // التحقق من أن المستخدم هو صاحب الرسالة
    if (message.senderId != uid) {
      throw StateError('لا يمكنك تعديل رسائل الآخرين');
    }

    // تحديث في قاعدة البيانات
    try {
      final row = await _supa
          .from('messages')
          .update({
            'body': newText,
            'updated_at': DateTime.now().toUtc().toIso8601String(),
          })
          .eq('id', messageId)
          .eq('sender_id', uid) // تأكد إضافي
          .select()
          .single();

      final updatedMsg = ChatMessage.fromMap(Map<String, dynamic>.from(row as Map));

      // تحديث في الذاكرة
      _messages[messageIndex] = updatedMsg;
      
      // إذا كانت هذه آخر رسالة في الخيط، حدث الملخص
      final threadId = message.threadId;
      final lastMsgIndex = _messages.lastIndexWhere((m) => m.threadId == threadId);
      if (lastMsgIndex == _messages.length - 1) {
        final threadIdx = _threads.indexWhere((t) => t.threadId == threadId);
        if (threadIdx != -1) {
          _threads[threadIdx] = _threads[threadIdx].copyWith(
            lastText: updatedMsg.body,
          );
        }
      }

      notifyListeners();
      return updatedMsg;
    } catch (e) {
      print('❌ Error editing message: $e');
      rethrow;
    }
  }

  /// ✅ حذف رسالة
  Future<void> deleteMessage(String messageId) async {
    final uid = _supa.auth.currentUser?.id;
    if (uid == null) {
      throw StateError('يجب تسجيل الدخول لحذف الرسائل.');
    }

    // التحقق من وجود الرسالة
    final messageIndex = _messages.indexWhere((m) => m.id == messageId);
    if (messageIndex == -1) {
      throw StateError('الرسالة غير موجودة');
    }

    final message = _messages[messageIndex];
    
    // التحقق من أن المستخدم هو صاحب الرسالة
    if (message.senderId != uid) {
      throw StateError('لا يمكنك حذف رسائل الآخرين');
    }

    // حذف من قاعدة البيانات
    try {
      await _supa
          .from('messages')
          .delete()
          .eq('id', messageId)
          .eq('sender_id', uid); // تأكد إضافي

      // حذف من الذاكرة
      final threadId = message.threadId;
      _messages.removeAt(messageIndex);

      // تحديث ملخص الخيط إذا كانت هذه آخر رسالة
      final lastMsg = _messages.isNotEmpty ? _messages.last : null;
      final threadIdx = _threads.indexWhere((t) => t.threadId == threadId);
      if (threadIdx != -1) {
        _threads[threadIdx] = _threads[threadIdx].copyWith(
          lastText: lastMsg?.body,
          lastAt: lastMsg?.createdAt,
        );
      }

      notifyListeners();
    } catch (e) {
      print('❌ Error deleting message: $e');
      rethrow;
    }
  }

  /// ✅ حذف محادثة كاملة (مع جميع رسائلها)
  Future<void> deleteThread(String threadId) async {
    final uid = _supa.auth.currentUser?.id;
    if (uid == null) {
      throw StateError('يجب تسجيل الدخول لحذف المحادثات.');
    }

    try {
      // التحقق من أن المستخدم عضو في هذه المحادثة
      final membership = await _supa
          .from('threads_users')
          .select('user_id')
          .eq('thread_id', threadId)
          .eq('user_id', uid)
          .maybeSingle();

      if (membership == null) {
        throw StateError('لا يمكنك حذف هذه المحادثة');
      }

      // حذف جميع رسائل المحادثة
      await _supa
          .from('messages')
          .delete()
          .eq('thread_id', threadId);

      // حذف عضوية المستخدمين من المحادثة
      await _supa
          .from('threads_users')
          .delete()
          .eq('thread_id', threadId);

      // حذف المحادثة نفسها
      await _supa
          .from('threads')
          .delete()
          .eq('id', threadId);

      // تحديث الذاكرة
      _messages.removeWhere((m) => m.threadId == threadId);
      _threads.removeWhere((t) => t.threadId == threadId);
      _otherByThread.remove(threadId);

      // إذا كانت هذه هي المحادثة النشطة، أغلقها
      if (_activeThreadId == threadId) {
        _activeThreadId = null;
        _teardownRealtime();
        _stopPolling();
      }

      notifyListeners();
    } catch (e) {
      print('❌ Error deleting thread: $e');
      rethrow;
    }
  }

  /// ✅ تعيين رسالة كمقروءة
  Future<void> markMessageAsRead(String messageId) async {
    try {
      await _supa
          .from('messages')
          .update({'read_at': DateTime.now().toUtc().toIso8601String()})
          .eq('id', messageId);

      // تحديث في الذاكرة
      final index = _messages.indexWhere((m) => m.id == messageId);
      if (index != -1) {
        _messages[index] = _messages[index].copyWith(
          readAt: DateTime.now(),
        );
        notifyListeners();
      }
    } catch (e) {
      print('⚠️ Error marking message as read: $e');
    }
  }

  /// ✅ تعيين جميع رسائل محادثة كمقروءة (باستخدام filter للتوافق مع جميع الإصدارات)
  Future<void> markThreadAsRead(String threadId) async {
    final uid = _supa.auth.currentUser?.id;
    if (uid == null) return;

    try {
      await _supa
          .from('messages')
          .update({'read_at': DateTime.now().toUtc().toIso8601String()})
          .eq('thread_id', threadId)
          .eq('sender_id', uid)
          .filter('read_at', 'is', null); // ✅ الحل النهائي: استخدام filter بدلاً من الدوال المحددة

      // تحديث عداد القراءة في الملخص
      final threadIdx = _threads.indexWhere((t) => t.threadId == threadId);
      if (threadIdx != -1) {
        _threads[threadIdx] = _threads[threadIdx].copyWith(unreadCount: 0);
        notifyListeners();
      }
    } catch (e) {
      print('⚠️ Error marking thread as read: $e');
    }
  }

  /// إرسال تفاصيل طلب السلة كرسالة نصية منسّقة.
  Future<void> sendCartOrder({
    dynamic userName,
    dynamic userPhone,
    dynamic userAddress,
    dynamic cartItems,
    dynamic totalPrice,
    dynamic total,
    dynamic notes,
    Map<String, dynamic>? extra,
    String? threadId,
  }) async {
    final List<String> parts = [];

    if (userName != null) parts.add('الاسم=$userName');
    if (userPhone != null) parts.add('الهاتف=$userPhone');
    if (userAddress != null) parts.add('العنوان=$userAddress');
    if (cartItems != null) parts.add('العناصر=$cartItems');

    final effectiveTotal = totalPrice ?? total;
    if (effectiveTotal != null) parts.add('الإجمالي=$effectiveTotal');

    if (notes != null) parts.add('ملاحظات=$notes');

    if (extra != null) {
      for (final kv in extra.entries) {
        if (kv.value != null) parts.add('${kv.key}=${kv.value}');
      }
    }

    final text = parts.isEmpty
        ? 'تم إنشاء طلب بدون تفاصيل'
        : 'تفاصيل الطلب: ${parts.join(' | ')}';

    await sendMessage(text, threadId: threadId);
  }

  void _teardownRealtime() {
    if (_channel != null) {
      _supa.removeChannel(_channel!);
      _channel = null;
    }
  }

  /// يمكن استدعاؤها بعد تسجيل الدخول لإحياء الاشتراك إن كان هناك خيط نشط.
  void initRealtime(dynamic user) {
    if (_activeThreadId != null && _activeThreadId!.isNotEmpty) {
      watchMessages(_activeThreadId!);
      _startPolling(_activeThreadId!);
    }
  }

  @override
  void dispose() {
    _teardownRealtime();
    _stopPolling();
    super.dispose();
  }
}

/// بروفايل بسيط لعرض الاسم والصورة
class _UserProfileMini {
  final String userId;
  final String? name;
  final String? avatarUrl;
  const _UserProfileMini({required this.userId, this.name, this.avatarUrl});
}