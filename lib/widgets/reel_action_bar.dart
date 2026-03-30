// lib/widgets/reel_action_bar.dart
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../services/reels_service.dart';

/// شريط تفاعل موحّد لريلز:
/// - ترتيب ثابت: (إعجاب → تعليق → مشاركة → حفظ → المزيد).
/// - يدعم عدّادات اختيارية.
/// - يدعم "شريحة المشاهدات" خارج ترتيب الأزرار.
/// - ينفّذ like/save/share عبر ReelsService.
/// - onComment/onMore/onViews هي callbacks فقط (لا تتولّى التنقّل).
/// - onStateChanged (اختياري): لإبلاغ الأب فور تغيّر الحالة محليًا.
///
/// مثال:
/// ReelActionBar(
///   reelId: reel['id'].toString(),
///   shareUrl: reel['video_url'] as String?,
///   liked: initialLiked,
///   saved: initialSaved,
///   likeCount: reel['like_count'] as int?,
///   commentCount: reel['comment_count'] as int?,
///   viewCount: reel['view_count'] as int?,
///   axis: Axis.vertical,
///   onComment: () => openComments(reel['id']),
///   onMore: () => openOwnerSheet(),
///   onViews: () => openViewers(reel['id']),
///   onStateChanged: (s) { /* تحدّث الأب إذا حبيت */ },
/// )
class ReelActionBar extends StatefulWidget {
  final String reelId;
  final String? shareUrl;

  final bool liked;
  final bool saved;

  final int? likeCount;
  final int? commentCount;
  final int? shareCount;
  final int? saveCount;
  final int? viewCount;

  /// Axis.vertical لواجهة فوق الفيديو، Axis.horizontal لقسم سفلي
  final Axis axis;

  /// فتح التعليقات
  final VoidCallback? onComment;

  /// قائمة المزيد
  final VoidCallback? onMore;

  /// فتح قائمة "من شاهد"
  final VoidCallback? onViews;

  /// إظهار شريحة المشاهدات (خارج ترتيب الأزرار)
  final bool showViewsChip;

  final EdgeInsetsGeometry padding;

  /// لون الأيقونات/النص (مثلاً أبيض فوق الفيديو)
  final Color? foregroundColor;

  /// خلفية كبس الأيقونة الشفافة
  final Color? chipColor;

  /// نداء اختياري عند تغيّر الحالة محلياً
  final void Function({
    required bool liked,
    required bool saved,
    int? likeCount,
    int? saveCount,
    int? shareCount,
  })? onStateChanged;

  const ReelActionBar({
    super.key,
    required this.reelId,
    this.shareUrl,
    this.liked = false,
    this.saved = false,
    this.likeCount,
    this.commentCount,
    this.shareCount,
    this.saveCount,
    this.viewCount,
    this.axis = Axis.vertical,
    this.onComment,
    this.onMore,
    this.onViews,
    this.showViewsChip = true,
    this.padding = const EdgeInsets.all(0),
    this.foregroundColor,
    this.chipColor,
    this.onStateChanged,
  });

  @override
  State<ReelActionBar> createState() => _ReelActionBarState();
}

class _ReelActionBarState extends State<ReelActionBar> {
  bool _liking = false;
  bool _saving = false;
  bool _sharing = false;

  late bool _liked;
  late bool _saved;
  int? _likeCount;
  int? _saveCount;
  int? _shareCount;

  @override
  void initState() {
    super.initState();
    _liked = widget.liked;
    _saved = widget.saved;
    _likeCount = widget.likeCount;
    _saveCount = widget.saveCount;
    _shareCount = widget.shareCount;
  }

  @override
  void didUpdateWidget(covariant ReelActionBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    // مزامنة عندما تتغيّر القيم من الخارج (ستريم مثلاً)
    if (oldWidget.liked != widget.liked) _liked = widget.liked;
    if (oldWidget.saved != widget.saved) _saved = widget.saved;
    if (oldWidget.likeCount != widget.likeCount) _likeCount = widget.likeCount;
    if (oldWidget.saveCount != widget.saveCount) _saveCount = widget.saveCount;
    if (oldWidget.shareCount != widget.shareCount) _shareCount = widget.shareCount;
  }

  @override
  Widget build(BuildContext context) {
    final fg = widget.foregroundColor ??
        (Theme.of(context).brightness == Brightness.dark ? Colors.white : Colors.black87);

    final chipBg = widget.chipColor ?? (fg == Colors.white ? Colors.black45 : Colors.black12);

    final actionButtons = <Widget>[
      _action(
        icon: _liked ? Icons.favorite : Icons.favorite_border,
        label: _fmtCount(_likeCount),
        tooltip: 'إعجاب',
        busy: _liking,
        color: _liked ? Colors.redAccent : fg,
        chipBg: chipBg,
        onTap: _onLike,
        semanticsLabel: _liked ? 'إلغاء الإعجاب' : 'إعجاب',
      ),
      _spacer(),
      _action(
        icon: Icons.mode_comment_outlined,
        label: _fmtCount(widget.commentCount),
        tooltip: 'تعليق',
        color: fg,
        chipBg: chipBg,
        onTap: widget.onComment,
        semanticsLabel: 'تعليق',
      ),
      _spacer(),
      _action(
        icon: Icons.share,
        label: _fmtCount(_shareCount),
        tooltip: 'مشاركة',
        busy: _sharing,
        color: fg,
        chipBg: chipBg,
        onTap: _onShare,
        semanticsLabel: 'مشاركة',
      ),
      _spacer(),
      _action(
        icon: _saved ? Icons.bookmark : Icons.bookmark_border,
        label: _fmtCount(_saveCount),
        tooltip: 'حفظ',
        busy: _saving,
        color: _saved ? Colors.amber : fg,
        chipBg: chipBg,
        onTap: _onSave,
        semanticsLabel: _saved ? 'إزالة من المحفوظات' : 'حفظ',
      ),
      if (widget.onMore != null) ...[
        _spacer(),
        _action(
          icon: Icons.more_vert,
          label: null,
          tooltip: 'المزيد',
          color: fg,
          chipBg: chipBg,
          onTap: widget.onMore,
          semanticsLabel: 'المزيد',
        ),
      ],
    ];

    final viewsChip = (widget.showViewsChip && (widget.viewCount ?? 0) >= 0)
        ? _viewsPill(
            fg: fg,
            chipBg: chipBg,
            count: widget.viewCount ?? 0,
            onTap: widget.onViews,
          )
        : const SizedBox.shrink();

    final bar = widget.axis == Axis.vertical
        ? Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              if (widget.showViewsChip) viewsChip,
              if (widget.showViewsChip) _spacer(),
              ...actionButtons,
            ],
          )
        : Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              if (widget.showViewsChip) viewsChip,
              if (widget.showViewsChip) _spacer(),
              ...actionButtons,
            ],
          );

    return Padding(
      padding: widget.padding,
      child: widget.axis == Axis.vertical
          ? Column(mainAxisSize: MainAxisSize.min, children: [bar])
          : Row(mainAxisSize: MainAxisSize.min, children: [bar]),
    );
  }

  Widget _spacer() => SizedBox(
        width: widget.axis == Axis.horizontal ? 12 : 0,
        height: widget.axis == Axis.vertical ? 12 : 0,
      );

  Widget _action({
    required IconData icon,
    required String? label,
    required String tooltip,
    required Color color,
    required Color chipBg,
    required String semanticsLabel,
    VoidCallback? onTap,
    bool busy = false,
  }) {
    final content = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Semantics(
          label: semanticsLabel,
          button: true,
          child: InkWell(
            onTap: busy
                ? null
                : () async {
                    HapticFeedback.selectionClick();
                    // ملاحظة: لا نستخدم await هنا لأن onTap هو VoidCallback (غير متزامن)
                    onTap?.call();
                  },
            borderRadius: BorderRadius.circular(999),
            child: Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(color: chipBg, shape: BoxShape.circle),
              alignment: Alignment.center,
              child: busy
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                    )
                  : Icon(icon, color: color, size: 22),
            ),
          ),
        ),
        if (label != null && label.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(
            label,
            style: TextStyle(
              color: color,
              fontSize: 12,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ],
    );

    return Tooltip(message: tooltip, child: content);
  }

  Widget _viewsPill({
    required Color fg,
    required Color chipBg,
    required int count,
    VoidCallback? onTap,
  }) {
    return Semantics(
      label: 'المشاهدات',
      button: true,
      child: InkWell(
        onTap: onTap == null
            ? null
            : () async {
                HapticFeedback.selectionClick();
                onTap();
              },
        borderRadius: BorderRadius.circular(999),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: chipBg,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.remove_red_eye_outlined, size: 18, color: fg),
              const SizedBox(width: 6),
              Text(
                _fmtCount(count),
                style: TextStyle(
                  color: fg,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ————— الأحداث —————

  Future<void> _onLike() async {
    if (widget.reelId.isEmpty || _liking) return;
    setState(() {
      _liking = true;
      _liked = !_liked;
      if (_likeCount != null) {
        _likeCount = (_likeCount!) + (_liked ? 1 : -1);
        if (_likeCount! < 0) _likeCount = 0;
      }
    });
    _notifyState();
    try {
      await ReelsService.I.toggleLike(widget.reelId);
    } catch (e) {
      if (!mounted) return;
      // رجوع عند الفشل
      setState(() {
        _liked = !_liked;
        if (_likeCount != null) {
          _likeCount = (_likeCount!) + (_liked ? 1 : -1);
          if (_likeCount! < 0) _likeCount = 0;
        }
      });
      _notifyState();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('تعذّر تنفيذ الإعجاب: $e')),
      );
    } finally {
      if (mounted) setState(() => _liking = false);
    }
  }

  Future<void> _onSave() async {
    if (widget.reelId.isEmpty || _saving) return;
    setState(() {
      _saving = true;
      _saved = !_saved;
      if (_saveCount != null) {
        _saveCount = (_saveCount!) + (_saved ? 1 : -1);
        if (_saveCount! < 0) _saveCount = 0;
      }
    });
    _notifyState();
    try {
      await ReelsService.I.toggleSave(widget.reelId);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saved = !_saved;
        if (_saveCount != null) {
          _saveCount = (_saveCount!) + (_saved ? 1 : -1);
          if (_saveCount! < 0) _saveCount = 0;
        }
      });
      _notifyState();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('تعذّر الحفظ: $e')),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _onShare() async {
    final url = widget.shareUrl;
    if (_sharing) return;
    if (url == null || url.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('لا يوجد رابط للمشاركة')),
      );
      return;
    }
    setState(() => _sharing = true);
    try {
      await Share.share(url);
      await ReelsService.I.incrementShare(widget.reelId);
      if (mounted && _shareCount != null) {
        setState(() => _shareCount = (_shareCount!) + 1);
      }
      _notifyState();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('تعذّر المشاركة: $e')),
      );
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  // ————— مساعدات —————

  void _notifyState() {
    widget.onStateChanged?.call(
      liked: _liked,
      saved: _saved,
      likeCount: _likeCount,
      saveCount: _saveCount,
      shareCount: _shareCount,
    );
  }

  String _fmtCount(int? n) {
    if (n == null) return '';
    if (n < 0) return '0';
    if (n < 1000) return n.toString();
    if (n < 1000000) {
      final v = (n / 1000).toStringAsFixed((n % 1000) >= 100 ? 1 : 0);
      return '${v}k';
    }
    final v = (n / 1000000).toStringAsFixed((n % 1000000) >= 100000 ? 1 : 0);
    return '${v}M';
  }
}
