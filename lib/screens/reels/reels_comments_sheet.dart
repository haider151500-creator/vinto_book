// lib/screens/reels/reels_comments_sheet.dart
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:your_app/widgets/reel_comment_input.dart'; // عدّل المسار إن لزم

/// مساعد سريع لفتح الشيت
Future<void> showReelsCommentsSheet(BuildContext context, {
  required String reelId,
}) {
  return showModalBottomSheet(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    backgroundColor: Theme.of(context).colorScheme.surface,
    showDragHandle: true,
    builder: (_) => ReelsCommentsSheet(reelId: reelId),
  );
}

/// شيت يعرض تعليقات الريل + الردود (مستوى واحد) مع حذف/رد ومنشن
class ReelsCommentsSheet extends StatefulWidget {
  const ReelsCommentsSheet({super.key, required this.reelId});
  final String reelId;

  @override
  State<ReelsCommentsSheet> createState() => _ReelsCommentsSheetState();
}

class _ReelsCommentsSheetState extends State<ReelsCommentsSheet> {
  final _sb = Supabase.instance.client;

  bool _loading = true;
  String? _error;

  /// كل التعليقات (الرئيسية + الردود) لهذا الريل
  List<Map<String, dynamic>> _all = [];

  /// التعليق الذي نرد عليه (اختياري)
  Map<String, dynamic>? _replyTo;

  StreamSubscription<List<Map<String, dynamic>>>? _sub;

  @override
  void initState() {
    super.initState();
    _subscribeComments();
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  void _subscribeComments() {
    setState(() {
      _loading = true;
      _error = null;
    });

    final stream = _sb
        .from('reels_comments')
        .stream(primaryKey: ['id'])
        .eq('reel_id', widget.reelId)
        .order('created_at', ascending: true);

    _sub = stream.listen((rows) {
      setState(() {
        _all = rows.map((e) => Map<String, dynamic>.from(e)).toList();
        _loading = false;
      });
    }, onError: (e) {
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    });
  }

  List<Map<String, dynamic>> get _parents =>
      _all.where((c) => c['parent_id'] == null).toList();

  List<Map<String, dynamic>> repliesOf(String parentId) =>
      _all.where((c) => (c['parent_id']?.toString() == parentId)).toList();

  Future<void> _deleteComment(String commentId) async {
    try {
      await _sb.from('reels_comments').delete().eq('id', commentId);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('تم حذف التعليق')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('تعذّر الحذف: $e')),
      );
    }
  }

  void _setReplyTo(Map<String, dynamic>? comment) {
    setState(() => _replyTo = comment);
  }

  void _openProfile(String userId) {
    try {
      Navigator.of(context).pushNamed('/profile', arguments: {'userId': userId});
    } catch (_) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('مسار الملف الشخصي غير مفعّل بعد')),
      );
    }
  }

  // يحوّل نص المنشن @name:UUID إلى TextSpan قابل للنقر لفتح الملف الشخصي
  InlineSpan _mentionSpan(BuildContext ctx, String display, String userId) {
    final theme = Theme.of(ctx);
    return WidgetSpan(
      baseline: TextBaseline.alphabetic,
      alignment: PlaceholderAlignment.baseline,
      child: InkWell(
        onTap: () => _openProfile(userId),
        borderRadius: BorderRadius.circular(6),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 1),
          child: Text(
            '@$display',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.primary,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }

  /// يعرض النص مع تلوين المنشنات
  Widget _commentRichText(String content) {
    final theme = Theme.of(context);
    final spans = <InlineSpan>[];
    final re = RegExp(r'@([^:\s]+):([0-9a-fA-F-]{36})');
    int last = 0;

    for (final m in re.allMatches(content)) {
      if (m.start > last) {
        spans.add(TextSpan(text: content.substring(last, m.start)));
      }
      final name = m.group(1)!;
      final uid = m.group(2)!;
      spans.add(_mentionSpan(context, name, uid));
      last = m.end;
    }
    if (last < content.length) {
      spans.add(TextSpan(text: content.substring(last)));
    }

    return Text.rich(
      TextSpan(style: theme.textTheme.bodyMedium, children: spans),
    );
  }

  /// بطاقة تعليق واحد (رئيسي أو رد)
  Widget _commentTile(Map<String, dynamic> c, {bool isReply = false}) {
    final me = _sb.auth.currentUser?.id;
    final mine = me != null && (c['author_id']?.toString() == me);
    final content = (c['content'] ?? '').toString();
    final uid = (c['author_id'] ?? '').toString();

    // معلومات الكاتب (اختياريًا من profiles عبر foreign table)
    // إن لم تكن لديك علاقة مباشرة، يمكن أن تجلبها خارجًا وتكاشيها.
    final authorName = (c['author_name'] ?? c['author'] ?? 'مستخدم').toString();
    final avatar = (c['author_avatar'] ?? '').toString();

    return Padding(
      padding: EdgeInsetsDirectional.only(
        start: isReply ? 48 : 12,
        end: 12,
        top: 6,
        bottom: 6,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // آفاتار
          InkWell(
            onTap: () => _openProfile(uid),
            borderRadius: BorderRadius.circular(999),
            child: CircleAvatar(
              radius: 18,
              backgroundImage: avatar.isNotEmpty ? NetworkImage(avatar) : null,
              child: avatar.isEmpty ? const Icon(Icons.person) : null,
            ),
          ),
          const SizedBox(width: 10),

          // محتوى
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // اسم + وقت مبسّط
                Row(
                  children: [
                    Expanded(
                      child: InkWell(
                        onTap: () => _openProfile(uid),
                        child: Text(
                          authorName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      _ago((c['created_at'] ?? '').toString()),
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: Theme.of(context).hintColor,
                          ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),

                // النص مع منشنات
                _commentRichText(content),

                // أزرار صغيرة: رد / حذف (للمالك فقط)
                Row(
                  children: [
                    TextButton.icon(
                      style: TextButton.styleFrom(tapTargetSize: MaterialTapTargetSize.shrinkWrap),
                      onPressed: () => _setReplyTo(c),
                      icon: const Icon(Icons.reply, size: 16),
                      label: const Text('رد'),
                    ),
                    if (mine)
                      TextButton.icon(
                        style: TextButton.styleFrom(tapTargetSize: MaterialTapTargetSize.shrinkWrap),
                        onPressed: () => _confirmDelete(c['id'].toString()),
                        icon: const Icon(Icons.delete_outline, size: 16, color: Colors.red),
                        label: const Text('حذف', style: TextStyle(color: Colors.red)),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmDelete(String id) async {
    final ok = await showDialog<bool>(
          context: context,
          builder: (_) => AlertDialog(
            title: const Text('حذف التعليق'),
            content: const Text('هل تريد حذف هذا التعليق نهائيًا؟'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('إلغاء')),
              FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('حذف')),
            ],
          ),
        ) ??
        false;
    if (!ok) return;
    await _deleteComment(id);
  }

  // تبسيط صياغة الوقت
  String _ago(String iso) {
    try {
      final t = DateTime.parse(iso).toLocal();
      final d = DateTime.now().difference(t);
      if (d.inMinutes < 1) return 'الآن';
      if (d.inMinutes < 60) return '${d.inMinutes}د';
      if (d.inHours < 24) return '${d.inHours}س';
      return '${d.inDays}ي';
    } catch (_) {
      return '';
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    final title = (_replyTo == null)
        ? 'التعليقات'
        : 'الرد على: ${( _replyTo?['content'] ?? '' ).toString().trim()}';

    return SafeArea(
      child: Scaffold(
        backgroundColor: theme.colorScheme.surface,
        appBar: AppBar(
          automaticallyImplyLeading: false,
          title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
          actions: [
            if (_replyTo != null)
              TextButton(
                onPressed: () => _setReplyTo(null),
                child: const Text('إلغاء الرد'),
              ),
            IconButton(
              onPressed: () => Navigator.pop(context),
              icon: const Icon(Icons.close),
              tooltip: 'إغلاق',
            ),
          ],
        ),
        body: Column(
          children: [
            if (_loading)
              const LinearProgressIndicator(minHeight: 2),

            if (_error != null)
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text('خطأ: $_error'),
              ),

            // القائمة
            Expanded(
              child: _parents.isEmpty && !_loading
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          'لا توجد تعليقات بعد',
                          style: theme.textTheme.titleMedium,
                        ),
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.only(bottom: 8),
                      itemCount: _parents.length,
                      itemBuilder: (_, i) {
                        final p = _parents[i];
                        final rid = p['id'].toString();
                        final replies = repliesOf(rid);

                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _commentTile(p, isReply: false),

                            if (replies.isNotEmpty)
                              Padding(
                                padding: const EdgeInsetsDirectional.only(start: 48),
                                child: Column(
                                  children: replies.map((r) => _commentTile(r, isReply: true)).toList(),
                                ),
                              ),
                          ],
                        );
                      },
                    ),
            ),

            // إدخال التعليق
            ReelCommentInput(
              reelId: widget.reelId,
              parentCommentId: _replyTo?['id']?.toString(),
              onSent: (_, __) => _setReplyTo(null),
            ),
          ],
        ),
      ),
    );
  }
}
