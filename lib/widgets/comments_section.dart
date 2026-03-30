// lib/widgets/comments_section.dart
//
// ✅ محدث: يحتوي على Shim لـ VoiceAssistant.instance.speak(text)
// حتى لا يظهر الخطأ "Member not found: instance" عند التشغيل على Chrome.
// لاحقًا يمكنك ربط flutter_tts داخليًا في services/voice_assistant.dart لو أحببت.
//
// ✅ واجهة التعليقات:
// - التعليقات الجذرية فقط في القائمة.
// - أسفل كل تعليق جذر: قسم ردود مصغّر (Indent) يعرض أول ردّين ثم زر "عرض المزيد من الردود" (10 كل ضغطة).
// - زر "ردّ" يملأ خانة الكتابة تلقائيًا بـ @اسم_الشخص ويضبط هدف الرد.
// - كتابة @ تفتح نافذة اقتراحات (profiles) للمنشن.
// - ضغط مطوّل على التعليق/الرد: نسخ النص، تعديل (إن كان لي)، حذف (إن كان لي)، إخفاء من الواجهة.
// - زر سماعة لقراءة آخر 10 عناصر (اختياري).
// - ✅ جديد: النص قابل للطيّ بالضغط عليه (2 سطر) مع زر عرض المزيد/أقل دائم عند تجاوز الأسطر.
// - ✅ جديد: اقتراحات @ تظهر حتى لو لم تكتب أي حرف بعد @ (أصدقاء ثم غرباء ثم صفحات).
// - ✅ جديد: مربّع حوار تعديل التعليق يدعم اقتراحات @ كذلك.
//
// ملاحظة: يتطلب هذا المزود المحدّث CommentsProvider (الإصدار المتشعّب) الذي يوفّر:
//   fetchRoots, loadMoreOlderRoots, fetchInitialReplies, loadMoreReplies,
//   rootCommentsOf(postId), repliesOf(parentId), hasMoreReplies(parentId),
//   updateCommentText, deleteComment, addComment (مع parentId اختياري).

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/gestures.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../providers/comments_provider.dart';

// ===== Shim للصوت (يتفادى الخطأ) =====
class VoiceAssistant {
  VoiceAssistant._();
  static final VoiceAssistant instance = VoiceAssistant._();

  Future<void> speak(String text) async {
    // ignore: avoid_print
    print('[VoiceAssistant] speak: $text');
  }
}

class CommentBar extends StatelessWidget {
  final String postId;
  const CommentBar({super.key, required this.postId});

  bool _isUuid(String s) {
    final re = RegExp(
      r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[1-5][0-9a-fA-F]{3}-[89abAB][0-9a-fA-F]{3}-[0-9a-fA-F]{12}$',
    );
    return re.hasMatch(s);
  }

  @override
  Widget build(BuildContext context) {
    final ok = _isUuid(postId);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: SizedBox(
          width: double.infinity,
          height: 44,
          child: OutlinedButton.icon(
            icon: const Icon(Icons.comment),
            label: const Text(
              'أضف تعليق',
              style: TextStyle(color: Colors.black, fontWeight: FontWeight.w600),
            ),
            onPressed: ok
                ? () {
                    Navigator.of(context)
                        .pushNamed('/posts/comments', arguments: postId);
                  }
                : () {
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                      content: Text('لا يمكن فتح التعليقات: postId غير صالح.'),
                    ));
                  },
          ),
        ),
      ),
    );
  }
}

class PostCommentsScreen extends StatefulWidget {
  final String postId;
  const PostCommentsScreen({super.key, required this.postId});

  @override
  State<PostCommentsScreen> createState() => _PostCommentsScreenState();
}

class _PostCommentsScreenState extends State<PostCommentsScreen> {
  // خانة الكتابة الرئيسية
  final _ctrl = TextEditingController();
  final _focus = FocusNode();

  bool _initialLoaded = false;

  // هدف الردّ الحالي (إن وُجد)
  String? _replyToCommentId;
  String? _replyToAuthorName;

  // إخفاء محلي (لا يحذف من القاعدة)
  final Set<String> _hiddenIds = {};

  String get _postId => widget.postId;
  bool get _loggedIn => Supabase.instance.client.auth.currentUser?.id != null;

  static final _uuidRe = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[1-5][0-9a-fA-F]{3}-[89abAB][0-9a-fA-F]{3}-[0-9a-fA-F]{12}$',
  );
  bool get _postOk => _uuidRe.hasMatch(_postId);

  // ===== منشن Overlay =====
  OverlayEntry? _mentionsOverlay;
  final _mentionsDebounce = const Duration(milliseconds: 120);
  Timer? _mentionsTimer;
  String _mentionsQuery = '';
  List<Map<String, String>> _mentionResults = [];

  final _sb = Supabase.instance.client;

  @override
  void initState() {
    super.initState();
    _ctrl.addListener(_onComposerChanged);

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final prov = context.read<CommentsProvider>();
      if (_postOk) {
        prov.subscribe(_postId);
        await prov.fetchRoots(_postId);
      }
      if (mounted) setState(() => _initialLoaded = true);
    });
  }

  @override
  void dispose() {
    _ctrl.removeListener(_onComposerChanged);
    _mentionsTimer?.cancel();
    _removeMentionsOverlay();
    _focus.dispose();

    if (_postOk) {
      context.read<CommentsProvider>().unsubscribe(_postId);
    }
    _ctrl.dispose();
    super.dispose();
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  // ===== فتح ملف مستخدم عبر @username =====
  Future<void> _openProfileByUsername(String username) async {
    try {
      Map<String, dynamic>? row = await _sb
          .from('profiles')
          .select('id, username')
          .eq('username', username)
          .maybeSingle();

      if (row == null) {
        final list = await _sb
            .from('profiles')
            .select('id, username')
            .ilike('username', '%$username%')
            .limit(1);
        if (list is List && list.isNotEmpty) {
          row = (list.first as Map<String, dynamic>);
        }
      }

      if (!mounted) return;
      if (row != null && row['id'] != null) {
        final uid = row['id'].toString();
        Navigator.of(context).pushNamed('/profile', arguments: uid).catchError((_) {
          Navigator.of(context).pushNamed('/profiles', arguments: uid).catchError((_) {
            _snack('مسار الملف الشخصي غير مُسجّل.');
          });
        });
      } else {
        _snack('لم يتم العثور على المستخدم @$username');
      }
    } catch (_) {
      _snack('تعذّر فتح الملف الشخصي لـ @$username');
    }
  }

  // ===== منشن (@) =====
  void _onComposerChanged() {
    final text = _ctrl.text;
    final idx = text.lastIndexOf('@');
    if (idx >= 0) {
      final after = text.substring(idx + 1);
      if (after.contains(' ') || after.contains('\n')) {
        _removeMentionsOverlay();
        return;
      }
      _mentionsQuery = after.trim(); // قد تكون فارغة — مطلوب
      _debouncedFetchMentions();
    } else {
      _removeMentionsOverlay();
    }
    setState(() {}); // لتحديث زر الإرسال
  }

  void _debouncedFetchMentions() {
    _mentionsTimer?.cancel();
    _mentionsTimer = Timer(_mentionsDebounce, () async {
      if (!_focus.hasFocus) {
        _removeMentionsOverlay();
        return;
      }
      final prov = context.read<CommentsProvider>();
      // جرّب المزوّد أولًا
      List<Map<String, String>> rows = await prov.searchMentionCandidates(_mentionsQuery);
      // إن لم يُرجع شيئًا، استخدم استعلام مباشر (fallback)
      if (rows.isEmpty) {
        rows = await _searchMentionsDirect(_mentionsQuery);
      }
      _mentionResults = rows;
      if (rows.isEmpty) {
        _removeMentionsOverlay();
      } else {
        _showMentionsOverlay();
      }
    });
  }

  // ===== بحث مباشر في Supabase عندما يكون المزوّد لا يُرجع نتائج عند q فارغة =====
  Future<List<Map<String, String>>> _searchMentionsDirect(String q) async {
    final me = _sb.auth.currentUser?.id;
    final qLike = '%${q.trim()}%';
    final out = <Map<String, String>>[];
    final friendIds = <String>{};

    if (me != null) {
      try {
        final fs = await _sb
            .from('friends')
            .select('user_id, friend_id, status')
            .or('user_id.eq.$me,friend_id.eq.$me')
            .limit(2000);
        if (fs is List) {
          for (final r in fs) {
            final st = (r['status'] ?? '').toString().toLowerCase();
            final u1 = (r['user_id'] ?? '').toString();
            final u2 = (r['friend_id'] ?? '').toString();
            if (st == 'friends' || st == 'accepted' || st == 'approved') {
              final other = u1 == me ? u2 : (u2 == me ? u1 : null);
              if (other != null && other.isNotEmpty) friendIds.add(other);
            }
          }
        }
      } catch (_) {
        try {
          final fs = await _sb
              .from('friendships')
              .select('a_id,b_id,status')
              .or('a_id.eq.$me,b_id.eq.$me')
              .limit(2000);
          if (fs is List) {
            for (final r in fs) {
              final st = (r['status'] ?? '').toString().toLowerCase();
              final a = (r['a_id'] ?? '').toString();
              final b = (r['b_id'] ?? '').toString();
              if (st == 'friends' || st == 'accepted' || st == 'approved') {
                final other = a == me ? b : (b == me ? a : null);
                if (other != null && other.isNotEmpty) friendIds.add(other);
              }
            }
          }
        } catch (_) {}
      }
    }

    // users
    try {
      final rs = await _sb
          .from('profiles')
          .select('id, username, full_name, name, avatar_url')
          .or('username.ilike.$qLike,full_name.ilike.$qLike,name.ilike.$qLike')
          .limit(50);
      if (rs is List) {
        for (final r in rs) {
          final id = (r['id'] ?? '').toString();
          final username = (r['username'] ?? '').toString();
          final name = ((r['full_name'] ?? r['name']) ?? '').toString();
          final avatar = (r['avatar_url'] ?? '').toString();
          final uname = username.isNotEmpty ? username : name.replaceAll(' ', '');
          final isFriend = friendIds.contains(id);
          out.add({
            'id': id,
            'name': name.isNotEmpty ? name : uname,
            'username': uname,
            'avatar_url': avatar,
            'type': isFriend ? 'friend' : 'user',
          });
        }
      }
    } catch (_) {}

    // pages
    try {
      final rs = await _sb
          .from('pages')
          .select('id, username, name, title, avatar_url')
          .or('username.ilike.$qLike,name.ilike.$qLike,title.ilike.$qLike')
          .limit(30);
      if (rs is List) {
        for (final r in rs) {
          final id = (r['id'] ?? '').toString();
          final username = (r['username'] ?? '').toString();
          final name = (r['name'] ?? r['title'] ?? '').toString();
          final avatar = (r['avatar_url'] ?? '').toString();
          final uname = username.isNotEmpty ? username : name.replaceAll(' ', '');
          out.add({
            'id': id,
            'name': name.isNotEmpty ? name : uname,
            'username': uname,
            'avatar_url': avatar,
            'type': 'page',
          });
        }
      }
    } catch (_) {}

    // sort
    final ql = q.trim().toLowerCase();
    int s(String v) => v.toLowerCase().startsWith(ql) ? 0 : 1;
    out.sort((a, b) {
      int g(String t) => t == 'friend' ? 0 : (t == 'user' ? 1 : 2);
      final c = g(a['type'] ?? '').compareTo(g(b['type'] ?? ''));
      if (c != 0) return c;
      final sa = s(a['username'] ?? '') + s(a['name'] ?? '');
      final sb = s(b['username'] ?? '') + s(b['name'] ?? '');
      if (sa != sb) return sa - sb;
      return (a['username'] ?? '').length.compareTo((b['username'] ?? '').length);
    });

    return out.take(40).toList();
  }

  void _showMentionsOverlay() {
    _removeMentionsOverlay();

    final overlay = Overlay.of(context);
    if (overlay == null) return;

    _mentionsOverlay = OverlayEntry(
      builder: (ctx) => Positioned(
        left: 12,
        right: 12,
        bottom: 100,
        child: Material(
          elevation: 8,
          borderRadius: BorderRadius.circular(12),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 280),
            child: ListView.separated(
              shrinkWrap: true,
              padding: const EdgeInsets.all(8),
              itemCount: _mentionResults.length,
              separatorBuilder: (_, __) => const Divider(height: 1),
              itemBuilder: (_, i) {
                final m = _mentionResults[i];
                final name = (m['name'] ?? 'مستخدم');
                final avatar = (m['avatar_url'] ?? '').trim();
                final uname = (m['username'] ?? name).trim();
                final type = (m['type'] ?? 'user');
                final badgeColor = type == 'friend'
                    ? Colors.green
                    : type == 'user'
                        ? Colors.blueGrey
                        : Colors.deepPurple;
                final badgeText = type == 'friend' ? 'صديق' : type == 'user' ? 'مستخدم' : 'صفحة';

                return ListTile(
                  dense: true,
                  leading: CircleAvatar(
                    backgroundImage: avatar.isNotEmpty ? NetworkImage(avatar) : null,
                    child: avatar.isEmpty ? const Icon(Icons.person, size: 18) : null,
                  ),
                  title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text('@$uname', maxLines: 1, overflow: TextOverflow.ellipsis),
                  trailing: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: badgeColor.withOpacity(.12),
                      border: Border.all(color: badgeColor, width: 1),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(badgeText, style: TextStyle(color: badgeColor, fontSize: 11)),
                  ),
                  onTap: () => _insertMention(uname),
                );
              },
            ),
          ),
        ),
      ),
    );

    overlay.insert(_mentionsOverlay!);
  }

  void _removeMentionsOverlay() {
    _mentionsOverlay?.remove();
    _mentionsOverlay = null;
  }

  void _insertMention(String nameOrUsername) {
    // استبدل آخر @query بـ @username
    final text = _ctrl.text;
    final idx = text.lastIndexOf('@');
    if (idx >= 0) {
      final newText = text.substring(0, idx) + '@$nameOrUsername ';
      _ctrl.value = TextEditingValue(
        text: newText,
        selection: TextSelection.collapsed(offset: newText.length),
      );
    }
    _removeMentionsOverlay();
    _focus.requestFocus();
  }

  // ===== إرسال تعليق/رد =====
  Future<void> _send() async {
    final txt = _ctrl.text.trim();
    if (txt.isEmpty) return;

    if (!_loggedIn) {
      _snack('سجّل الدخول أولاً.');
      return;
    }
    if (!_postOk) {
      _snack('لا يمكن الإرسال: post_id غير صالح.');
      return;
    }

    try {
      await context.read<CommentsProvider>().addComment(
            postId: _postId,
            body: txt,
            parentId: _replyToCommentId,
          );
      _ctrl.clear();
      setState(() {
        _replyToCommentId = null;
        _replyToAuthorName = null;
      });
    } catch (e) {
      _snack('تعذّر إرسال التعليق: $e');
    }
  }

  Future<void> _editComment(Comment c) async {
    final newText = await showDialog<String>(
      context: context,
      builder: (_) => _MentionEditCommentDialog(initial: c.body),
    );

    if (newText == null || newText.trim() == c.body.trim()) return;
    try {
      await context.read<CommentsProvider>().updateCommentText(_postId, c.id, newText.trim());
    } catch (e) {
      _snack('تعذّر التعديل: $e');
    }
  }

  // عند الضغط على "ردّ" في تعليق معيّن
  void _startReply(Comment c) {
    setState(() {
      _replyToCommentId = c.id;
      _replyToAuthorName =
          (c.userName == null || c.userName!.trim().isEmpty) ? 'مستخدم' : c.userName!.trim();
    });

    // أدرج @الاسم تلقائيًا في خانة الكتابة
    final name = _replyToAuthorName!;
    final prefix = _ctrl.text;
    final needsSpace = prefix.isNotEmpty && !prefix.endsWith(' ');
    final text = '${needsSpace ? '$prefix ' : prefix}@$name ';
    _ctrl.value = TextEditingValue(text: text, selection: TextSelection.collapsed(offset: text.length));
    _focus.requestFocus();

    // حمّل أول ردّين لهذا التعليق لو لم تُحمّل
    context.read<CommentsProvider>().fetchInitialReplies(c.id);
  }

  void _openUserProfile(String? userId) {
    if (userId == null || userId.isEmpty) return;
    Navigator.of(context).pushNamed('/profile', arguments: userId).catchError((_) {
      Navigator.of(context).pushNamed('/profiles', arguments: userId).catchError((_) {
        _snack('مسار الملف الشخصي غير مُسجّل.');
      });
    });
  }

  void _speakComments(List<Comment> roots, CommentsProvider prov) {
    final parts = <String>[];
    final limited = roots.take(10).toList();
    for (final c in limited) {
      final name = (c.userName ?? "مستخدم").trim();
      final body = c.body.trim();
      if (body.isEmpty) continue;
      parts.add('$name قال: $body');
      final replies = prov.repliesOf(c.id);
      for (final r in replies.take(2)) {
        final rn = (r.userName ?? 'مستخدم').trim();
        final rb = r.body.trim();
        if (rb.isNotEmpty) parts.add('رد من $rn: $rb');
      }
    }
    if (roots.length > 10) parts.add('و المزيد من التعليقات');
    final text = parts.join('. ثم ');
    if (text.isNotEmpty) VoiceAssistant.instance.speak(text);
  }

  // قائمة الخيارات عند الضغط مطوّل
  void _showCommentMenu(Comment c, {required bool isMine}) async {
    final result = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (_) => SafeArea(
        child: Directionality(
          textDirection: TextDirection.rtl,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.copy),
                title: const Text('نسخ النص'),
                onTap: () => Navigator.pop(context, 'copy'),
              ),
              if (isMine)
                ListTile(
                  leading: const Icon(Icons.edit_outlined),
                  title: const Text('تعديل'),
                  onTap: () => Navigator.pop(context, 'edit'),
                ),
              if (isMine)
                ListTile(
                  leading: const Icon(Icons.delete_outline),
                  title: const Text('حذف'),
                  onTap: () => Navigator.pop(context, 'delete'),
                ),
              ListTile(
                leading: const Icon(Icons.hide_source),
                title: const Text('إخفاء من الواجهة'),
                onTap: () => Navigator.pop(context, 'hide'),
              ),
            ],
          ),
        ),
      ),
    );

    if (result == 'copy') {
      await Clipboard.setData(ClipboardData(text: c.body));
      _snack('تم النسخ');
    } else if (result == 'edit') {
      _editComment(c);
    } else if (result == 'delete') {
      try {
        await context.read<CommentsProvider>().deleteComment(_postId, c.id);
      } catch (e) {
        _snack('تعذّر الحذف: $e');
      }
    } else if (result == 'hide') {
      setState(() {
        _hiddenIds.add(c.id);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final prov = context.watch<CommentsProvider>();
    final roots = _postOk
        ? prov.rootCommentsOf(_postId).where((c) => !_hiddenIds.contains(c.id)).toList()
        : const <Comment>[];

    final canSendMain = _loggedIn && _postOk && _ctrl.text.trim().isNotEmpty;

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('التعليقات'),
          actions: [
            if (roots.isNotEmpty)
              IconButton(
                tooltip: 'قراءة التعليقات',
                icon: const Icon(Icons.volume_up),
                onPressed: () => _speakComments(roots, prov),
              ),
          ],
        ),
        body: Column(
          children: [
            if (!_postOk)
              const Padding(
                padding: EdgeInsets.all(12),
                child: Text(
                  'لا يمكن عرض/إرسال التعليقات: post_id غير صالح.',
                  style: TextStyle(color: Colors.red),
                ),
              ),
            Expanded(
              child: (!_initialLoaded && prov.loading)
                  ? const Center(child: CircularProgressIndicator())
                  : roots.isEmpty
                      ? const Center(child: Text('لا توجد تعليقات بعد.'))
                      : ListView.separated(
                          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                          itemCount: roots.length,
                          separatorBuilder: (_, __) => const Divider(height: 1),
                          itemBuilder: (_, i) {
                            final c = roots[i];
                            final meId = Supabase.instance.client.auth.currentUser?.id;
                            final isMine = meId == c.userId;
                            return _CommentTile(
                              comment: c,
                              isMine: isMine,
                              timeAgo: prov.timeAgo(c.createdAt),
                              onReply: () => _startReply(c),
                              onLongPress: () => _showCommentMenu(c, isMine: isMine),
                              onOpenProfile: () => _openUserProfile(c.userId),
                              onOpenMention: _openProfileByUsername,
                              repliesBuilder: _RepliesSection(parent: c),
                            );
                          },
                        ),
            ),

            if (_replyToCommentId != null)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                color: Theme.of(context).colorScheme.surfaceVariant,
                child: Row(
                  children: [
                    const Icon(Icons.subdirectory_arrow_left),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'أنت ترد على: ${_replyToAuthorName ?? 'مستخدم'}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    TextButton(
                      onPressed: () => setState(() {
                        _replyToCommentId = null;
                        _replyToAuthorName = null;
                      }),
                      child: const Text('إلغاء'),
                    ),
                  ],
                ),
              ),

            // Composer الرئيسي
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _ctrl,
                        focusNode: _focus,
                        decoration: const InputDecoration(
                          hintText: 'اكتب تعليقك... (يدعم @)',
                          border: OutlineInputBorder(),
                        ),
                        minLines: 1,
                        maxLines: 6,
                        onSubmitted: (_) => _send(),
                      ),
                    ),
                    const SizedBox(width: 8),
                    SizedBox(
                      height: 44,
                      child: ElevatedButton(
                        onPressed: canSendMain ? _send : null,
                        child: const Text('إرسال'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ===== عنصر عرض تعليق مع ردود =====
class _CommentTile extends StatelessWidget {
  final Comment comment;
  final bool isMine;
  final String timeAgo;
  final VoidCallback onReply;
  final VoidCallback onLongPress;
  final VoidCallback onOpenProfile;
  final void Function(String username) onOpenMention;
  final Widget repliesBuilder;

  const _CommentTile({
    required this.comment,
    required this.isMine,
    required this.timeAgo,
    required this.onReply,
    required this.onLongPress,
    required this.onOpenProfile,
    required this.onOpenMention,
    required this.repliesBuilder,
  });

  @override
  Widget build(BuildContext context) {
    final avatarUrl = (comment.userAvatarUrl ?? '').trim();
    final name =
        (comment.userName ?? '').trim().isEmpty ? 'مستخدم' : comment.userName!.trim();

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: GestureDetector(
        onLongPress: onLongPress,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            GestureDetector(
              onTap: onOpenProfile,
              child: CircleAvatar(
                radius: 20,
                backgroundImage: avatarUrl.isNotEmpty ? NetworkImage(avatarUrl) : null,
                child: avatarUrl.isEmpty ? const Icon(Icons.person, size: 20) : null,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: InkWell(
                          onTap: onOpenProfile,
                          child: Text(name, style: const TextStyle(fontWeight: FontWeight.w700)),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(timeAgo, style: Theme.of(context).textTheme.bodySmall),
                      if (isMine) const SizedBox(width: 8),
                      if (isMine)
                        const Icon(Icons.verified, size: 16, color: Colors.greenAccent),
                    ],
                  ),
                  const SizedBox(height: 4),
                  _ExpandableMentionText(
                    text: comment.body,
                    trimLines: 2,
                    style: const TextStyle(),
                    onTapMention: onOpenMention,
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      TextButton.icon(
                        onPressed: onReply,
                        icon: const Icon(Icons.reply, size: 18),
                        label: const Text('رد'),
                        style: TextButton.styleFrom(padding: EdgeInsets.zero),
                      ),
                    ],
                  ),
                  repliesBuilder,
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ===== قسم الردود لكل تعليق =====
class _RepliesSection extends StatelessWidget {
  final Comment parent;
  const _RepliesSection({required this.parent});

  @override
  Widget build(BuildContext context) {
    final prov = context.watch<CommentsProvider>();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      prov.fetchInitialReplies(parent.id);
    });

    final replies = prov.repliesOf(parent.id);
    final hasMore = prov.hasMoreReplies(parent.id);
    final meId = Supabase.instance.client.auth.currentUser?.id;
    final parentState = context.findAncestorStateOfType<_PostCommentsScreenState>();

    if (replies.isEmpty && !hasMore) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.only(right: 32, top: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final r in replies)
            _ReplyTile(
              r: r,
              timeAgo: prov.timeAgo(r.createdAt),
              isMine: meId == r.userId,
              onOpenMention: (uname) => parentState?._openProfileByUsername(uname),
            ),
          if (hasMore)
            TextButton(
              onPressed: () => prov.loadMoreReplies(parent.id),
              child: const Text('عرض المزيد من الردود'),
            ),
        ],
      ),
    );
  }
}

class _ReplyTile extends StatelessWidget {
  final Comment r;
  final String timeAgo;
  final bool isMine;
  final void Function(String username) onOpenMention;

  const _ReplyTile({
    required this.r,
    required this.timeAgo,
    required this.isMine,
    required this.onOpenMention,
  });

  @override
  Widget build(BuildContext context) {
    final avatar = (r.userAvatarUrl ?? '').trim();
    final name = (r.userName ?? '').trim().isEmpty ? 'مستخدم' : r.userName!.trim();
    final parentState = context.findAncestorStateOfType<_PostCommentsScreenState>();

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: GestureDetector(
        onLongPress: () => parentState?._showCommentMenu(r, isMine: isMine),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            CircleAvatar(
              radius: 16,
              backgroundImage: avatar.isNotEmpty ? NetworkImage(avatar) : null,
              child: avatar.isEmpty ? const Icon(Icons.person, size: 16) : null,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surfaceVariant.withOpacity(.5),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            name,
                            style: const TextStyle(
                                fontWeight: FontWeight.w700, fontSize: 13),
                          ),
                        ),
                        Text(timeAgo, style: Theme.of(context).textTheme.bodySmall),
                      ],
                    ),
                    const SizedBox(height: 4),
                    _ExpandableMentionText(
                      text: r.body,
                      trimLines: 2,
                      style: const TextStyle(fontSize: 13),
                      onTapMention: onOpenMention,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ====== نص قابل للطي + إشارات @username قابلة للنقر ======
class _ExpandableMentionText extends StatefulWidget {
  final String text;
  final int trimLines;
  final TextStyle? style;
  final void Function(String username) onTapMention;

  const _ExpandableMentionText({
    required this.text,
    required this.trimLines,
    required this.onTapMention,
    this.style,
  });

  @override
  State<_ExpandableMentionText> createState() => _ExpandableMentionTextState();
}

class _ExpandableMentionTextState extends State<_ExpandableMentionText> {
  bool _expanded = false;
  bool _exceeds = false;

  // نسخة النمط الأدق من PostCard:
  // - لا يسبق @ محرف كلمة
  // - طول 2..32
  // - لا يتبع @ اسم المنشن محرف كلمة
  final RegExp _mentionRx =
      RegExp(r'(?<![\w\u0600-\u06FF])@([A-Za-z0-9_.\-\u0600-\u06FF]{2,32})(?![\w\u0600-\u06FF])');

  List<TextSpan> _buildSpans(BuildContext context) {
    final List<TextSpan> spans = [];
    final text = widget.text;
    int last = 0;

    for (final m in _mentionRx.allMatches(text)) {
      if (m.start > last) {
        spans.add(TextSpan(text: text.substring(last, m.start), style: widget.style));
      }
      final uname = m.group(1)!;
      final Color linkColor = Theme.of(context).colorScheme.primary;

      spans.add(
        TextSpan(
          text: '@$uname',
          style: widget.style?.copyWith(
                color: linkColor,
                fontWeight: FontWeight.w600,
              ) ??
              TextStyle(color: linkColor, fontWeight: FontWeight.w600),
          recognizer: TapGestureRecognizer()..onTap = () => widget.onTapMention(uname),
        ),
      );
      last = m.end;
    }

    if (last < text.length) {
      spans.add(TextSpan(text: text.substring(last), style: widget.style));
    }
    return spans;
  }

  void _measureExceeds(BoxConstraints cons) {
    final tp = TextPainter(
      text: TextSpan(text: widget.text, style: widget.style),
      maxLines: widget.trimLines,
      textDirection: TextDirection.rtl,
      ellipsis: '…',
    )..layout(maxWidth: cons.maxWidth);

    final exceeds = tp.didExceedMaxLines;
    if (exceeds != _exceeds) {
      setState(() => _exceeds = exceeds);
    }
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (ctx, cons) {
      _measureExceeds(cons);

      final rich = Text.rich(
        TextSpan(children: _buildSpans(context)),
        maxLines: _expanded ? null : widget.trimLines,
        overflow: _expanded ? TextOverflow.visible : TextOverflow.ellipsis,
        textAlign: TextAlign.start,
      );

      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          GestureDetector(
            onTap: () => setState(() => _expanded = !_expanded), // ✅ الضغط على النص يبدّل
            child: rich,
          ),
          if (_exceeds)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton(
                onPressed: () => setState(() => _expanded = !_expanded),
                child: Text(_expanded ? 'عرض أقل' : 'عرض المزيد'),
              ),
            ),
        ],
      );
    });
  }
}

// ====== حوار تعديل التعليق مع اقتراحات @ ======
class _MentionEditCommentDialog extends StatefulWidget {
  final String initial;
  const _MentionEditCommentDialog({required this.initial});

  @override
  State<_MentionEditCommentDialog> createState() => _MentionEditCommentDialogState();
}

class _MentionEditCommentDialogState extends State<_MentionEditCommentDialog> {
  final _sb = Supabase.instance.client;
  late final TextEditingController _ctrl;
  final _focus = FocusNode();

  OverlayEntry? _overlay;
  Timer? _timer;
  final _debounce = const Duration(milliseconds: 140);
  String _q = '';
  List<_Row> _rows = [];

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.initial);
    _ctrl.addListener(_onChanged);
    _focus.addListener(() {
      if (!_focus.hasFocus) _removeOverlay();
    });
  }

  @override
  void dispose() {
    _ctrl.removeListener(_onChanged);
    _timer?.cancel();
    _removeOverlay();
    _focus.dispose();
    _ctrl.dispose();
    super.dispose();
  }

  void _onChanged() {
    final t = _ctrl.text;
    final at = t.lastIndexOf('@');
    if (at >= 0) {
      final after = t.substring(at + 1);
      if (after.contains(' ') || after.contains('\n')) {
        _removeOverlay();
        _q = '';
      } else {
        _q = after.trim();
        _debounced();
      }
    } else {
      _q = '';
      _removeOverlay();
    }
    setState(() {});
  }

  void _debounced() {
    _timer?.cancel();
    _timer = Timer(_debounce, () async {
      if (!_focus.hasFocus) {
        _removeOverlay();
        return;
      }
      _rows = await _search(_q);
      if (!mounted) return;
      if (_rows.isEmpty) {
        _removeOverlay();
      } else {
        _showOverlay();
      }
    });
  }

  void _showOverlay() {
    _removeOverlay();
    final overlay = Overlay.of(context);
    if (overlay == null) return;

    _overlay = OverlayEntry(
      builder: (_) => Positioned(
        left: 24, right: 24, bottom: 180,
        child: Material(
          elevation: 12,
          borderRadius: BorderRadius.circular(12),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 320),
            child: ListView.separated(
              padding: const EdgeInsets.all(8),
              itemCount: _rows.length,
              separatorBuilder: (_, __) => const Divider(height: 1),
              itemBuilder: (_, i) {
                final m = _rows[i];
                final color = m.type == 'friend'
                    ? Colors.green
                    : m.type == 'user'
                        ? Colors.blueGrey
                        : Colors.deepPurple;
                return ListTile(
                  dense: true,
                  leading: CircleAvatar(
                    backgroundImage: m.avatarUrl != null ? NetworkImage(m.avatarUrl!) : null,
                    child: m.avatarUrl == null ? const Icon(Icons.person, size: 18) : null,
                  ),
                  title: Text(m.name.isEmpty ? '@${m.username}' : m.name,
                      maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text('@${m.username}', maxLines: 1, overflow: TextOverflow.ellipsis),
                  trailing: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: color.withOpacity(.12),
                      border: Border.all(color: color),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(m.type == 'page' ? 'صفحة' : (m.type == 'friend' ? 'صديق' : 'مستخدم'),
                        style: TextStyle(color: color, fontSize: 11)),
                  ),
                  onTap: () => _insert(m.username),
                );
              },
            ),
          ),
        ),
      ),
    );

    overlay.insert(_overlay!);
  }

  void _removeOverlay() {
    _overlay?.remove();
    _overlay = null;
  }

  void _insert(String username) {
    final t = _ctrl.text;
    final at = t.lastIndexOf('@');
    if (at >= 0) {
      final nt = t.substring(0, at) + '@$username ';
      _ctrl.value = TextEditingValue(text: nt, selection: TextSelection.collapsed(offset: nt.length));
    }
    _removeOverlay();
    _focus.requestFocus();
  }

  Future<List<_Row>> _search(String q) async {
    final me = _sb.auth.currentUser?.id;
    final like = '%${q.trim()}%';
    final out = <_Row>[];
    final friendIds = <String>{};

    if (me != null) {
      try {
        final fs = await _sb
            .from('friends')
            .select('user_id, friend_id, status')
            .or('user_id.eq.$me,friend_id.eq.$me')
            .limit(2000);
        if (fs is List) {
          for (final r in fs) {
            final st = (r['status'] ?? '').toString().toLowerCase();
            final u1 = (r['user_id'] ?? '').toString();
            final u2 = (r['friend_id'] ?? '').toString();
            if (st == 'friends' || st == 'accepted' || st == 'approved') {
              final other = u1 == me ? u2 : (u2 == me ? u1 : null);
              if (other != null && other.isNotEmpty) friendIds.add(other);
            }
          }
        }
      } catch (_) {
        try {
          final fs = await _sb
              .from('friendships')
              .select('a_id,b_id,status')
              .or('a_id.eq.$me,b_id.eq.$me')
              .limit(2000);
          if (fs is List) {
            for (final r in fs) {
              final st = (r['status'] ?? '').toString().toLowerCase();
              final a = (r['a_id'] ?? '').toString();
              final b = (r['b_id'] ?? '').toString();
              if (st == 'friends' || st == 'accepted' || st == 'approved') {
                final other = a == me ? b : (b == me ? a : null);
                if (other != null && other.isNotEmpty) friendIds.add(other);
              }
            }
          }
        } catch (_) {}
      }
    }

    // users
    try {
      final rs = await _sb
          .from('profiles')
          .select('id, username, full_name, name, avatar_url')
          .or('username.ilike.$like,full_name.ilike.$like,name.ilike.$like')
          .limit(50);
      if (rs is List) {
        for (final r in rs) {
          final id = (r['id'] ?? '').toString();
          final username = (r['username'] ?? '').toString();
          final name = ((r['full_name'] ?? r['name']) ?? '').toString();
          final avatar = (r['avatar_url'] ?? '').toString();
          final u = username.isNotEmpty ? username : name.replaceAll(' ', '');
          final type = friendIds.contains(id) ? 'friend' : 'user';
          if (u.isEmpty && name.isEmpty) continue;
          out.add(_Row(
            id: id,
            username: u,
            name: name,
            avatarUrl: avatar.isNotEmpty ? avatar : null,
            type: type,
          ));
        }
      }
    } catch (_) {}

    // pages
    try {
      final rs = await _sb
          .from('pages')
          .select('id, username, name, title, avatar_url')
          .or('username.ilike.$like,name.ilike.$like,title.ilike.$like')
          .limit(30);
      if (rs is List) {
        for (final r in rs) {
          final id = (r['id'] ?? '').toString();
          final username = (r['username'] ?? '').toString();
          final name = (r['name'] ?? r['title'] ?? '').toString();
          final avatar = (r['avatar_url'] ?? '').toString();
          final u = username.isNotEmpty ? username : name.replaceAll(' ', '');
          if (u.isEmpty && name.isEmpty) continue;
          out.add(_Row(
            id: id,
            username: u,
            name: name,
            avatarUrl: avatar.isNotEmpty ? avatar : null,
            type: 'page',
          ));
        }
      }
    } catch (_) {}

    final ql = q.trim().toLowerCase();
    int s(String v) => v.toLowerCase().startsWith(ql) ? 0 : 1;
    out.sort((a, b) {
      int g(String t) => t == 'friend' ? 0 : (t == 'user' ? 1 : 2);
      final c = g(a.type).compareTo(g(b.type));
      if (c != 0) return c;
      final sa = s(a.username) + s(a.name);
      final sb = s(b.username) + s(b.name);
      if (sa != sb) return sa - sb;
      return a.username.length.compareTo(b.username.length);
    });

    return out.take(40).toList();
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: AlertDialog(
        title: const Text('تعديل التعليق'),
        content: TextField(
          controller: _ctrl,
          focusNode: _focus,
          minLines: 1,
          maxLines: 6,
          decoration: const InputDecoration(
            border: OutlineInputBorder(),
            hintText: 'عدّل نص تعليقك (يدعم @)',
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, null), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(context, _ctrl.text.trim()), child: const Text('حفظ')),
        ],
      ),
    );
  }
}

class _Row {
  final String id;
  final String username;
  final String name;
  final String? avatarUrl;
  final String type;
  _Row({required this.id, required this.username, required this.name, required this.avatarUrl, required this.type});
}
