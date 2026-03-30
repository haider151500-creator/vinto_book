// lib/widgets/reel_comment_input.dart
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// حقل إدخال تعليق مع دعم المنشن (@username)
/// - يرسل التعليق إلى جدول reels_comments
/// - لو تم تمرير parentCommentId يصبح التعليق "رد"
/// - يدعم اقتراحات المنشن مباشرة من جدول profiles (الحقول: id, name, avatar_url)
///
/// ملاحظة تنسيق المنشن في النص المخزَّن:
///   @username:USER_UUID
///
/// يمكنك لاحقًا استبدال النداء المباشر بـ Supabase باستدعاء
/// ReelsService.addComment(..) إن كنت تفضّل طبقة خدمة موحّدة.
class ReelCommentInput extends StatefulWidget {
  const ReelCommentInput({
    super.key,
    required this.reelId,
    this.parentCommentId,
    this.onSent,
    this.autofocus = false,
    this.hintText = 'أضف تعليقًا…',
    this.maxLength = 400,
    this.enableMentions = true,
  });

  final String reelId;
  final String? parentCommentId;
  final FutureOr<void> Function(String newCommentId, String text)? onSent;
  final bool autofocus;
  final String hintText;
  final int maxLength;
  final bool enableMentions;

  @override
  State<ReelCommentInput> createState() => _ReelCommentInputState();
}

class _ReelCommentInputState extends State<ReelCommentInput> {
  final _ctrl = TextEditingController();
  final _focus = FocusNode();

  final _sb = Supabase.instance.client;

  bool _sending = false;

  // ————— mentions —————
  OverlayEntry? _overlay;
  final LayerLink _link = LayerLink();
  List<Map<String, dynamic>> _suggestions = [];
  String _mentionQuery = '';
  int _mentionStart = -1; // index داخل النص حيث بدأ @

  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    _ctrl.addListener(_onTextChanged);
    _focus.addListener(_onFocusChanged);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _hideOverlay();
    _ctrl.removeListener(_onTextChanged);
    _focus.removeListener(_onFocusChanged);
    _ctrl.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _onFocusChanged() {
    if (!_focus.hasFocus) _hideOverlay();
  }

  void _onTextChanged() {
    if (!widget.enableMentions) return;

    final sel = _ctrl.selection.baseOffset;
    if (sel <= 0 || sel > _ctrl.text.length) {
      _clearMentionState();
      return;
    }

    // ابحث عن أقرب '@' قبل مؤشر الكتابة بدون مسافة حتى المؤشر
    final text = _ctrl.text;
    int atIndex = text.lastIndexOf('@', sel - 1);
    if (atIndex == -1) {
      _clearMentionState();
      return;
    }

    // لا نعتبرها منشن إذا كان قبلها حرف/رقم ملاصق (مثل email)
    if (atIndex > 0) {
      final prev = text[atIndex - 1];
      // اعتبر فواصل ومسافات كحدود صالحة للمنشن (دعم علامات أكثر)
      final isGoodBoundary = RegExp(r'[\s().,!?:;"\'\[\]{}\\/|+\-]|^').hasMatch(prev);
      if (!isGoodBoundary) {
        _clearMentionState();
        return;
      }
    }

    // اجمع حروف الاستعلام حتى الموضع الحالي أو حتى مسافة/فاصل
    final buffer = StringBuffer();
    for (int i = atIndex + 1; i < sel; i++) {
      final ch = text[i];
      // اسم المنشن: حروف وأرقام ومعظم أحرف اللغات + شرطة سفلية
      if (RegExp(r'[^\s@#:/\\]').hasMatch(ch)) {
        buffer.write(ch);
      } else {
        break;
      }
    }
    final query = buffer.toString();

    _mentionStart = atIndex;
    _mentionQuery = query;
    _debouncedFetchSuggestions();
  }

  void _clearMentionState() {
    _mentionStart = -1;
    _mentionQuery = '';
    _suggestions = [];
    _hideOverlay();
  }

  void _debouncedFetchSuggestions() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 160), _fetchSuggestions);
  }

  Future<void> _fetchSuggestions() async {
    if (!mounted) return;
    if (_mentionStart < 0) {
      _hideOverlay();
      return;
    }

    try {
      final q = _mentionQuery.trim();

      List<dynamic> rows;
      if (q.isEmpty) {
        // اقتراحات عامة: 10 أسماء أحدث
        rows = await _sb
            .from('profiles')
            .select('id, name, avatar_url')
            .order('created_at', ascending: false)
            .limit(10);
      } else {
        rows = await _sb
            .from('profiles')
            .select('id, name, avatar_url')
            .ilike('name', '%$q%')
            .limit(10);
      }

      _suggestions = rows.cast<Map<String, dynamic>>();
      if (_suggestions.isEmpty) {
        _hideOverlay();
      } else {
        _showOverlay();
      }
    } catch (_) {
      // تجاهل الخطأ في الاقتراحات
    }
    if (mounted) setState(() {});
  }

  // ——— Overlay helpers ———
  void _showOverlay() {
    if (_overlay == null) {
      _overlay = OverlayEntry(builder: _buildOverlay);
      Overlay.of(context, rootOverlay: false)?.insert(_overlay!);
    } else {
      _overlay!.markNeedsBuild();
    }
  }

  void _hideOverlay() {
    _overlay?.remove();
    _overlay = null;
  }

  RenderBox? _fieldBox() {
    final render = context.findRenderObject();
    if (render is RenderBox) return render;
    return null;
  }

  Widget _buildOverlay(BuildContext context) {
    final box = _fieldBox();
    final size = box?.size ?? Size.zero;
    final theme = Theme.of(context);

    return Positioned(
      width: size.width,
      child: CompositedTransformFollower(
        link: _link,
        showWhenUnlinked: false,
        offset: const Offset(0, -8), // فوق الشريط قليلًا
        targetAnchor: Alignment.topLeft,
        followerAnchor: Alignment.bottomLeft,
        child: Material(
          elevation: 6,
          color: theme.colorScheme.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(color: theme.colorScheme.outlineVariant),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 280),
            child: ListView.separated(
              padding: const EdgeInsets.symmetric(vertical: 6),
              shrinkWrap: true,
              itemCount: _suggestions.length,
              separatorBuilder: (_, __) => Divider(
                height: 1,
                color: theme.dividerColor.withOpacity(.25),
              ),
              itemBuilder: (_, i) {
                final s = _suggestions[i];
                final name = (s['name'] ?? 'مستخدم').toString();
                final avatar = (s['avatar_url'] ?? '').toString();
                return ListTile(
                  dense: true,
                  leading: CircleAvatar(
                    backgroundImage: avatar.isNotEmpty ? NetworkImage(avatar) : null,
                    child: avatar.isEmpty ? const Icon(Icons.person) : null,
                  ),
                  title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
                  onTap: () => _insertMention(s['id'].toString(), name),
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  void _insertMention(String userId, String name) {
    if (_mentionStart < 0) return;
    final text = _ctrl.text;
    final caret = _ctrl.selection.baseOffset;
    final before = text.substring(0, _mentionStart);
    final after = text.substring(caret);
    final mentionToken = '@$name:$userId';

    final newText = '$before$mentionToken $after';
    final newCaret = (before.length + mentionToken.length + 1).clamp(0, newText.length);

    setState(() {
      _ctrl.text = newText;
      _ctrl.selection = TextSelection.collapsed(offset: newCaret);
      _clearMentionState();
    });
  }

  // ————— إرسال التعليق —————
  Future<void> _send() async {
    if (_sending) return;
    final content = _ctrl.text.trim();
    if (content.isEmpty) return;

    setState(() => _sending = true);

    try {
      final mentions = _extractMentionUserIds(content);

      final insert = await _sb
          .from('reels_comments')
          .insert({
            'reel_id': widget.reelId,
            'content': content,
            if (widget.parentCommentId != null) 'parent_id': widget.parentCommentId,
          })
          .select('id')
          .single();

      final newId = insert['id'].toString();

      if (mentions.isNotEmpty) {
        final payload = mentions
            .toSet()
            .map((uid) => {'comment_id': newId, 'mentioned_user_id': uid})
            .toList();
        try {
          await _sb.from('reels_comment_mentions').insert(payload);
        } catch (_) {/* تجاهل إن لم يوجد الجدول */}
      }

      if (mounted) {
        _ctrl.clear();
        _hideOverlay();
        FocusScope.of(context).unfocus();
      }

      await widget.onSent?.call(newId, content);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('تعذّر إرسال التعليق: $e')),
      );
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  // مطابق لتنسيق @username:UUID
  List<String> _extractMentionUserIds(String content) {
    final re = RegExp(r'@[^:\s]+:([0-9a-fA-F-]{36})');
    return re.allMatches(content).map((m) => m.group(1)!).toList();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return CompositedTransformTarget(
      link: _link,
      child: Material(
        color: theme.colorScheme.surface,
        child: SafeArea(
          top: false,
          minimum: const EdgeInsets.fromLTRB(12, 8, 12, 8),
          child: Row(
            children: [
              // آفاتار مختصر للمستخدم
              const _CurrentUserAvatar(),
              const SizedBox(width: 8),

              // حقل الإدخال
              Expanded(
                child: TextField(
                  controller: _ctrl,
                  focusNode: _focus,
                  autofocus: widget.autofocus,
                  minLines: 1,
                  maxLines: 5,
                  maxLength: widget.maxLength,
                  decoration: InputDecoration(
                    hintText: widget.hintText,
                    counterText: '',
                    filled: true,
                    fillColor: theme.colorScheme.surfaceVariant.withOpacity(.5),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide.none,
                    ),
                    prefixIcon: const Icon(Icons.mode_comment_outlined),
                    suffixIcon: _sending
                        ? const Padding(
                            padding: EdgeInsets.all(10),
                            child: SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                          )
                        : IconButton(
                            icon: const Icon(Icons.send),
                            onPressed: _send,
                            tooltip: 'إرسال',
                          ),
                  ),
                  textInputAction: TextInputAction.newline,
                  onSubmitted: (_) => _send(),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CurrentUserAvatar extends StatelessWidget {
  const _CurrentUserAvatar();

  @override
  Widget build(BuildContext context) {
    final user = Supabase.instance.client.auth.currentUser;
    final avatarUrl = user?.userMetadata?['avatar_url']?.toString() ?? '';
    return CircleAvatar(
      radius: 18,
      backgroundImage: avatarUrl.isNotEmpty ? NetworkImage(avatarUrl) : null,
      child: avatarUrl.isEmpty ? const Icon(Icons.person) : null,
    );
  }
}
