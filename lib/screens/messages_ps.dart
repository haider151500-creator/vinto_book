// lib/screens/messages_ps.dart
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../services/thread_service.dart';

class MessagesPsScreen extends StatefulWidget {
  static const route = '/messages_ps';
  const MessagesPsScreen({super.key});

  @override
  State<MessagesPsScreen> createState() => _MessagesPsScreenState();
}

class _MessagesPsScreenState extends State<MessagesPsScreen> {
  late final ThreadService _svc;
  final _controller = TextEditingController();

  // Supabase + Realtime
  final _sb = Supabase.instance.client;
  RealtimeChannel? _channel;

  // تمرير
  final ScrollController _scroll = ScrollController();

  // حالة الخيط والواجهة
  String? _threadId;
  bool _loading = true;
  String? _error;

  // الرسائل المعروضة + منع التكرار
  final List<_UiMessage> _messages = [];
  final Set<String> _msgIds = {};

  // رأس الشاشة (الطرف الآخر)
  String? _peerUserId;
  String? _peerName;
  String? _peerAvatarUrl; // https
  bool _loadingHeader = false;

  @override
  void initState() {
    super.initState();
    _svc = ThreadService(_sb);
    _initThread();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // دعم فتح الشاشة مع arguments: {'threadId': '...', 'otherUserId': '...'}
    final args = ModalRoute.of(context)?.settings.arguments;
    if (args is Map) {
      final tid = args['threadId']?.toString();
      final ouid = args['otherUserId']?.toString();
      if (tid != null && tid.isNotEmpty && tid != _threadId) {
        setState(() {
          _threadId = tid;
          _peerUserId = ouid;
        });
        _reloadForThread(tid);
        _ensurePeerHeader();
      }
    }
  }

  @override
  void dispose() {
    _teardownRealtime();
    _scroll.dispose();
    _controller.dispose();
    super.dispose();
  }

  // ===== Helpers =====

  /// يضمن وجود صف للمستخدم الحالي في profiles (بدون الكتابة فوق اسم موجود إن كان موجودًا)
  Future<void> _ensureCurrentUserProfile() async {
    final user = _sb.auth.currentUser;
    if (user == null) return;

    final existing = await _sb
        .from('profiles')
        .select('id,name,avatar_url')
        .eq('id', user.id)
        .maybeSingle();

    final meta = user.userMetadata ?? const {};
    final metaName = (meta['name'] as String?)?.trim();
    final metaAvatar = (meta['avatar_url'] as String?)?.trim();

    if (existing == null) {
      final insert = <String, dynamic>{'id': user.id};
      // اسم العرض: ميتاداتا أو الإيميل إن أردت (هنا نُفضّل الميتاداتا فقط حتى لا نكتب إيميل كاسم)
      if (metaName != null && metaName.isNotEmpty) insert['name'] = metaName;
      if (metaAvatar != null && metaAvatar.isNotEmpty) {
        insert['avatar_url'] = metaAvatar;
      }
      await _sb.from('profiles').insert(insert);
    } else {
      final currentName = (existing['name'] as String?)?.trim();
      final currentAvatar = (existing['avatar_url'] as String?)?.trim();
      final update = <String, dynamic>{};

      if ((currentName == null || currentName.isEmpty) &&
          (metaName != null && metaName.isNotEmpty)) {
        update['name'] = metaName;
      }
      if (metaAvatar != null &&
          metaAvatar.isNotEmpty &&
          metaAvatar != currentAvatar) {
        update['avatar_url'] = metaAvatar;
      }

      if (update.isNotEmpty) {
        await _sb.from('profiles').update(update).eq('id', user.id);
      }
    }
  }

  String? _publicUrlFromStorage(String? value) {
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
      var peerId = _peerUserId;

      // لو ما عندنا otherUserId، نأتي به من threads_users باستثناء نفسي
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
      _peerUserId = peerId;

      if (peerId != null && peerId.isNotEmpty) {
        final prof = await _sb
            .from('profiles')
            .select('name, avatar_url')
            .eq('id', peerId)
            .maybeSingle();

        if (prof != null) {
          final name = (prof['name'] ?? '').toString().trim();
          final av = (prof['avatar_url'] ?? '').toString().trim();
          setState(() {
            _peerName = name.isNotEmpty ? name : null;
            _peerAvatarUrl = _publicUrlFromStorage(av) ?? (av.isNotEmpty ? av : null);
          });
        }
      }
    } catch (_) {
      // تجاهل الخطأ؛ نُبقي الرأس افتراضيًا
    } finally {
      if (mounted) setState(() => _loadingHeader = false);
    }
  }

  // ===== Init / Load =====

  Future<void> _initThread() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await _ensureCurrentUserProfile();

      final id = await _svc.ensureUserThread();
      setState(() {
        _threadId = id;
      });
      await _reloadForThread(id);
      await _ensurePeerHeader();
    } catch (e) {
      setState(() {
        _error = e.toString();
      });
    } finally {
      if (mounted) {
        setState(() {
          _loading = false;
        });
      }
    }
  }

  Future<void> _reloadForThread(String tid) async {
    await _loadMessages(tid);
    _watchMessages(tid);
  }

  Future<void> _loadMessages(String tid) async {
    final rows = await _sb
        .from('messages')
        .select('id, thread_id, sender_id, body, attachment_url, created_at')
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

  // ===== Realtime (بدون فلتر API، تصفية محلية) =====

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

            if ((row['thread_id'] ?? '').toString() != tid) return;

            final m = _UiMessage.fromMap(row);
            if (_msgIds.contains(m.id)) return; // منع التكرار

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

  // ===== Send =====

  Future<void> _send() async {
    final text = _controller.text.trim();
    if ((_threadId ?? '').isEmpty || text.isEmpty) return;
    try {
      await _svc.sendMessage(threadId: _threadId!, text: text);
      _controller.clear();
      _scrollToBottom(); // سنتلقى INSERT عبر Realtime
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('تم الإرسال')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('خطأ: $e')),
        );
      }
    }
  }

  // ===== Scroll =====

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

  // ===== UI =====

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (_loading) {
      return const Scaffold(
        appBar: AppBar(title: Text('الرسائل')),
        body: Center(child: CircularProgressIndicator()),
      );
    }
    if (_error != null) {
      return Scaffold(
        appBar: AppBar(title: const Text('الرسائل')),
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('تعذّر تهيئة المحادثة', style: theme.textTheme.titleMedium),
              const SizedBox(height: 8),
              Text(_error!, textAlign: TextAlign.center),
              const SizedBox(height: 12),
              ElevatedButton(
                onPressed: _initThread,
                child: const Text('إعادة المحاولة'),
              ),
            ],
          ),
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
                backgroundImage: (_peerAvatarUrl != null && _peerAvatarUrl!.isNotEmpty)
                    ? NetworkImage(_peerAvatarUrl!)
                    : null,
                child: (_peerAvatarUrl == null || _peerAvatarUrl!.isEmpty)
                    ? const Icon(Icons.person_outline)
                    : null,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  _loadingHeader
                      ? '...'
                      : (_peerName?.trim().isNotEmpty ?? false)
                          ? _peerName!.trim()
                          : (_peerUserId ?? 'الرسائل'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
        body: Column(
          children: [
            if ((_threadId ?? '').isNotEmpty) ...[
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
              child: _threadId == null
                  ? const Center(child: Text('لا يوجد خيط مفتوح'))
                  : ListView.builder(
                      controller: _scroll,
                      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                      itemCount: _messages.length,
                      itemBuilder: (_, i) {
                        final m = _messages[i];
                        final mine = m.isMine(_sb.auth.currentUser?.id);

                        return Align(
                          alignment: mine
                              ? Alignment.centerRight // ✅ رسائلي يمينًا في RTL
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
                  IconButton(
                    onPressed: _send,
                    icon: const Icon(Icons.send),
                    tooltip: 'إرسال',
                  )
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

// نموذج واجهة بسيط لرسالة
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
