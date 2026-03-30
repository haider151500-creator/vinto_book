// lib/screens/chat_thread.dart
import 'package:flutter/material.dart';
import 'package:flutter/services.dart'; // SystemMouseCursors + Clipboard
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../providers/message_provider.dart';

class ChatThreadScreen extends StatefulWidget {
  static const String routeName = '/chat_thread';

  final String threadId;
  final String? otherUserId;
  final String? otherName;

  const ChatThreadScreen({
    super.key,
    required this.threadId,
    this.otherUserId,
    this.otherName,
  });

  /// مُنشئ مريح من RouteSettings
  factory ChatThreadScreen.fromRouteSettings(RouteSettings settings) {
    final args = settings.arguments;
    if (args is Map) {
      final threadId = args['threadId']?.toString();
      if (threadId == null || threadId.isEmpty) {
        throw ArgumentError('threadId is required in route arguments');
      }
      return ChatThreadScreen(
        threadId: threadId,
        otherUserId: args['otherUserId']?.toString(),
        otherName: args['otherName']?.toString(),
      );
    }
    throw ArgumentError('RouteSettings.arguments must be a Map with threadId');
  }

  @override
  State<ChatThreadScreen> createState() => _ChatThreadScreenState();
}

class _ChatThreadScreenState extends State<ChatThreadScreen> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final _sb = Supabase.instance.client;

  String? _titleName;
  String? _avatarUrl;   // دائمًا https إن أمكن
  String? _peerUserId;

  bool _loadingHeader = true;
  int _lastCount = 0; // للتمرير التلقائي عند تغير عدد الرسائل

  @override
  void initState() {
    super.initState();
    _input.addListener(() => setState(() {}));

    // افتح الخيط وابدأ الاشتراك بالرسائل
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final prov = context.read<MessageProvider>();
      await prov.openThread(widget.threadId);
      await _ensurePeerHeader(); // اجلب اسم/صورة الطرف الآخر للعنوان
      _scrollToBottom();
    });
  }

  @override
  void didUpdateWidget(covariant ChatThreadScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.threadId != widget.threadId) {
      final prov = context.read<MessageProvider>();
      prov.openThread(widget.threadId);
      _ensurePeerHeader();
      _scrollToBottom();
    }
  }

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// يحوّل مسار Storage (bucket/path.png) إلى رابط عام https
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
    setState(() => _loadingHeader = true);
    try {
      String? peerId = widget.otherUserId;

      // لو ما وصلنا otherUserId نحاول نجيبه من threads_users (خيط ثنائي)
      if (peerId == null || peerId.isEmpty) {
        final me = _sb.auth.currentUser?.id;
        if (me != null) {
          final tuRows = await _sb
              .from('threads_users')
              .select('user_id')
              .eq('thread_id', widget.threadId)
              .neq('user_id', me)
              .limit(1);
          if (tuRows is List && tuRows.isNotEmpty) {
            peerId = (tuRows.first['user_id'] ?? '').toString();
          }
        }
      }

      _peerUserId = peerId;

      // الاسم الأولوية لـ otherName الممرّرة
      String? name = widget.otherName;

      // إن لم يوجد اسم، جلبه من profiles + تحويل صورة لمسار عام
      if ((name == null || name.trim().isEmpty) &&
          peerId != null &&
          peerId.isNotEmpty) {
        final pRows = await _sb
            .from('profiles')
            .select('name, avatar_url')
            .eq('id', peerId)
            .limit(1);
        if (pRows is List && pRows.isNotEmpty) {
          final m = Map<String, dynamic>.from(pRows.first as Map);
          name = (m['name'] ?? '').toString();
          final raw = (m['avatar_url'] ?? '').toString();
          _avatarUrl = _toPublicUrl(raw) ?? raw;
        }
      }

      setState(() {
        _titleName =
            (name != null && name.trim().isNotEmpty) ? name.trim() : 'المحادثة';
      });
    } catch (_) {
      setState(() {
        _titleName = widget.otherName ?? 'المحادثة';
      });
    } finally {
      if (mounted) setState(() => _loadingHeader = false);
    }
  }

  Future<void> _send() async {
    final text = _input.text.trim();
    if (text.isEmpty) return;
    try {
      final prov = context.read<MessageProvider>();
      await prov.sendMessage(text, threadId: widget.threadId);
      _input.clear();
      _scrollToBottom();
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

  @override
  Widget build(BuildContext context) {
    final prov = context.watch<MessageProvider>();
    final msgs = prov.messages;
    final me = _sb.auth.currentUser?.id;

    // مرِّر تلقائيًا عند تغير عدد الرسائل (Realtime)
    if (msgs.length != _lastCount) {
      _lastCount = msgs.length;
      _scrollToBottom();
    }

    final canSend = _input.text.trim().isNotEmpty;

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          titleSpacing: 0,
          title: Row(
            children: [
              CircleAvatar(
                radius: 18,
                backgroundImage: (_avatarUrl != null && _avatarUrl!.isNotEmpty)
                    ? NetworkImage(_avatarUrl!)
                    : null,
                child: (_avatarUrl == null || _avatarUrl!.isEmpty)
                    ? const Icon(Icons.person_outline)
                    : null,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  _loadingHeader ? '...' : (_titleName ?? 'المحادثة'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
        body: Column(
          children: [
            Expanded(
              child: msgs.isEmpty
                  ? const Center(child: Text('لا توجد رسائل بعد'))
                  : ListView.builder(
                      controller: _scroll,
                      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                      itemCount: msgs.length,
                      itemBuilder: (_, i) {
                        final m = msgs[i];
                        final mine = (me != null && m.senderId == me);
                        return Align(
                          alignment: mine
                              ? Alignment.centerRight // رسائلي يمينًا في RTL
                              : Alignment.centerLeft,
                          child: MouseRegion(
                            cursor: SystemMouseCursors.text,
                            child: GestureDetector(
                              onLongPress: () {
                                final txt = (m.body ?? '').trim();
                                if (txt.isEmpty) return;
                                Clipboard.setData(ClipboardData(text: txt));
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(content: Text('تم النسخ')),
                                );
                              },
                              child: Container(
                                margin: const EdgeInsets.symmetric(vertical: 4),
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 12, vertical: 8),
                                decoration: BoxDecoration(
                                  color: mine
                                      ? Theme.of(context)
                                          .colorScheme
                                          .primary
                                          .withOpacity(.12)
                                      : Colors.grey.shade200,
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    if ((m.attachmentUrl ?? '').isNotEmpty) ...[
                                      Text(
                                        '📎 ${m.attachmentUrl}',
                                        style: const TextStyle(fontSize: 12),
                                      ),
                                      const SizedBox(height: 6),
                                    ],
                                    if ((m.body ?? '').trim().isNotEmpty)
                                      Text(
                                        (m.body ?? '').trim(),
                                        textAlign: mine
                                            ? TextAlign.right
                                            : TextAlign.left,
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
                      controller: _input,
                      mouseCursor: SystemMouseCursors.text,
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
                    mouseCursor: canSend
                        ? SystemMouseCursors.click
                        : SystemMouseCursors.forbidden,
                    onPressed: canSend ? _send : null,
                    icon: const Icon(Icons.send),
                    tooltip: 'إرسال',
                  ),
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
