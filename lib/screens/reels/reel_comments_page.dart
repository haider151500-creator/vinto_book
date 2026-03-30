// lib/screens/reels/reel_comments_page.dart
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../services/reels_service.dart';

/// صفحة تعليقات الريل (مع ردود ومنشن وحذف/تعديل حسب RLS).
/// الاستعمال:
/// Navigator.pushNamed(context, '/reels/comments', arguments: {'reelId': '<ID>'});
class ReelCommentsPage extends StatefulWidget {
  const ReelCommentsPage({super.key});

  @override
  State<ReelCommentsPage> createState() => _ReelCommentsPageState();
}

class _ReelCommentsPageState extends State<ReelCommentsPage> {
  final _svc = ReelsService.I;
  final _inputCtrl = TextEditingController();
  final _editCtrl = TextEditingController();

  String _reelId = '';
  bool _loading = true;
  String? _error;

  // بث رئيسي لتعليقات الريل (بدون الردود)
  StreamSubscription<List<Map<String, dynamic>>>? _mainSub;
  List<Map<String, dynamic>> _comments = [];

  // فتح/إغلاق الردود لكل تعليق
  final Map<String, bool> _expanded = {};

  // كاش للردود لكل تعليق
  final Map<String, List<Map<String, dynamic>>> _replies = {};
  final Map<String, bool> _repliesLoading = {};

  // إذا كنا نرد على تعليق معيّن
  String? _replyToCommentId;

  // وضع تعديل تعليق
  String? _editingCommentId;

  @override
  void initState() {
    super.initState();
    // نحاول قراءة reelId من arguments في أول فريم
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final args = ModalRoute.of(context)?.settings.arguments;
      if (args is Map && args['reelId'] is String) {
        _reelId = args['reelId'] as String;
      }
      _subscribe();
    });
  }

  @override
  void dispose() {
    _mainSub?.cancel();
    _inputCtrl.dispose();
    _editCtrl.dispose();
    super.dispose();
  }

  void _subscribe() {
    if (_reelId.isEmpty) {
      setState(() {
        _loading = false;
        _error = 'reelId غير ممرّر إلى الصفحة';
      });
      return;
    }

    setState(() {
      _loading = true;
      _error = null;
    });

    _mainSub?.cancel();
    _mainSub = _svc.streamComments(_reelId).listen((rows) {
      setState(() {
        _comments = rows; // مرتبة تصاعديًا بالفعل من الخدمة
        _loading = false;
      });
    }, onError: (e) {
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    });
  }

  Future<void> _loadReplies(String parentId) async {
    if (_repliesLoading[parentId] == true) return;
    _repliesLoading[parentId] = true;
    setState(() {});
    try {
      final rows = await _svc.fetchReplies(parentId);
      _replies[parentId] = rows;
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('تعذر جلب الردود: $e')),
      );
    } finally {
      _repliesLoading[parentId] = false;
      if (mounted) setState(() {});
    }
  }

  Future<void> _sendComment() async {
    final text = _inputCtrl.text.trim();
    if (text.isEmpty) return;
    try {
      final mentions = _svc.extractMentionUserIds(text);
      await _svc.addComment(
        reelId: _reelId,
        content: text,
        parentId: _replyToCommentId,
        mentions: mentions,
      );
      _inputCtrl.clear();
      setState(() => _replyToCommentId = null);
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('فشل إضافة التعليق: $e')),
      );
    }
  }

  Future<void> _deleteComment(String commentId) async {
    try {
      await _svc.deleteComment(commentId);
      // البث سيحدّث القائمة تلقائيًا
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('فشل حذف التعليق: $e')),
      );
    }
  }

  Future<void> _startEditComment(Map<String, dynamic> c) async {
    _editingCommentId = c['id'].toString();
    _editCtrl.text = (c['content'] ?? '').toString();
    setState(() {});
  }

  Future<void> _confirmEdit() async {
    final id = _editingCommentId;
    if (id == null) return;
    final newText = _editCtrl.text.trim();
    if (newText.isEmpty) {
      // اعتبرها حذفًا؟
      return;
    }
    try {
      await _svc.updateComment(commentId: id, content: newText);
      _editingCommentId = null;
      _editCtrl.clear();
      setState(() {});
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('فشل تعديل التعليق: $e')),
      );
    }
  }

  Widget _commentTile(Map<String, dynamic> c, {bool isReply = false}) {
    final me = Supabase.instance.client.auth.currentUser?.id;
    final cid = c['id'].toString();
    final uid = (c['author_id'] ?? c['user_id'] ?? '').toString(); // حسب سكيمتك
    final isMine = me != null && me == uid;
    final content = (c['content'] ?? '').toString();
    final createdAt = DateTime.tryParse((c['created_at'] ?? '').toString());

    final meta = Text(
      createdAt == null ? '' : _fmtAgo(createdAt),
      style: TextStyle(
        fontSize: 11,
        color: Theme.of(context).colorScheme.outline,
      ),
    );

    final body = (_editingCommentId == cid)
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: _editCtrl,
                minLines: 1,
                maxLines: 4,
                decoration: const InputDecoration(
                  isDense: true,
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 6),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  FilledButton(
                    onPressed: _confirmEdit,
                    child: const Text('حفظ'),
                  ),
                  const SizedBox(width: 8),
                  TextButton(
                    onPressed: () {
                      _editingCommentId = null;
                      _editCtrl.clear();
                      setState(() {});
                    },
                    child: const Text('إلغاء'),
                  ),
                ],
              ),
            ],
          )
        : SelectableText(content);

    return Container(
      margin: EdgeInsetsDirectional.only(
        start: isReply ? 36 : 0,
        bottom: 10,
      ),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceVariant.withOpacity(.5),
        borderRadius: BorderRadius.circular(12),
      ),
      padding: const EdgeInsets.fromLTRB(12, 10, 8, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // الهيدر (اسم مختصر من الـ uid، عدّل بإحضار name/avatar لو رغبت)
          Row(
            children: [
              CircleAvatar(
                radius: 14,
                child: Text(
                  uid.isEmpty ? '?' : uid.substring(0, 1).toUpperCase(),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  uid.isEmpty ? 'مستخدم' : '@user:${uid.substring(0, 6)}…',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              meta,
              PopupMenuButton<String>(
                onSelected: (v) async {
                  switch (v) {
                    case 'reply':
                      setState(() => _replyToCommentId = isReply ? (c['parent_id']?.toString() ?? '') : cid);
                      // إدراج منشن سريع لصاحب هذا التعليق
                      if (uid.isNotEmpty) {
                        final mention = '@user:$uid ';
                        if (!_inputCtrl.text.contains(mention)) {
                          _inputCtrl.text = '${_inputCtrl.text}$mention';
                          _inputCtrl.selection = TextSelection.fromPosition(
                            TextPosition(offset: _inputCtrl.text.length),
                          );
                        }
                      }
                      break;
                    case 'edit':
                      if (isMine) _startEditComment(c);
                      break;
                    case 'delete':
                      if (isMine) _deleteComment(cid);
                      break;
                  }
                },
                itemBuilder: (_) => <PopupMenuEntry<String>>[
                  const PopupMenuItem(value: 'reply', child: Text('رد')),
                  if (isMine) const PopupMenuItem(value: 'edit', child: Text('تعديل')),
                  if (isMine)
                    const PopupMenuItem(
                      value: 'delete',
                      child: Text('حذف', style: TextStyle(color: Colors.red)),
                    ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 6),
          body,
          if (!isReply) ...[
            const SizedBox(height: 6),
            _repliesSection(cid),
          ],
        ],
      ),
    );
  }

  Widget _repliesSection(String parentId) {
    final expanded = _expanded[parentId] ?? false;
    final loading = _repliesLoading[parentId] == true;
    final replies = _replies[parentId] ?? const <Map<String, dynamic>>[];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        InkWell(
          borderRadius: BorderRadius.circular(6),
          onTap: () async {
            final now = !expanded;
            setState(() => _expanded[parentId] = now);
            if (now && replies.isEmpty) {
              await _loadReplies(parentId);
            }
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(expanded ? Icons.expand_less : Icons.expand_more, size: 18),
                const SizedBox(width: 4),
                Text(
                  expanded ? 'إخفاء الردود' : 'عرض الردود',
                  style: TextStyle(color: Theme.of(context).colorScheme.primary),
                ),
                if (loading) ...[
                  const SizedBox(width: 8),
                  const SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 2)),
                ],
              ],
            ),
          ),
        ),
        if (expanded && !loading)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Column(
              children: replies.map((r) => _commentTile(r, isReply: true)).toList(),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final replying = _replyToCommentId != null && _replyToCommentId!.isNotEmpty;
    return Scaffold(
      appBar: AppBar(
        title: const Text('التعليقات'),
        actions: [
          if (replying)
            TextButton(
              onPressed: () => setState(() => _replyToCommentId = null),
              child: const Text('إلغاء الرد', style: TextStyle(color: Colors.white)),
            ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(child: Text('خطأ: $_error'))
              : Column(
                  children: [
                    Expanded(
                      child: _comments.isEmpty
                          ? const Center(child: Text('لا توجد تعليقات بعد.'))
                          : ListView.builder(
                              padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
                              itemCount: _comments.length,
                              itemBuilder: (_, i) => _commentTile(_comments[i]),
                            ),
                    ),
                    const Divider(height: 1),
                    SafeArea(
                      top: false,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                        child: Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: _inputCtrl,
                                minLines: 1,
                                maxLines: 5,
                                textInputAction: TextInputAction.newline,
                                decoration: InputDecoration(
                                  hintText: replying ? 'اكتب ردّك…' : 'اكتب تعليقًا…',
                                  border: const OutlineInputBorder(),
                                  isDense: true,
                                  suffixIcon: IconButton(
                                    tooltip: 'إدراج منشن يدويًا (الصيغة: @name:USER_ID)',
                                    icon: const Icon(Icons.alternate_email),
                                    onPressed: () {
                                      // مثال سريع لشرح الصيغة للمستخدم
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        const SnackBar(
                                          content: Text('اكتب @name:USER_ID لعمل منشن (بدّل USER_ID بالمعرّف الحقيقي)'),
                                          duration: Duration(seconds: 2),
                                        ),
                                      );
                                    },
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            FilledButton.icon(
                              onPressed: _sendComment,
                              icon: const Icon(Icons.send),
                              label: const Text('إرسال'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
    );
  }

  String _fmtAgo(DateTime t) {
    final d = DateTime.now().difference(t);
    if (d.inMinutes < 1) return 'الآن';
    if (d.inMinutes < 60) return '${d.inMinutes} د';
    if (d.inHours < 24) return '${d.inHours} س';
    return '${d.inDays} يوم';
    // عدّل الشكل حسب رغبتك
  }
}
