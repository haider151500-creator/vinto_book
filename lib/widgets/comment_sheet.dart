// lib/widgets/comment_sheet.dart
//
// شاشة تعليقات كاملة + زر فتحها (مرتّبة مع اسم/صورة + قلم تعديل لصاحب التعليق)
// - تدعم الردود (Reply) مع شريط يوضح أنك ترد على تعليق معيّن وإمكانية الإلغاء.
// - تحميل أولي + Realtime عبر CommentsProvider.
// - route: "/posts/comments" ويستقبل postId كسلسلة أو عبر خريطة {postId: "..."}.
// - يعرض اسم وصورة صاحب التعليق (من profiles أو fallback).
// - لصاحب التعليق: يظهر قلم للتعديل + سلة للحذف.
// - الضغط على الاسم/الصورة يفتح الملف الشخصي.
// - إصلاح: استخدام updateCommentText من CommentsProvider (وليس updateComment).
// - تحسين: إرسال عند الضغط Enter، والتنبيه برسائل عربية واضحة.
// - ✅ جديد: نافذة اقتراحات منشن @ في محرر التعليقات (الأصدقاء → المستخدمون → الصفحات).
// - ✅ جديد: المنشن داخل نص التعليقات قابلة للنقر لفتح الملف الشخصي.
// - ✅ جديد: محرر "تعديل التعليق" يدعم نفس اقتراحات @.

import 'dart:async';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../providers/comments_provider.dart'; // ← إصلاح المسار

/// زر سريع لفتح شاشة التعليقات لمنشور معيّن.
class CommentBar extends StatelessWidget {
  final String postId;
  const CommentBar({super.key, required this.postId});

  @override
  Widget build(BuildContext context) {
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
            onPressed: () {
              Navigator.of(context).pushNamed('/posts/comments', arguments: postId);
            },
          ),
        ),
      ),
    );
  }
}

class PostCommentsScreen extends StatefulWidget {
  const PostCommentsScreen({super.key});
  static const routeName = '/posts/comments';

  @override
  State<PostCommentsScreen> createState() => _PostCommentsScreenState();
}

// ===== نموذج مرشح منشن =====
class _MentionCandidate {
  final String id;
  final String username;
  final String name;
  final String? avatarUrl; // قد تكون null
  /// 'friend' | 'user' | 'page'
  final String type;

  _MentionCandidate({
    required this.id,
    required this.username,
    required this.name,
    required this.avatarUrl,
    required this.type,
  });
}

class _PostCommentsScreenState extends State<PostCommentsScreen> {
  final _sb = Supabase.instance.client;

  final _ctrl = TextEditingController();
  final _composerFocus = FocusNode();

  String _postId = '';
  bool _initialLoaded = false;

  // حالة الرد
  String? _replyToCommentId;
  String? _replyToAuthorName;

  // ===== منشن (@) في شريط الكتابة =====
  OverlayEntry? _mentionsOverlay;
  Timer? _mentionsTimer;
  final Duration _mentionsDebounce = const Duration(milliseconds: 140);
  String _mentionsQuery = '';
  List<_MentionCandidate> _mentionResults = [];

  @override
  void initState() {
    super.initState();
    _ctrl.addListener(_onComposerChanged);
    _composerFocus.addListener(() {
      if (!_composerFocus.hasFocus) _removeMentionsOverlay();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_postId.isNotEmpty) return;

    final args = ModalRoute.of(context)?.settings.arguments;
    if (args is String && args.trim().isNotEmpty) {
      _postId = args.trim();
    } else if (args is Map && args['postId'] is String) {
      _postId = (args['postId'] as String).trim();
    }

    if (_postId.isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _snack('لم يتم تمرير postId إلى شاشة التعليقات');
        Navigator.of(context).maybePop();
      });
      return;
    }

    final prov = context.read<CommentsProvider>();
    prov.subscribe(_postId);
    prov.fetchRoots(_postId).whenComplete(() { // ← توحيد مع المزود الجديد
      if (mounted) setState(() => _initialLoaded = true);
    });
  }

  @override
  void dispose() {
    if (_postId.isNotEmpty) {
      context.read<CommentsProvider>().unsubscribe(_postId);
    }
    _ctrl.removeListener(_onComposerChanged);
    _mentionsTimer?.cancel();
    _removeMentionsOverlay();

    _ctrl.dispose();
    _composerFocus.dispose();
    super.dispose();
  }

  // ====== منشن (@) — مراقبة المحرر ======
  void _onComposerChanged() {
    final text = _ctrl.text;
    final at = text.lastIndexOf('@');
    if (at >= 0) {
      final after = text.substring(at + 1);
      if (after.contains(' ') || after.contains('\n')) {
        _removeMentionsOverlay();
        _mentionsQuery = '';
      } else {
        _mentionsQuery = after.trim(); // قد تكون فارغة — نعرض اقتراحات
        _debouncedFetchMentions();
      }
    } else {
      _mentionsQuery = '';
      _removeMentionsOverlay();
    }
    setState(() {}); // لتحديث الحالة إن لزم
  }

  void _debouncedFetchMentions() {
    _mentionsTimer?.cancel();
    _mentionsTimer = Timer(_mentionsDebounce, () async {
      if (!_composerFocus.hasFocus) {
        _removeMentionsOverlay();
        return;
      }
      final results = await _searchMentions(_mentionsQuery);
      _mentionResults = results;
      if (!mounted) return;
      if (_mentionResults.isEmpty) {
        _removeMentionsOverlay();
      } else {
        _showMentionsOverlay();
      }
    });
  }

  void _showMentionsOverlay() {
    _removeMentionsOverlay();

    final overlay = Overlay.of(context);
    if (overlay == null) return;

    _mentionsOverlay = OverlayEntry(
      builder: (ctx) => Positioned(
        left: 24,
        right: 24,
        // اجعلها فوق الكيبورد دائمًا
        bottom: MediaQuery.of(context).viewInsets.bottom + 80,
        child: Material(
          elevation: 10,
          borderRadius: BorderRadius.circular(12),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 320),
            child: ListView.separated(
              padding: const EdgeInsets.all(8),
              shrinkWrap: true,
              itemCount: _mentionResults.length,
              separatorBuilder: (_, __) => const Divider(height: 1),
              itemBuilder: (_, i) {
                final m = _mentionResults[i];
                final badgeColor = m.type == 'friend'
                    ? Colors.green
                    : m.type == 'user'
                        ? Colors.blueGrey
                        : Colors.deepPurple;
                final badgeText =
                    m.type == 'friend' ? 'صديق' : m.type == 'user' ? 'مستخدم' : 'صفحة';
                return ListTile(
                  dense: true,
                  leading: CircleAvatar(
                    backgroundImage:
                        (m.avatarUrl != null && m.avatarUrl!.trim().isNotEmpty)
                            ? NetworkImage(m.avatarUrl!)
                            : null,
                    child: (m.avatarUrl == null || m.avatarUrl!.trim().isEmpty)
                        ? const Icon(Icons.person, size: 18)
                        : null,
                  ),
                  title: Text(
                    m.name.isEmpty ? '@${m.username}' : m.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle:
                      Text('@${m.username}', maxLines: 1, overflow: TextOverflow.ellipsis),
                  trailing: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: badgeColor.withOpacity(.12),
                      border: Border.all(color: badgeColor, width: 1),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(badgeText,
                        style:
                            TextStyle(color: badgeColor, fontSize: 11)),
                  ),
                  onTap: () => _insertMention(m.username),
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

  void _insertMention(String username) {
    // استبدال آخر "@query" بـ "@username " مع مراعاة المؤشر
    final text = _ctrl.text;
    final at = text.lastIndexOf('@');
    if (at >= 0) {
      final newText = text.substring(0, at) + '@$username ';
      _ctrl.value = TextEditingValue(
        text: newText,
        selection: TextSelection.collapsed(offset: newText.length),
      );
    }
    _removeMentionsOverlay();
    _composerFocus.requestFocus();
  }

  // ===== طلبات البحث عن مرشحي المنشن =====
  Future<List<_MentionCandidate>> _searchMentions(String q) async {
    final me = _sb.auth.currentUser?.id;
    final qLike = '%${q.trim()}%';
    final List<_MentionCandidate> pages = [];
    final List<_MentionCandidate> users = [];
    final Set<String> friendIds = {};

    // ➊ اجلب قائمة الأصدقاء (لو توفرت الجداول المتوقعة)
    if (me != null) {
      try {
        // friends(user_id, friend_id, status='friends'|'accepted'|'approved')
        final rows = await _sb
            .from('friends')
            .select('user_id, friend_id, status')
            .or('user_id.eq.$me,friend_id.eq.$me')
            .limit(2000);
        if (rows is List) {
          for (final r in rows) {
            final status = (r['status'] ?? '').toString().toLowerCase();
            final u1 = (r['user_id'] ?? '').toString();
            final u2 = (r['friend_id'] ?? '').toString();
            if (status == 'friends' || status == 'accepted' || status == 'approved') {
              final other = u1 == me ? u2 : (u2 == me ? u1 : null);
              if (other != null && other.isNotEmpty) friendIds.add(other);
            }
          }
        }
      } catch (_) {
        // محاولة بديلة: friendships(a_id,b_id,status)
        try {
          final rows = await _sb
              .from('friendships')
              .select('a_id, b_id, status')
              .or('a_id.eq.$me,b_id.eq.$me')
              .limit(2000);
          if (rows is List) {
            for (final r in rows) {
              final status = (r['status'] ?? '').toString().toLowerCase();
              final a = (r['a_id'] ?? '').toString();
              final b = (r['b_id'] ?? '').toString();
              if (status == 'friends' || status == 'accepted' || status == 'approved') {
                final other = a == me ? b : (b == me ? a : null);
                if (other != null && other.isNotEmpty) friendIds.add(other);
              }
            }
          }
        } catch (_) {
          // لا يوجد جدول علاقات — نكمل بدون تمييز الأصدقاء.
        }
      }
    }

    // ➋ profiles: المستخدمون (نفلتر بالـ username/full_name/name)
    try {
      final rows = await _sb
          .from('profiles')
          .select('id, username, full_name, name, avatar_url')
          .or('username.ilike.$qLike,full_name.ilike.$qLike,name.ilike.$qLike')
          .limit(50);

      if (rows is List) {
        for (final r in rows) {
          final id = (r['id'] ?? '').toString();
          final username = (r['username'] ?? '').toString();
          final name = ((r['full_name'] ?? r['name']) ?? '').toString();
          final avatar = (r['avatar_url'] ?? '').toString();
          if (username.isEmpty && name.isEmpty) continue;
          final type = friendIds.contains(id) ? 'friend' : 'user';
          users.add(_MentionCandidate(
            id: id,
            username: username.isNotEmpty ? username : name.replaceAll(' ', ''),
            name: name,
            avatarUrl: avatar.isNotEmpty ? avatar : null,
            type: type,
          ));
        }
      }
    } catch (_) {
      // تجاهل—قد لا يوجد جدول أو أعمدة كما توقعنا.
    }

    // ➌ pages: إن وُجد
    try {
      final rows = await _sb
          .from('pages')
          .select('id, username, name, avatar_url')
          .or('username.ilike.$qLike,name.ilike.$qLike')
          .limit(30);

      if (rows is List) {
        for (final r in rows) {
          final id = (r['id'] ?? '').toString();
          final username = (r['username'] ?? '').toString();
          final name = (r['name'] ?? '').toString();
          final avatar = (r['avatar_url'] ?? '').toString();
          if (username.isEmpty && name.isEmpty) continue;
          pages.add(_MentionCandidate(
            id: id,
            username: username.isNotEmpty ? username : name.replaceAll(' ', ''),
            name: name,
            avatarUrl: avatar.isNotEmpty ? avatar : null,
            type: 'page',
          ));
        }
      }
    } catch (_) {
      // لا يوجد جدول صفحات — لا مشكلة.
    }

    // ➍ ترتيب: الأصدقاء أولًا، ثم المستخدمون، ثم الصفحات
    final ql = q.trim().toLowerCase();
    int _scoreStarts(String s) => s.toLowerCase().startsWith(ql) ? 0 : 1;

    final friends = users.where((u) => u.type == 'friend').toList();
    final strangers = users.where((u) => u.type == 'user').toList();

    int cmp(_MentionCandidate a, _MentionCandidate b) {
      final sa = _scoreStarts(a.username) + _scoreStarts(a.name);
      final sb = _scoreStarts(b.username) + _scoreStarts(b.name);
      if (sa != sb) return sa - sb;
      return (a.username.length).compareTo(b.username.length);
    }

    friends.sort(cmp);
    strangers.sort(cmp);
    pages.sort(cmp);

    return [...friends, ...strangers, ...pages].take(40).toList();
  }

  // إرسال تعليق (جذر أو رد)
  Future<void> _send() async {
    final txt = _ctrl.text.trim();
    if (txt.isEmpty) return;

    // تنبيهات واضحة
    final uid = Supabase.instance.client.auth.currentUser?.id;
    if (uid == null) {
      _snack('سجّل الدخول أولاً.');
      return;
    }
    if (_postId.isEmpty) {
      _snack('لا يمكن الإرسال: postId غير صالح.');
      return;
    }

    try {
      await context.read<CommentsProvider>().addComment(
            postId: _postId,
            body: txt,
            parentId: _replyToCommentId, // إن كان ردًا
          );
      _ctrl.clear();
      _removeMentionsOverlay();
      if (_replyToCommentId != null) {
        setState(() {
          _replyToCommentId = null;
          _replyToAuthorName = null;
        });
      }
    } catch (e) {
      _snack('تعذّر إرسال التعليق: $e');
    }
  }

  Future<void> _confirmDelete(String commentId) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('حذف التعليق'),
          content: const Text('هل أنت متأكد من حذف تعليقك؟ لا يمكن التراجع.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('إلغاء')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('حذف')),
          ],
        ),
      ),
    );
    if (ok == true) {
      try {
        await context.read<CommentsProvider>().deleteComment(_postId, commentId);
      } catch (e) {
        _snack('تعذّر الحذف: $e');
      }
    }
  }

  Future<void> _editCommentDialog({
    required String commentId,
    required String initial,
  }) async {
    final newText = await showDialog<String>(
      context: context,
      builder: (_) => _CommentEditDialog(initial: initial),
    );

    if (newText == null) return;
    final trimmed = newText.trim();
    if (trimmed.isEmpty || trimmed == initial) return;

    try {
      await context
          .read<CommentsProvider>()
          .updateCommentText(_postId, commentId, trimmed); // ← الاسم الصحيح
    } catch (e) {
      _snack('تعذّر التعديل: $e');
    }
  }

  void _startReply({required String commentId, required String? authorName}) {
    setState(() {
      _replyToCommentId = commentId;
      _replyToAuthorName = (authorName == null || authorName.trim().isEmpty) ? 'مستخدم' : authorName;
    });
    _composerFocus.requestFocus();
  }

  void _cancelReply() {
    setState(() {
      _replyToCommentId = null;
      _replyToAuthorName = null;
    });
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  void _openUserProfile(String? userId) {
    if (userId == null || userId.isEmpty) return;
    Navigator.of(context).pushNamed('/profile', arguments: userId).catchError((_) {
      Navigator.of(context).pushNamed('/profiles', arguments: userId).catchError((_) {
        _snack('مسار الملف الشخصي غير مُسجّل.');
      });
    });
  }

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

  @override
  Widget build(BuildContext context) {
    final prov = context.watch<CommentsProvider>();
    final list = prov.rootCommentsOf(_postId); // ← توحيد مع المزود الجديد

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(title: const Text('التعليقات')),
        body: Column(
          children: [
            Expanded(
              child: (!_initialLoaded && prov.loading)
                  ? const Center(child: CircularProgressIndicator())
                  : list.isEmpty
                      ? const Center(child: Text('لا توجد تعليقات بعد.'))
                      : ListView.separated(
                          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                          itemCount: list.length,
                          separatorBuilder: (_, __) => const Divider(height: 1),
                          itemBuilder: (_, i) {
                            final c = list[i];
                            final meId = Supabase.instance.client.auth.currentUser?.id;
                            final isMine = meId == c.userId;

                            final avatarUrl = (c.userAvatarUrl ?? '').trim().isEmpty
                                ? null
                                : c.userAvatarUrl;

                            final displayName = (c.userName == null || c.userName!.trim().isEmpty)
                                ? 'مستخدم'
                                : c.userName!;

                            return Padding(
                              padding: const EdgeInsets.symmetric(vertical: 6),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  // Avatar
                                  GestureDetector(
                                    onTap: () => _openUserProfile(c.userId),
                                    child: CircleAvatar(
                                      radius: 20,
                                      backgroundImage:
                                          avatarUrl != null ? NetworkImage(avatarUrl) : null,
                                      child: avatarUrl == null
                                          ? const Icon(Icons.person, size: 20)
                                          : null,
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  // المحتوى
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          crossAxisAlignment: CrossAxisAlignment.center,
                                          children: [
                                            // اسم صاحب التعليق
                                            Flexible(
                                              child: InkWell(
                                                onTap: () => _openUserProfile(c.userId),
                                                child: Text(
                                                  displayName,
                                                  style: const TextStyle(
                                                    fontWeight: FontWeight.w700,
                                                  ),
                                                ),
                                              ),
                                            ),
                                            const SizedBox(width: 8),
                                            Text(
                                              prov.timeAgo(c.createdAt),
                                              style: Theme.of(context).textTheme.bodySmall,
                                            ),
                                            const Spacer(),
                                            // أدوات صاحب التعليق
                                            if (isMine)
                                              Row(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  IconButton(
                                                    tooltip: 'تعديل',
                                                    icon: const Icon(Icons.edit_outlined),
                                                    onPressed: () => _editCommentDialog(
                                                      commentId: c.id,
                                                      initial: c.body,
                                                    ),
                                                  ),
                                                  IconButton(
                                                    tooltip: 'حذف',
                                                    icon: const Icon(Icons.delete_outline),
                                                    onPressed: () => _confirmDelete(c.id),
                                                  ),
                                                ],
                                              ),
                                          ],
                                        ),
                                        const SizedBox(height: 4),
                                        // نص التعليق — مع روابط منشن قابلة للنقر
                                        _MentionRichText(
                                          text: c.body,
                                          style: Theme.of(context).textTheme.bodyMedium,
                                          onTapMention: _openProfileByUsername,
                                        ),
                                        const SizedBox(height: 6),
                                        // زر الرد
                                        Align(
                                          alignment: Alignment.centerRight,
                                          child: TextButton.icon(
                                            onPressed: () => _startReply(
                                              commentId: c.id,
                                              authorName: c.userName,
                                            ),
                                            icon: const Icon(Icons.reply, size: 18),
                                            label: const Text('رد'),
                                            style: TextButton.styleFrom(
                                              padding: EdgeInsets.zero,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
            ),

            // شريط حالة "أنت ترد على..."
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
                      onPressed: _cancelReply,
                      child: const Text('إلغاء'),
                    ),
                  ],
                ),
              ),

            // Composer
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _ctrl,
                        focusNode: _composerFocus,
                        decoration: const InputDecoration(
                          hintText: 'اكتب تعليقك... (يدعم @ للإشارة)',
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
                        onPressed: _send,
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

// ====== نص مع منشن قابلة للنقر (@username) ======
class _MentionRichText extends StatelessWidget {
  final String text;
  final TextStyle? style;
  final void Function(String username) onTapMention;

  const _MentionRichText({
    required this.text,
    required this.onTapMention,
    this.style,
  });

  // يمنع التقاط الإيميلات/الملاصقات – نفس منطق PostCard
  static final RegExp _mentionRx = RegExp(
      r'(?<![\w\u0600-\u06FF])@([A-Za-z0-9_.\-\u0600-\u06FF]{2,32})(?![\w\u0600-\u06FF])');

  List<TextSpan> _buildSpans(BuildContext context) {
    final spans = <TextSpan>[];
    int last = 0;

    for (final m in _mentionRx.allMatches(text)) {
      if (m.start > last) {
        spans.add(TextSpan(text: text.substring(last, m.start), style: style));
      }
      final uname = m.group(1)!;
      final Color linkColor = Theme.of(context).colorScheme.primary;
      spans.add(
        TextSpan(
          text: '@$uname',
          style: style?.copyWith(color: linkColor, fontWeight: FontWeight.w600) ??
              TextStyle(color: linkColor, fontWeight: FontWeight.w600),
          recognizer: TapGestureRecognizer()..onTap = () => onTapMention(uname),
        ),
      );
      last = m.end;
    }
    if (last < text.length) {
      spans.add(TextSpan(text: text.substring(last), style: style));
    }
    return spans;
  }

  @override
  Widget build(BuildContext context) {
    return Text.rich(
      TextSpan(children: _buildSpans(context)),
      textAlign: TextAlign.start,
    );
  }
}

// ====== Dialog تعديل التعليق مع اقتراحات منشن ======
class _CommentEditDialog extends StatefulWidget {
  final String initial;
  const _CommentEditDialog({required this.initial});

  @override
  State<_CommentEditDialog> createState() => _CommentEditDialogState();
}

class _CommentEditDialogState extends State<_CommentEditDialog> {
  final _sb = Supabase.instance.client;

  late final TextEditingController _ctrl;
  final _focus = FocusNode();

  OverlayEntry? _overlay;
  Timer? _timer;
  final _debounce = const Duration(milliseconds: 140);
  String _q = '';
  List<_MentionCandidate> _rows = [];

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
        _q = after.trim(); // قد تكون فارغة
        _debouncedFetch();
      }
    } else {
      _q = '';
      _removeOverlay();
    }
    setState(() {});
  }

  void _debouncedFetch() {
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
        left: 24,
        right: 24,
        bottom: 180,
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
                    : m.type == 'page'
                        ? Colors.deepPurple
                        : Colors.blueGrey;
                final badge = m.type == 'page' ? 'صفحة' : (m.type == 'friend' ? 'صديق' : 'مستخدم');
                return ListTile(
                  dense: true,
                  leading: CircleAvatar(
                    backgroundImage: (m.avatarUrl != null && m.avatarUrl!.isNotEmpty)
                        ? NetworkImage(m.avatarUrl!)
                        : null,
                    child: (m.avatarUrl == null || m.avatarUrl!.isEmpty)
                        ? const Icon(Icons.person, size: 18)
                        : null,
                  ),
                  title: Text(
                    m.name.isEmpty ? '@${m.username}' : m.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle:
                      Text('@${m.username}', maxLines: 1, overflow: TextOverflow.ellipsis),
                  trailing: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: color.withOpacity(.12),
                      border: Border.all(color: color),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(badge, style: TextStyle(color: color, fontSize: 11)),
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
      final newText = t.substring(0, at) + '@$username ';
      _ctrl.value = TextEditingValue(
        text: newText,
        selection: TextSelection.collapsed(offset: newText.length),
      );
    }
    _removeOverlay();
    _focus.requestFocus();
  }

  Future<List<_MentionCandidate>> _search(String q) async {
    // نعيد استخدام نفس المنطق من الشاشة الرئيسية
    final me = _sb.auth.currentUser?.id;
    final qLike = '%${q.trim()}%';
    final rows = <_MentionCandidate>[];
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
              .select('a_id, b_id, status')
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

    try {
      final us = await _sb
          .from('profiles')
          .select('id, username, full_name, name, avatar_url')
          .or('username.ilike.$qLike,full_name.ilike.$qLike,name.ilike.$qLike')
          .limit(q.isEmpty ? 25 : 50);
      if (us is List) {
        for (final r in us) {
          final id = (r['id'] ?? '').toString();
          final username = (r['username'] ?? '').toString();
          final name = ((r['full_name'] ?? r['name']) ?? '').toString();
          final avatar = (r['avatar_url'] ?? '').toString();
          final type = friendIds.contains(id) ? 'friend' : 'user';
          final u = username.isNotEmpty ? username : name.replaceAll(' ', '');
          if (u.isEmpty && name.isEmpty) continue;
          rows.add(_MentionCandidate(
            id: id,
            username: u,
            name: name,
            avatarUrl: avatar.isNotEmpty ? avatar : null,
            type: type,
          ));
        }
      }
    } catch (_) {}

    try {
      final ps = await _sb
          .from('pages')
          .select('id, username, name, avatar_url')
          .or('username.ilike.$qLike,name.ilike.$qLike')
          .limit(q.isEmpty ? 15 : 30);
      if (ps is List) {
        for (final r in ps) {
          final id = (r['id'] ?? '').toString();
          final username = (r['username'] ?? '').toString();
          final name = (r['name'] ?? '').toString();
          final avatar = (r['avatar_url'] ?? '').toString();
          final u = username.isNotEmpty ? username : name.replaceAll(' ', '');
          if (u.isEmpty && name.isEmpty) continue;
          rows.add(_MentionCandidate(
            id: id,
            username: u,
            name: name,
            avatarUrl: avatar.isNotEmpty ? avatar : null,
            type: 'page',
          ));
        }
      }
    } catch (_) {}

    // ترتيب: الأصدقاء → الصفحات → الغرباء + تفضيل يبدأ بالاستعلام
    final ql = q.trim().toLowerCase();
    int s(String v) => v.toLowerCase().startsWith(ql) ? 0 : 1;

    rows.sort((a, b) {
      int ga(String t) => t == 'friend' ? 0 : (t == 'page' ? 1 : 2);
      final g = ga(a.type).compareTo(ga(b.type));
      if (g != 0) return g;
      final sa = s(a.username) + s(a.name);
      final sb = s(b.username) + s(b.name);
      if (sa != sb) return sa - sb;
      return a.username.length.compareTo(b.username.length);
    });

    return rows.take(40).toList();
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
          maxLines: null,
          decoration: const InputDecoration(
            hintText: 'اكتب النص الجديد... (يدعم @ لاقتراحات المنشن)',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('إلغاء')),
          FilledButton(
            onPressed: () => Navigator.pop(context, _ctrl.text.trim()),
            child: const Text('حفظ'),
          ),
        ],
      ),
    );
  }
}
