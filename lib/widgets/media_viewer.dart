// media_viewer.dart — عارض وسائط عام (صور) مع تكبير/تصغير، تمرير، وصف، وإجراءات تحرير اختيارية.
//
// المزايا:
// - PageView مع تمرير أفقي بين العناصر.
// - InteractiveViewer للتكبير/التصغير حتى 4x.
// - شريط علوي يعرض العنوان + رقم الصفحة، وشريط سفلي للوصف والإجراءات.
// - أزرار (اختيارية) عبر callbacks: تعيين كصورة ملف/غلاف، تعديل الوصف، الحذف.
// - زر نسخ رابط الوسيط إلى الحافظة.
// - لا يعتمد على حزم طرف ثالث؛ فقط Flutter + Material.
//
// الاستخدام السريع:
// await MediaViewer.push(
//   context,
//   items: [
//     MediaItem(url: 'https://...', caption: 'وصف', id: '123', kind: MediaKind.avatar),
//     MediaItem(url: 'https://...', caption: 'صورة ثانية'),
//   ],
//   initialIndex: 0,
//   title: 'الصور',
//   canEdit: true,
//   onSetAsAvatar: (item) async { ... },
//   onSetAsCover:  (item) async { ... },
//   onEditCaption: (item) async { ... },
//   onDelete:      (item) async { ... },
// );
//
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// نوع (اختياري) لتعريف سياق الوسيط (لإظهار أزرار مناسبة).
enum MediaKind { unknown, post, avatar, cover }

/// عنصر الوسائط المعروض.
class MediaItem {
  final String url;
  final String? caption;
  final String? id; // id اختياري من جدولك
  final MediaKind kind;

  const MediaItem({
    required this.url,
    this.caption,
    this.id,
    this.kind = MediaKind.unknown,
  });

  MediaItem copyWith({String? caption}) => MediaItem(
        url: url,
        caption: caption ?? this.caption,
        id: id,
        kind: kind,
      );
}

class MediaViewer extends StatefulWidget {
  final List<MediaItem> items;
  final int initialIndex;
  final String? title;

  /// هل المستخدم مالك المحتوى (لتفعيل أزرار التحرير)؟
  final bool canEdit;

  /// ردود الأفعال (اختيارية) — إن لم تُمرر فلن يظهر زرها.
  final Future<void> Function(MediaItem item)? onSetAsAvatar;
  final Future<void> Function(MediaItem item)? onSetAsCover;
  final Future<MediaItem?> Function(MediaItem item)? onEditCaption;
  final Future<void> Function(MediaItem item)? onDelete;

  const MediaViewer({
    super.key,
    required this.items,
    this.initialIndex = 0,
    this.title,
    this.canEdit = false,
    this.onSetAsAvatar,
    this.onSetAsCover,
    this.onEditCaption,
    this.onDelete,
  });

  /// دالة مساعدة لفتح العارض كصفحة كاملة.
  static Future<void> push(
    BuildContext context, {
    required List<MediaItem> items,
    int initialIndex = 0,
    String? title,
    bool canEdit = false,
    Future<void> Function(MediaItem item)? onSetAsAvatar,
    Future<void> Function(MediaItem item)? onSetAsCover,
    Future<MediaItem?> Function(MediaItem item)? onEditCaption,
    Future<void> Function(MediaItem item)? onDelete,
  }) {
    return Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => Directionality(
          textDirection: TextDirection.rtl,
          child: MediaViewer(
            items: items,
            initialIndex: initialIndex,
            title: title,
            canEdit: canEdit,
            onSetAsAvatar: onSetAsAvatar,
            onSetAsCover: onSetAsCover,
            onEditCaption: onEditCaption,
            onDelete: onDelete,
          ),
        ),
        fullscreenDialog: true,
      ),
    );
  }

  @override
  State<MediaViewer> createState() => _MediaViewerState();
}

class _MediaViewerState extends State<MediaViewer> {
  late final PageController _page;
  late int _index;
  late List<MediaItem> _items;

  @override
  void initState() {
    super.initState();
    _index = widget.initialIndex.clamp(0, widget.items.length - 1);
    _items = List<MediaItem>.from(widget.items);
    _page = PageController(initialPage: _index);
    // تأمين لون الحالة على أسود/فاتح مناسب
    SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle.light);
  }

  @override
  void dispose() {
    _page.dispose();
    super.dispose();
  }

  MediaItem get current => _items[_index];

  bool get _hasSetAvatar => widget.onSetAsAvatar != null;
  bool get _hasSetCover => widget.onSetAsCover != null;
  bool get _hasEditCaption => widget.onEditCaption != null;
  bool get _hasDelete => widget.onDelete != null;

  // ========= أدوات =========
  void _snack(String m) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
  }

  Future<void> _copyLink() async {
    await Clipboard.setData(ClipboardData(text: current.url));
    _snack('تم نسخ رابط الصورة');
  }

  Future<void> _editCaption() async {
    if (!_hasEditCaption || !widget.canEdit) return;
    final res = await widget.onEditCaption!(current);
    if (res != null) {
      setState(() => _items[_index] = res);
    }
  }

  Future<void> _delete() async {
    if (!_hasDelete || !widget.canEdit) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('حذف الصورة؟'),
        content: const Text('سيتم حذفها من السجل. هذا الإجراء لا يمكن التراجع عنه.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('حذف')),
        ],
      ),
    );
    if (ok != true) return;

    try {
      await widget.onDelete!(current);
      // أزلها من القائمة محليًا
      setState(() {
        _items.removeAt(_index);
        if (_items.isEmpty) {
          Navigator.pop(context);
        } else {
          _index = _index.clamp(0, _items.length - 1);
        }
      });
      _snack('تم الحذف');
    } catch (e) {
      _snack('تعذّر الحذف: $e');
    }
  }

  Future<void> _setAsAvatar() async {
    if (!_hasSetAvatar || !widget.canEdit) return;
    try {
      await widget.onSetAsAvatar!(current);
      _snack('تم تعيينها كصورة ملف');
    } catch (e) {
      _snack('تعذّر التعيين: $e');
    }
  }

  Future<void> _setAsCover() async {
    if (!_hasSetCover || !widget.canEdit) return;
    try {
      await widget.onSetAsCover!(current);
      _snack('تم تعيينها كصورة غلاف');
    } catch (e) {
      _snack('تعذّر التعيين: $e');
    }
  }

  // ========= واجهة =========
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isRtl = Directionality.of(context) == TextDirection.rtl;

    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black.withOpacity(.3),
        elevation: 0,
        titleSpacing: 0,
        title: Row(
          children: [
            Expanded(
              child: Text(
                widget.title ?? 'الوسائط',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 8),
            Text('${_index + 1}/${_items.length}',
                style: theme.textTheme.bodySmall?.copyWith(color: Colors.white70)),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'نسخ الرابط',
            onPressed: _copyLink,
            icon: const Icon(Icons.link, color: Colors.white),
          ),
          IconButton(
            tooltip: 'إغلاق',
            onPressed: () => Navigator.pop(context),
            icon: const Icon(Icons.close, color: Colors.white),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: PageView.builder(
              controller: _page,
              onPageChanged: (i) => setState(() => _index = i),
              itemCount: _items.length,
              itemBuilder: (_, i) {
                final item = _items[i];
                return Stack(
                  fit: StackFit.expand,
                  children: [
                    // صورة مع تكبير/تصغير
                    Positioned.fill(
                      child: InteractiveViewer(
                        minScale: .8,
                        maxScale: 4,
                        child: Image.network(
                          item.url,
                          fit: BoxFit.contain,
                          errorBuilder: (_, __, ___) => const Center(
                            child: Icon(Icons.broken_image_outlined, color: Colors.white54, size: 48),
                          ),
                          loadingBuilder: (ctx, child, progress) {
                            if (progress == null) return child;
                            return const Center(
                              child: SizedBox(
                                height: 36,
                                width: 36,
                                child: CircularProgressIndicator(color: Colors.white70, strokeWidth: 2),
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                    // تدرّج سفلي طفيف لقراءة الوصف
                    const Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      height: 120,
                      child: IgnorePointer(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment(0, .5),
                              end: Alignment(0, 1),
                              colors: [Colors.transparent, Colors.black54],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),

          // ======= شريط سفلي للوصف + الأزرار =======
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // الوصف
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(
                        child: Text(
                          (current.caption ?? '').trim().isEmpty ? 'بدون وصف' : current.caption!.trim(),
                          style: theme.textTheme.bodyMedium?.copyWith(color: Colors.white),
                          textAlign: isRtl ? TextAlign.right : TextAlign.left,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (widget.canEdit && _hasEditCaption)
                        IconButton(
                          tooltip: 'تعديل الوصف',
                          onPressed: _editCaption,
                          icon: const Icon(Icons.edit, color: Colors.white),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),

                  // أزرار الإجراءات
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      if (widget.canEdit && _hasSetAvatar)
                        OutlinedButton.icon(
                          onPressed: _setAsAvatar,
                          style: OutlinedButton.styleFrom(
                            foregroundColor: Colors.white,
                            side: const BorderSide(color: Colors.white54),
                          ),
                          icon: const Icon(Icons.account_circle_outlined),
                          label: const Text('تعيين كصورة ملف'),
                        ),
                      if (widget.canEdit && _hasSetCover)
                        OutlinedButton.icon(
                          onPressed: _setAsCover,
                          style: OutlinedButton.styleFrom(
                            foregroundColor: Colors.white,
                            side: const BorderSide(color: Colors.white54),
                          ),
                          icon: const Icon(Icons.image_outlined),
                          label: const Text('تعيين كغلاف'),
                        ),
                      if (widget.canEdit && _hasDelete)
                        TextButton.icon(
                          onPressed: _delete,
                          icon: const Icon(Icons.delete_outline, color: Colors.redAccent),
                          label: const Text('حذف', style: TextStyle(color: Colors.redAccent)),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
