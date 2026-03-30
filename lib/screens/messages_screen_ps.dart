// lib/screens/messages_screen_ps.dart
//
// تغييرات رئيسية:
// - عدم إنشاء خيط تلقائيًا عند فتح الشاشة. نعتمد فقط على threadId أو otherUserId القادمين عبر Route.
// - إذا وصل otherUserId فقط: نستدعي get_or_create_dm للحصول على نفس الخيط الحقيقي ونفتحه.
// - معالجة Route.arguments تتم مرة واحدة في didChangeDependencies مع حارس _didInit.
// - جلب اسم/صورة الطرف الآخر وعرضهما في AppBar (مع تحويل مسار Storage إلى رابط عام).
// - Realtime مضبوط: INSERT/UPDATE/DELETE منفصلة + تصفية محلية على thread_id + منع التكرار.
// - تمرير تلقائي للأسفل عند وصول رسائل جديدة أو الإرسال.
// - دعم أوامر المساعد الصوتي (فتح محادثة بالاسم، إرسال رسالة بالاسم، بحث، تمرير).
//
// يعتمد على:
//   RPC: get_or_create_dm(other uuid)
//   Table: profiles (search by name / get avatar)
//   ThreadService: sendMessage(threadId, text)
//   VoiceAssistant: singleton
//   ScrollCoordinator: register('messages', controller)

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../services/thread_service.dart';
import '../services/voice_assistant.dart';
import '../services/scroll_coordinator.dart';

class MessagesScreenPS extends StatefulWidget {
  static const route = "/messages_ps";
  const MessagesScreenPS({super.key});

  @override
  State<MessagesScreenPS> createState() => _MessagesScreenPSState();
}

class _MessagesScreenPSState extends State<MessagesScreenPS> {
  late final ThreadService _svc;
  final _controller = TextEditingController();
  final _scroll = ScrollController();

  final _sb = Supabase.instance.client;

  String? _threadId;
  String? _otherUserId;
  String? _otherName;     // للعرض أعلى الشاشة
  String? _otherAvatar;   // رابط https (أو null)
  bool _loadingHeader = false;

  bool _loading = false;
  String? _error;

  // قائمة الرسائل + مجموعة IDs لمنع التكرار
  final List<_UiMessage> _messages = [];
  final Set<String> _msgIds = {};

  // قناة Realtime
  RealtimeChannel? _channel;

  // نحرص على تهيئة واحدة فقط عند دخول الشاشة
  bool _didInit = false;

  @override
  void initState() {
    super.initState();
    _svc = ThreadService(_sb);

    // تسجيل الكنترولر لمنسّق التمرير
    ScrollCoordinator.register('messages', _scroll);

    _wireVoiceAssistant();
  }

  @override
  void dispose() {
    ScrollCoordinator.unregister('messages', _scroll);
    _teardownRealtime();
    _scroll.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_didInit) return;
    _didInit = true;

    // دعم فتح الشاشة مع arguments:
    //  - {'threadId': '...'}
    //  - {'otherUserId': '...'}
    //  - قد يأتي الاثنان معًا
    final args = ModalRoute.of(context)?.settings.arguments;
    if (args is Map) {
      final tid = (args['threadId'] ?? '').toString();
      final ouid = (args['otherUserId'] ?? '').toString();

      if (tid.isNotEmpty) {
        // الحالة 1: معنا threadId جاهز — افتحه
        _openThread(tid, hintedOtherUserId: ouid.isNotEmpty ? ouid : null);
        return;
      }

      if (ouid.isNotEmpty) {
        // الحالة 2: لدينا otherUserId فقط — احصل على الخيط الحقيقي ثم افتحه
        _openDmWithUser(ouid);
        return;
      }
    }

    // الحالة 3: لم يأتِ أي شيء — لا ننشئ خيطًا عشوائيًا.
    // تبقى الشاشة بدون محادثة مفتوحة إلى أن يختار المستخدم شخصًا.
    setState(() {
      _threadId = null;
      _otherUserId = null;
      _otherName = null;
      _otherAvatar = null;
      _loading = false;
      _error = null;
    });
  }

  // ===== Voice Assistant =====
  void _wireVoiceAssistant() {
    VoiceAssistant.I.updateContext(
      onOpenChatByName: (name) async {
        final ok = await _openChatByName(name);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(ok ? 'فتحت محادثة $name' : 'تعذّر فتح محادثة $name')),
          );
        }
      },
      onSendMessageByName: (name, message) async {
        final sent = await _sendMessageByName(name, message);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(sent ? 'أُرسلت الرسالة إلى $name' : 'تعذّر إرسال الرسالة إلى $name')),
          );
        }
      },
      onSearch: (q) async => _openChatByName(q),
      onScrollDown: () async => _scrollBy(800),
      onScrollUp: () async => _scrollBy(-700),
    );
  }

  // ===== Helpers =====
  void _setLoading([bool v = true]) {
    if (mounted) setState(() => _loading = v);
  }

  // افتح خيطًا معروفًا (threadId) + جهّز الهيدر
  Future<void> _openThread(String tid, {String? hintedOtherUserId}) async {
    _setLoading(true);
    setState(() {
      _threadId = tid;
      _otherUserId = hintedOtherUserId;
      _error = null;
    });
    try {
      await _reloadForThread(tid);
      await _ensurePeerHeader(); // يقرأ من threads_users/profiles
    } catch (e) {
      setState(() => _error = e.toString());
    } finally {
      _setLoading(false);
    }
  }

  // افتح أو أنشئ DM لمستخدم عبر otherUserId ثم افتح الخيط الحقيقي
  Future<void> _openDmWithUser(String otherUserId) async {
    _setLoading(true);
    setState(() {
      _error = null;
      _otherUserId = otherUserId;
    });
    try {
      final tid = await _getOrCreateDmThread(otherUserId);
      await _openThread(tid, hintedOtherUserId: otherUserId);
    } catch (e) {
      setState(() => _error = e.toString());
      _setLoading(false);
    }
  }

  Future<void> _reloadForThread(String tid) async {
    await _loadMessages(tid);
    _watchMessages(tid);
  }

  // ===== Header (name + avatar) =====
  String? _toPublicUrl(String? value) {
    if (value == null || value.trim().isEmpty) return null;
    final v = value.trim();
    if (v.startsWith('http://') || v.startsWith('https://')) return v;
    final parts = v.split('/');
    if (parts.length < 2) return null;
    final bucket = parts.first;
    final path = parts.skip(1).join('/');
    try {
      return _sb.storage.from(bucket).getPublicUrl(path);
    } catch (_) {
      return null;
    }
  }

  Future<void> _ensurePeerHeader() async {
    final tid = _threadId;
    if (tid == null || tid.isEmpty) return;

    setState(() => _loadingHeader = true);
    try {
      var peerId = _otherUserId;

      // في حال لم يُمرّر otherUserId، نجلبه من threads_users باستبعاد نفسي
      if (peerId == null || peerId.isEmpty) {
        final me = _sb.auth.currentUser?.id;
        if (me != null) {
          final rows = await _sb
              .from('threads_users')
              .select('user_id')
              .eq('thread_id', tid)
              .neq('user_id', me)
              .limit(1);
          if (rows is List && rows.isNotEmpty) {
            peerId = (rows.first['user_id'] ?? '').toString();
          }
        }
      }
      _otherUserId = peerId;

      // جلب الاسم/الصورة من profiles
      String? name = _otherName;
      String? avatar;

      if ((name == null || name.trim().isEmpty) &&
          peerId != null &&
          peerId.isNotEmpty) {
        final p = await _sb
            .from('profiles')
            .select('name, avatar_url')
            .eq('id', peerId)
            .maybeSingle();

        if (p != null) {
          name = (p['name'] ?? '').toString().trim();
          avatar = (p['avatar_url'] ?? '').toString().trim();
          avatar = _toPublicUrl(avatar) ?? avatar;
        }
      }

      setState(() {
        _otherName = (name != null && name.isNotEmpty) ? name : null;
        _otherAvatar = (avatar != null && avatar.isNotEmpty) ? avatar : null;
      });
    } catch (_) {
      // تجاهل الخطأ؛ نترك الاسم/الصورة افتراضيات
    } finally {
      if (mounted) setState(() => _loadingHeader = false);
    }
  }

  // ===== Open / Send by name (for voice) =====
  Future<bool> _openChatByName(String name) async {
    try {
      final userId = await _findUserIdByName(name);
      if (userId == null) return false;

      await _openDmWithUser(userId);
      setState(() {
        _otherName = name.trim().isEmpty ? _otherName : name;
      });
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> _sendMessageByName(String name, String message) async {
    try {
      final userId = await _findUserIdByName(name);
      if (userId == null) return false;

      final threadId = await _getOrCreateDmThread(userId);
      await _svc.sendMessage(threadId: threadId, text: message);

      if (!mounted) return true;
      setState(() {
        _threadId = threadId;
        _otherUserId = userId;
        _otherName = name;
      });
      _scrollToBottom();
      await _ensurePeerHeader();
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<String?> _findUserIdByName(String name) async {
    final n = name.trim();
    if (n.isEmpty) return null;

    final rows = await _sb
        .from('profiles')
        .select('id,name')
        .ilike('name', '%$n%')
        .limit(1);

    if (rows is List && rows.isNotEmpty) {
      final id = (rows.first['id'] ?? '').toString();
      return id.isEmpty ? null : id;
    }
    return null;
  }

  Future<String> _getOrCreateDmThread(String otherUserId) async {
    final res = await _sb.rpc('get_or_create_dm', params: {'other': otherUserId});
    final map = Map<String, dynamic>.from(res as Map);
    final id = map['id'] as String?;
    if (id == null || id.isEmpty) {
      throw Exception('RPC get_or_create_dm لم تُرجِع id صالحًا');
    }
    return id;
  }

  // ===== Data (load + realtime) =====
  Future<void> _loadMessages(String tid) async {
    final rows = await _sb
        .from('messages')
        .select('''
          id,
          thread_id,
          sender_id,
          body,
          attachment_url,
          created_at
        ''')
        .eq('thread_id', tid)
        .order('created_at', ascending: true);

    _messages
      ..clear()
      ..addAll(List<Map<String, dynamic>>.from(rows as List).map(_UiMessage.fromMap));

    _msgIds
      ..clear()
      ..addAll(_messages.map((e) => e.id));

    if (mounted) setState(() {});
    _scrollToBottom();
  }

  void _watchMessages(String tid) {
    _teardownRealtime();
    _channel = _sb.channel('messages_thread_$tid');

    // INSERT
    _channel!
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'public',
          table: 'messages',
          callback: (payload) {
            final r = payload.newRecord;
            if (r == null) return;
            final row = Map<String, dynamic>.from(r as Map);

            // تصفية محلية حسب الخيط
            if ((row['thread_id'] ?? '').toString() != tid) return;

            final m = _UiMessage.fromMap(row);

            // منع التكرار
            if (_msgIds.contains(m.id)) return;

            _msgIds.add(m.id);
            _messages.add(m);
            _messages.sort((a, b) => a.createdAt.compareTo(b.createdAt));

            if (mounted) setState(() {});
            _scrollToBottom();
          },
        )
        // UPDATE
        .onPostgresChanges(
          event: PostgresChangeEvent.update,
          schema: 'public',
          table: 'messages',
          callback: (payload) {
            final r = payload.newRecord;
            if (r == null) return;
            final row = Map<String, dynamic>.from(r as Map);
            if ((row['thread_id'] ?? '').toString() != tid) return;

            final id = (row['id'] ?? '').toString();
            final idx = _messages.indexWhere((e) => e.id == id);
            if (idx != -1) {
              _messages[idx] = _UiMessage.fromMap(row);
              _messages.sort((a, b) => a.createdAt.compareTo(b.createdAt));
              if (mounted) setState(() {});
            }
          },
        )
        // DELETE
        .onPostgresChanges(
          event: PostgresChangeEvent.delete,
          schema: 'public',
          table: 'messages',
          callback: (payload) {
            final r = payload.oldRecord;
            if (r == null) return;
            final row = Map<String, dynamic>.from(r as Map);
            if ((row['thread_id'] ?? '').toString() != tid) return;

            final id = (row['id'] ?? '').toString();
            _msgIds.remove(id);
            _messages.removeWhere((e) => e.id == id);
            if (mounted) setState(() {});
          },
        )
        .subscribe();
  }

  void _teardownRealtime() {
    if (_channel != null) {
      _sb.removeChannel(_channel!);
      _channel = null;
    }
  }

  // ===== Scroll =====
  Future<void> _scrollBy(double delta) async {
    if (!_scroll.hasClients) return;
    final target = (_scroll.offset + delta).clamp(
      0.0,
      _scroll.position.maxScrollExtent,
    );
    await _scroll.animateTo(
      target,
      duration: const Duration(milliseconds: 300),
      curve: Curves.decelerate,
    );
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      _scroll.animateTo(
        _scroll.position.maxScrollExtent,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      );
    });
  }

  // ===== Send =====
  Future<void> _send() async {
    final text = _controller.text.trim();
    if ((_threadId ?? '').isEmpty || text.isEmpty) return;
    try {
      await _svc.sendMessage(threadId: _threadId!, text: text);
      _controller.clear();
      _scrollToBottom(); // سنتلقى INSERT عبر Realtime
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('تم الإرسال')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('خطأ: $e')),
      );
    }
  }

  // ===== UI =====
  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return Scaffold(
        appBar: AppBar(title: const Text('الرسائل')),
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    if (_error != null) {
      return Scaffold(
        appBar: AppBar(title: const Text('الرسائل')),
        body: Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Text('تعذّر فتح المحادثة'),
            const SizedBox(height: 8),
            Text(_error!, textAlign: TextAlign.center),
            const SizedBox(height: 12),
            ElevatedButton(
              onPressed: () {
                // إعادة محاولة وفق الحالة الحالية:
                if ((_threadId ?? '').isNotEmpty) {
                  _openThread(_threadId!);
                } else if ((_otherUserId ?? '').isNotEmpty) {
                  _openDmWithUser(_otherUserId!);
                } else {
                  setState(() => _error = null);
                }
              },
              child: const Text('إعادة المحاولة'),
            ),
          ]),
        ),
      );
    }

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          titleSpacing: 0,
          title: Row(
            children: [
              CircleAvatar(
                radius: 18,
                backgroundImage: (_otherAvatar != null && _otherAvatar!.isNotEmpty)
                    ? NetworkImage(_otherAvatar!)
                    : null,
                child: (_otherAvatar == null || _otherAvatar!.isEmpty)
                    ? const Icon(Icons.person_outline)
                    : null,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  _loadingHeader
                      ? '...'
                      : (_otherName?.trim().isNotEmpty ?? false)
                          ? _otherName!.trim()
                          : (_otherUserId ?? 'المحادثة'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
        body: Column(
          children: [
            if (_threadId != null) ...[
              const SizedBox(height: 4),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Align(
                  alignment: Alignment.centerRight,
                  child: Text(
                    'Thread: $_threadId',
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
                ),
              ),
              const Divider(height: 12),
            ],
            Expanded(
              child: (_threadId == null)
                  ? const Center(child: Text('لا توجد محادثة مفتوحة'))
                  : ListView.builder(
                      controller: _scroll,
                      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                      itemCount: _messages.length,
                      itemBuilder: (_, i) {
                        final m = _messages[i];
                        final mine = m.isMine(_sb.auth.currentUser?.id);

                        return Align(
                          alignment: mine
                              ? Alignment.centerRight   // ✅ رسائلي يمينًا في RTL
                              : Alignment.centerLeft,
                          child: Container(
                            margin: const EdgeInsets.symmetric(vertical: 4),
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                            constraints: const BoxConstraints(maxWidth: 340),
                            decoration: BoxDecoration(
                              color: mine
                                  ? Theme.of(context).colorScheme.primary.withOpacity(.12)
                                  : Colors.grey.shade200,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if ((m.attachmentUrl ?? '').isNotEmpty)
                                  Padding(
                                    padding: const EdgeInsets.only(bottom: 6),
                                    child: Text('📎 ${m.attachmentUrl}',
                                        style: const TextStyle(fontSize: 12)),
                                  ),
                                if ((m.body ?? '').trim().isNotEmpty)
                                  Text(
                                    (m.body ?? '').trim(),
                                    textAlign: mine ? TextAlign.right : TextAlign.left,
                                  ),
                                const SizedBox(height: 4),
                                Text(
                                  _fmtTime(m.createdAt),
                                  style: Theme.of(context)
                                      .textTheme
                                      .bodySmall
                                      ?.copyWith(color: Colors.grey[600]),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _controller,
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) => _send(),
                      decoration: const InputDecoration(
                        hintText: 'اكتب رسالتك…',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton(onPressed: _send, icon: const Icon(Icons.send)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _fmtTime(DateTime t) {
    final hh = t.hour.toString().padLeft(2, '0');
    final mm = t.minute.toString().padLeft(2, '0');
    return '$hh:$mm';
  }
}

// ===== نموذج واجهة بسيط لرسائل الشاشة =====
class _UiMessage {
  final String id;
  final String threadId;
  final String senderId;
  final String? body;
  final String? attachmentUrl;
  final DateTime createdAt;

  _UiMessage({
    required this.id,
    required this.threadId,
    required this.senderId,
    required this.body,
    required this.attachmentUrl,
    required this.createdAt,
  });

  bool isMine(String? myId) => myId != null && myId == senderId;

  factory _UiMessage.fromMap(Map<String, dynamic> m) {
    return _UiMessage(
      id: (m['id'] ?? '').toString(),
      threadId: (m['thread_id'] ?? '').toString(),
      senderId: (m['sender_id'] ?? '').toString(),
      body: m['body']?.toString(),
      attachmentUrl: m['attachment_url']?.toString(),
      createdAt: DateTime.parse(m['created_at'].toString()),
    );
  }
}
