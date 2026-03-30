// lib/screens/reels/reels_viewer.dart
import 'dart:async';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:video_player/video_player.dart';

import '../../services/reels_service.dart';
import '../../services/video_player_service.dart'; // ✅ إضافة المشغل الجديد

/// عارض ريلز بملء الشاشة.
/// الاستعمال:
/// Navigator.push(
///   context,
///   MaterialPageRoute(
///     builder: (_) => ReelsViewerScreen(
///       reels: listOfReelsMaps, // [{id, author_id, video_url, caption, created_at, ...}, ...]
///       initialIndex: indexInThatList,
///       authorCacheSeed: cachedProfilesMap, // اختياري
///     ),
///   ),
/// );
class ReelsViewerScreen extends StatefulWidget {
  final List<Map<String, dynamic>> reels;
  final int initialIndex;
  final Map<String, Map<String, dynamic>>? authorCacheSeed;

  const ReelsViewerScreen({
    super.key,
    required this.reels,
    required this.initialIndex,
    this.authorCacheSeed,
  });

  @override
  State<ReelsViewerScreen> createState() => _ReelsViewerScreenState();
}

class _ReelsViewerScreenState extends State<ReelsViewerScreen>
    with WidgetsBindingObserver {
  final _svc = ReelsService.I;

  final _pageCtrl = PageController();
  int _current = 0;

  // ✅ استخدام المشغل الجديد - تغيير هنا
  final _controllers = <int, OptimizedVideoPlayerController?>{};
  bool _mutedAll = kIsWeb;

  // مؤلفون
  final Map<String, Map<String, dynamic>> _authorCache = {};
  final Set<String> _fetchingAuthorIds = {};

  // تراكب أزرار التفاعل عند النقر
  final Map<int, bool> _overlayVisible = {};

  // اشتراك زمني صغير للإخفاء التلقائي للتراكب
  Timer? _autoHideTimer;

  List<Map<String, dynamic>> get _list => widget.reels;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _current = widget.initialIndex.clamp(0, widget.reels.length - 1);
    if (widget.authorCacheSeed != null) {
      _authorCache.addAll(widget.authorCacheSeed!);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _pageCtrl.jumpToPage(_current);
      _prepareAround(_current);
      _markViewOnce(_current);
      _scheduleAutoHide();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _autoHideTimer?.cancel();
    for (final c in _controllers.values) {
      c?.dispose();
    }
    _pageCtrl.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final c = _controllers[_current];
    if (c == null) return;
    
    if (state == AppLifecycleState.paused || state == AppLifecycleState.inactive) {
      c.pause();
    } else if (state == AppLifecycleState.resumed) {
      if (_mutedAll || kIsWeb) c.setVolume(0);
      c.play();
    }
  }

  // —————— فيديو: تجهيز المشغل الجديد ——————
  Future<void> _prepare(int index, {bool autoplay = false}) async {
    if (index < 0 || index >= _list.length) return;
    
    final existing = _controllers[index];
    if (existing != null) {
      if (autoplay) {
        existing.setVolume(_mutedAll ? 0 : 1);
        existing.play();
      }
      setState(() {});
      return;
    }

    try {
      final item = _list[index];
      final videoUrl480 = item['video_url_480']?.toString() ?? 
                          item['video_url']?.toString() ?? '';
      final videoUrl360 = item['video_url_360']?.toString();
      
      if (videoUrl480.isEmpty) throw 'لا يوجد رابط فيديو';

      // ✅ استخدام المتحكم الجديد
      final controller = OptimizedVideoPlayerController(
        videoUrl480: videoUrl480,
        videoUrl360: videoUrl360,
        autoPlay: autoplay,
        muted: _mutedAll || kIsWeb,
      );
      
      await controller.initialize();
      _controllers[index] = controller;
      
      if (autoplay) {
        controller.play();
      }
      
      if (mounted) setState(() {});
    } catch (e) {
      debugPrint('❌ viewer init error: $e');
    }
  }

  void _disposeFar(int keep) {
    final rm = <int>[];
    _controllers.forEach((i, c) {
      if ((i - keep).abs() > 2) {
        c?.dispose();
        rm.add(i);
      }
    });
    for (final i in rm) {
      _controllers.remove(i);
      _overlayVisible.remove(i);
    }
  }

  void _prepareAround(int index) {
    _prepare(index, autoplay: true);
    _prepare(index + 1);
    _prepare(index - 1);
    _disposeFar(index);
    _prefetchAuthor(index);
  }

  Future<void> _markViewOnce(int index) async {
    if (_viewedOnce.contains(index)) return;
    _viewedOnce.add(index);
    try {
      final reelId = _list[index]['id'].toString();
      await _svc.addView(reelId);
    } catch (_) {}
  }

  // متابعة المشاهدات
  final Set<int> _viewedOnce = {};

  // —————— مؤلفون ——————
  void _prefetchAuthor(int index) {
    for (final i in [index - 1, index, index + 1]) {
      if (i < 0 || i >= _list.length) continue;
      final aid = (_list[i]['author_id'] ?? '').toString();
      if (aid.isEmpty || _authorCache.containsKey(aid) || _fetchingAuthorIds.contains(aid)) continue;
      _fetchingAuthorIds.add(aid);
      Supabase.instance.client
          .from('profiles')
          .select('id, name, avatar_url')
          .eq('id', aid)
          .maybeSingle()
          .then((row) {
        if (row != null) {
          _authorCache[aid] = Map<String, dynamic>.from(row);
          if (mounted) setState(() {});
        }
      }).whenComplete(() => _fetchingAuthorIds.remove(aid));
    }
  }

  // —————— إجراءات ——————
  Future<void> _toggleLikeCurrent() async {
    final id = _list[_current]['id'].toString();
    await _svc.toggleLike(id);
  }

  Future<void> _toggleSaveCurrent() async {
    final id = _list[_current]['id'].toString();
    await _svc.toggleSave(id);
  }

  Future<void> _shareCurrent() async {
    final item = _list[_current];
    final url = item['video_url_480']?.toString() ?? 
                item['video_url']?.toString() ?? '';
    Share.share(url);
    unawaited(_svc.incrementShare(item['id'].toString()));
  }

  void _openComments() {
    final id = _list[_current]['id'].toString();
    Navigator.of(context).pushNamed('/reels/comments', arguments: {'reelId': id});
  }

  Future<void> _openSettings() async {
    final item = _list[_current];
    final me = Supabase.instance.client.auth.currentUser?.id;
    final isMine = me != null && (item['author_id']?.toString() == me);

    if (!isMine) {
      showModalBottomSheet(
        context: context,
        showDragHandle: true,
        builder: (_) => SafeArea(
          child: ListTile(
            leading: const Icon(Icons.info_outline),
            title: const Text('لا توجد إجراءات لهذا الفيديو'),
            onTap: () => Navigator.pop(context),
          ),
        ),
      );
      return;
    }

    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (_) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: const Text('تعديل الفيديو/التعليق'),
              onTap: () {
                Navigator.pop(context);
                try {
                  Navigator.of(context).pushNamed('/reels/upload', arguments: {'editReel': item});
                } catch (_) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('مسار تعديل الريل غير مفعّل بعد')),
                  );
                }
              },
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline, color: Colors.red),
              title: const Text('حذف الفيديو', style: TextStyle(color: Colors.red)),
              onTap: () async {
                Navigator.pop(context);
                final ok = await showDialog<bool>(
                      context: context,
                      builder: (_) => AlertDialog(
                        title: const Text('تأكيد الحذف'),
                        content: const Text('هل تريد حذف هذا الفيديو نهائيًا؟'),
                        actions: [
                          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('إلغاء')),
                          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('حذف')),
                        ],
                      ),
                    ) ??
                    false;
                if (!ok) return;
                try {
                  await _svc.deleteReel(item['id'].toString());
                  if (!mounted) return;
                  // أزل محليًا وانتقل
                  setState(() {
                    _list.removeAt(_current);
                  });
                  if (_list.isEmpty) {
                    Navigator.pop(context); // أغلق العارض
                    return;
                  }
                  final next = _current.clamp(0, _list.length - 1);
                  _current = next;
                  _prepareAround(_current);
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم الحذف')));
                } catch (e) {
                  if (!mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('فشل الحذف: $e')));
                }
              },
            ),
          ],
        ),
      ),
    );
  }

  // —————— واجهة ——————
  void _toggleOverlay() {
    final now = !(_overlayVisible[_current] ?? false);
    setState(() => _overlayVisible[_current] = now);
    if (now) _scheduleAutoHide();
  }

  void _scheduleAutoHide() {
    _autoHideTimer?.cancel();
    _autoHideTimer = Timer(const Duration(seconds: 3), () {
      if (!mounted) return;
      setState(() => _overlayVisible[_current] = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final me = Supabase.instance.client.auth.currentUser?.id;

    return Scaffold(
      backgroundColor: Colors.black,
      body: PageView.builder(
        controller: _pageCtrl,
        scrollDirection: Axis.vertical,
        itemCount: _list.length,
        onPageChanged: (i) async {
          // أوقف السابق
          final prev = _controllers[_current];
          if (prev != null) {
            await prev.pause();
            await prev.seekTo(Duration.zero);
          }
          setState(() => _current = i);
          _overlayVisible[i] = true;
          _scheduleAutoHide();
          _prepareAround(i);
          _markViewOnce(i);
        },
        itemBuilder: (ctx, i) {
          final item = _list[i];
          final aid = (item['author_id'] ?? '').toString();
          final author = _authorCache[aid];
          final name = (author?['name'] ?? 'مستخدم').toString();
          final avatar = (author?['avatar_url'] ?? '').toString();
          final isMine = me != null && me == aid;

          final controller = _controllers[i];

          final topPad = MediaQuery.of(context).padding.top + 8;
          final bottomPad = MediaQuery.of(context).padding.bottom;

          final overlayVisible = _overlayVisible[i] ?? true;

          return Stack(
            fit: StackFit.expand,
            children: [
              // ✅ الفيديو - استخدام المشغل الجديد
              if (controller != null && controller.isInitialized)
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _toggleOverlay,
                  onDoubleTap: () {
                    if (controller.isPlaying) {
                      controller.pause();
                    } else {
                      controller.play();
                    }
                    setState(() {});
                  },
                  child: OptimizedVideoPlayerWidget(
                    controller: controller,
                    showQualityIndicator: true,
                  ),
                )
              else
                const Center(child: CircularProgressIndicator()),

              // تدرّج بسيط لتحسين القراءة
              Positioned.fill(
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: const [Colors.black38, Colors.transparent, Colors.black54],
                        stops: const [0, .45, 1],
                      ),
                    ),
                  ),
                ),
              ),

              // شريط علوي: رجوع + اسم الناشر + إعدادات للمالك
              Positioned(
                top: topPad,
                left: 8,
                right: 8,
                child: Row(
                  children: [
                    IconButton(
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.arrow_back, color: Colors.white),
                    ),
                    const SizedBox(width: 6),
                    CircleAvatar(
                      radius: 16,
                      backgroundColor: Colors.white24,
                      backgroundImage: avatar.isNotEmpty ? NetworkImage(avatar) : null,
                      child: avatar.isEmpty ? const Icon(Icons.person, color: Colors.white) : null,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
                      ),
                    ),
                    if (isMine)
                      IconButton(
                        onPressed: _openSettings,
                        icon: const Icon(Icons.settings, color: Colors.white),
                        tooltip: 'إعدادات',
                      ),
                  ],
                ),
              ),

              // تراكب أزرار التفاعل (يظهر عند النقر)
              AnimatedOpacity(
                opacity: overlayVisible ? 1 : 0,
                duration: const Duration(milliseconds: 150),
                child: IgnorePointer(
                  ignoring: !overlayVisible,
                  child: Stack(
                    children: [
                      // يسار أسفل: تفاعل
                      Positioned(
                        left: 10,
                        bottom: bottomPad + 24,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _pillBtn(icon: Icons.favorite_border, label: 'إعجاب', onTap: _toggleLikeCurrent),
                            const SizedBox(height: 10),
                            _pillBtn(icon: Icons.mode_comment_outlined, label: 'تعليق', onTap: _openComments),
                            const SizedBox(height: 10),
                            _pillBtn(icon: Icons.bookmark_border, label: 'حفظ', onTap: _toggleSaveCurrent),
                            const SizedBox(height: 10),
                            _pillBtn(icon: Icons.share, label: 'مشاركة', onTap: _shareCurrent),
                          ],
                        ),
                      ),

                      // أسفل: العنوان/الوصف إن وجد
                      Positioned(
                        left: 12,
                        right: 12,
                        bottom: bottomPad + 84,
                        child: _captionBox(item),
                      ),

                      // ✅ شريط التقدم - استخدام ValueListenableBuilder مع المتحكم الجديد
                      if (controller != null && controller.isInitialized)
                        Positioned(
                          left: 12,
                          right: 12,
                          bottom: bottomPad + 12,
                          child: ValueListenableBuilder<Duration>(
                            valueListenable: controller.positionNotifier,
                            builder: (_, position, __) {
                              final total = controller.duration.inMilliseconds;
                              final pos = position.inMilliseconds.clamp(0, total);
                              final frac = total == 0 ? 0.0 : pos / total;
                              return ClipRRect(
                                borderRadius: BorderRadius.circular(999),
                                child: LinearProgressIndicator(
                                  value: frac,
                                  minHeight: 4,
                                  backgroundColor: Colors.white24,
                                  valueColor: const AlwaysStoppedAnimation<Color>(Colors.white),
                                ),
                              );
                            },
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _captionBox(Map<String, dynamic> item) {
    final caption = (item['caption'] ?? '').toString();
    if (caption.isEmpty) return const SizedBox.shrink();
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.black38,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        caption,
        style: const TextStyle(color: Colors.white, fontSize: 14, height: 1.25),
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
      ),
    );
  }

  Widget _pillBtn({required IconData icon, required String label, required VoidCallback onTap}) {
    return InkWell(
      onTap: onTap,
      child: Row(
        children: [
          Container(
            decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(10)),
            padding: const EdgeInsets.all(8),
            child: Icon(icon, color: Colors.white, size: 22),
          ),
          const SizedBox(width: 6),
          Text(label, style: const TextStyle(color: Colors.white)),
        ],
      ),
    );
  }
}

// ✅ كلاس مساعد للمتحكم الجديد
class OptimizedVideoPlayerController {
  final VideoPlayerController _controller;
  final ValueNotifier<Duration> positionNotifier;
  final String quality;
  
  bool _isDisposed = false;
  
  OptimizedVideoPlayerController({
    required String videoUrl480,
    String? videoUrl360,
    bool autoPlay = false,
    bool muted = false,
  }) : 
    _controller = VideoPlayerController.network(Uri.parse(videoUrl480)),
    positionNotifier = ValueNotifier(Duration.zero),
    quality = '480p' {
      
    _initialize(autoPlay, muted);
  }
  
  Future<void> _initialize(bool autoPlay, bool muted) async {
    try {
      await _controller.initialize();
      _controller.setLooping(true);
      _controller.setVolume(muted ? 0 : 1);
      
      // تحديث الموقع
      _controller.addListener(() {
        if (!_isDisposed) {
          positionNotifier.value = _controller.value.position;
        }
      });
      
      if (autoPlay) {
        await _controller.play();
      }
    } catch (e) {
      print('❌ فشل تهيئة الفيديو: $e');
    }
  }
  
  bool get isInitialized => _controller.value.isInitialized;
  bool get isPlaying => _controller.value.isPlaying;
  Duration get duration => _controller.value.duration;
  
  Future<void> play() => _controller.play();
  Future<void> pause() => _controller.pause();
  Future<void> seekTo(Duration position) => _controller.seekTo(position);
  void setVolume(double volume) => _controller.setVolume(volume);
  
  void dispose() {
    _isDisposed = true;
    positionNotifier.dispose();
    _controller.dispose();
  }
}

// ✅ ويدجت لعرض الفيديو
class OptimizedVideoPlayerWidget extends StatelessWidget {
  final OptimizedVideoPlayerController controller;
  final bool showQualityIndicator;
  
  const OptimizedVideoPlayerWidget({
    Key? key,
    required this.controller,
    this.showQualityIndicator = true,
  }) : super(key: key);
  
  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        // الفيديو
        FittedBox(
          fit: BoxFit.cover,
          child: SizedBox(
            width: controller._controller.value.size.width,
            height: controller._controller.value.size.height,
            child: VideoPlayer(controller._controller),
          ),
        ),
        
        // شارة الجودة
        if (showQualityIndicator)
          Positioned(
            top: 16,
            right: 16,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: Colors.black54,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.white24),
              ),
              child: Text(
                controller.quality,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ),
      ],
    );
  }
}