// lib/widgets/post_card.dart
// ✅ النسخة المعدلة - مع دعم openInPlayer و isCompact
// ✅ الجودة الافتراضية 480p
// ✅ آلية احتياطية عند فشل التشغيل

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:ui';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:share_plus/share_plus.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:visibility_detector/visibility_detector.dart';
import 'package:video_player/video_player.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:gal/gal.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:url_launcher/url_launcher.dart';
import 'package:cached_network_image/cached_network_image.dart';
import '../services/media_cache.dart';
import '../shared/post_bridge.dart';
import 'reel_player.dart';
import '../managers/video_manager.dart';
import '../core/theme/colors.dart';
import '../core/theme/shadows.dart';

// ✅ استيراد شاشة عارض الفيديو الجديدة
import '../screens/player/video_player_screen.dart';

// ✅ استيراد شاشة الرسائل ومشاهدات الريل
import '../screens/messages_screen_ps.dart';
import '../screens/reels/reel_views_screen.dart';
import '../screens/posts/post_views_screen.dart';

// ======= Glass Card Border =======
class _GlassCardBorder extends StatelessWidget {
  final Widget child;
  final double borderRadius;
  
  const _GlassCardBorder({
    required this.child,
    this.borderRadius = 22.0,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 0, vertical: 4),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(borderRadius),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
          child: Container(
            width: double.infinity,
            decoration: BoxDecoration(
              color: AppColors.bgGlass,
              borderRadius: BorderRadius.circular(borderRadius),
              border: Border.all(
                color: Colors.white.withOpacity(0.1),
                width: 0.5,
              ),
              boxShadow: AppShadows.glassCard,
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}

// ✅ تحديث _PostCardRegistry للعمل مع VideoManager
class _PostCardRegistry {
  static final map = <String, _PostCardState>{};

  static final _vis = <String, double>{};
  static final _positions = <String, int>{};
  static String? _activeReelId;

  static const _maxConcurrentVideos = 1;
  static final List<String> _recentlyActive = [];

  static Timer? _activationTimer;
  static String? _pendingActivation;

  static bool _autoDetectionEnabled = true;
  static const double _minVisibleFractionToPlay = 0.1;

  static void register(_PostCardState st) {
    if (st._id.isEmpty) return;
    map[st._id] = st;
  }

  static void unregister(String id) {
    map.remove(id);
    _vis.remove(id);
    _positions.remove(id);
    _recentlyActive.remove(id);
    
    if (_activeReelId == id) {
      _activeReelId = null;
    }
  }

  static void reportVisibility({
    required String id,
    required bool isReel,
    required double fraction,
    required bool pageVisible,
  }) {
    if (!isReel) return;
    
    final f = pageVisible ? fraction.clamp(0.0, 1.0) : 0.0;
    _vis[id] = f;
    _vis.removeWhere((k, _) => !map.containsKey(k));
    
    if (_autoDetectionEnabled && pageVisible) {
      _updateActiveVideoBasedOnVisibility();
    }
  }

  static void reportPosition({
    required String id,
    required int index,
    required double fraction,
  }) {
    _positions[id] = index;
    _vis[id] = fraction;
  }

  static void forceStopAll() {
    print('🔄 إيقاف جميع الفيديوهات');
    for (final st in map.values) {
      if (st._isReel) st._setActive(false);
    }
    _activeReelId = null;
    _recentlyActive.clear();
    VideoManager().pauseAllVideos();
  }

  static void pauseSpecificVideo(String videoId) {
    final state = map[videoId];
    if (state != null && state._isReel && state._reelActive) {
      state._setActive(false);
      print('⏸️ تم إيقاف فيديو: $videoId');
    }
  }

  static void _updateActiveVideoBasedOnVisibility() {
    if (map.isEmpty) return;
    
    String? bestId;
    double bestFraction = 0.0;
    
    _vis.forEach((id, fraction) {
      if (fraction > bestFraction && fraction >= _minVisibleFractionToPlay) {
        bestFraction = fraction;
        bestId = id;
      }
    });
    
    if (bestId != null) {
      _activateSingleVideo(bestId!);
    } else {
      if (_activeReelId != null) {
        pauseSpecificVideo(_activeReelId!);
        _activeReelId = null;
      }
    }
  }

  static void _activateSingleVideo(String videoId) {
    if (_activeReelId == videoId) return;
    
    print('🎬 تفعيل فيديو جديد: $videoId (السابق: $_activeReelId)');
    
    for (final entry in map.entries) {
      if (entry.key != videoId && entry.value._reelActive) {
        entry.value._setActive(false);
      }
    }
    
    final target = map[videoId];
    if (target != null && target.mounted) {
      target._setActive(true);
      _activeReelId = videoId;
      VideoManager().activateVideo(videoId);
      _updateRecentlyActive([videoId]);
    }
  }

  static void _updateRecentlyActive(List<String> visibleIds) {
    for (final id in visibleIds) {
      if (!_recentlyActive.contains(id)) {
        _recentlyActive.insert(0, id);
      } else {
        _recentlyActive.remove(id);
        _recentlyActive.insert(0, id);
      }
    }
    _trimRecentlyActive();
  }

  static void _trimRecentlyActive() {
    if (_recentlyActive.length > _maxConcurrentVideos) {
      final toRemove = _recentlyActive.sublist(_maxConcurrentVideos);
      for (final id in toRemove) {
        final state = map[id];
        state?._setActive(false);
      }
      _recentlyActive.removeRange(_maxConcurrentVideos, _recentlyActive.length);
    }
  }

  static void forceActivateVideo(String videoId) {
    print('🎬 التحكم اليدوي: تفعيل فيديو $videoId');
    _activateSingleVideo(videoId);
  }

  static void debugPrintStatus() {
    print('=== Video Manager Status ===');
    print('Active Video: $_activeReelId');
    print('Auto Detection: $_autoDetectionEnabled');
    print('Visible Videos:');
    _vis.forEach((id, fraction) {
      final state = map[id]?._reelActive ?? false;
      final position = _positions[id] ?? -1;
      print('  - $id: ${(fraction * 100).toStringAsFixed(1)}% active=$state index=$position');
    });
    print('Recently Active: $_recentlyActive');
    print('============================');
  }

  static void optimizeMemoryUsage() {
    print('🔄 تحسين استخدام الذاكرة...');
    
    for (final entry in map.entries) {
      final fraction = _vis[entry.key] ?? 0.0;
      if (fraction < 0.1 && entry.key != _activeReelId) {
        entry.value._setKeepInMemory(false);
      }
    }
    
    if (_recentlyActive.length > 1) {
      final toRemove = _recentlyActive.sublist(1);
      for (final id in toRemove) {
        final state = map[id];
        state?._setKeepInMemory(false);
        state?._setActive(false);
      }
    }
  }
}

class PostCard extends StatefulWidget {
  final Map<String, dynamic>? post;
  final String? postId;
  final String? authorId;
  final String? authorName;
  final String? authorAvatarUrl;
  final String? content;
  final String? mediaUrl;
  final DateTime? createdAt;
  final bool pageVisible;
  final void Function(Map<String, dynamic> updated)? onChanged;
  final Future<void> Function()? onRequireReloadAll;
  final VoidCallback? onDeleted;
  final void Function(String reelId)? onOpenReel;
  final VoidCallback? onOpenReelCarousel;
  final int? listIndex;
  
  // ✅ معاملات جديدة
  final bool openInPlayer;   // true: يفتح في شاشة عارض الفيديو عند النقر
  final bool isCompact;      // true: عرض مصغر للقائمة (لشاشة عارض الفيديو)

  const PostCard({
    super.key,
    this.post,
    this.postId,
    this.authorId,
    this.authorName,
    this.authorAvatarUrl,
    this.content,
    this.mediaUrl,
    this.createdAt,
    this.onChanged,
    this.onRequireReloadAll,
    this.onDeleted,
    this.pageVisible = true,
    this.onOpenReel,
    this.onOpenReelCarousel,
    this.listIndex,
    this.openInPlayer = false,   // ✅ افتراضي false
    this.isCompact = false,      // ✅ افتراضي false
  });

  static Future<bool> likeById(String id) async {
    final st = _PostCardRegistry.map[id];
    if (st == null) return false;
    await st._toggleLike();
    return true;
  }

  static Future<bool> shareById(String id) async {
    final st = _PostCardRegistry.map[id];
    if (st == null) return false;
    await st._sharePost();
    return true;
  }

  static Future<bool> openCommentsById(String id) async {
    final st = _PostCardRegistry.map[id];
    if (st == null) return false;
    st._openComments();
    return true;
  }

  static void forceActivateVideoById(String id) {
    _PostCardRegistry.forceActivateVideo(id);
  }

  static void debugPrintVideoStatus() {
    _PostCardRegistry.debugPrintStatus();
  }

  static void optimizeVideosMemory() {
    _PostCardRegistry.optimizeMemoryUsage();
  }

  @override
  State<PostCard> createState() => _PostCardState();
}

class _PostCardState extends State<PostCard>
    with AutomaticKeepAliveClientMixin<PostCard>, WidgetsBindingObserver {
  final _sb = Supabase.instance.client;
  static final Set<String> _viewedCache = <String>{};

  late String _id;
  String? _authorId;
  String _authorName = 'مستخدم';
  String? _authorAvatar;
  String _content = '';
  List<String> _mediaUrls = [];
  String? _firstImage;
  DateTime? _createdAt;
  
  Map<String, dynamic>? _originalAuthor;

  // ✅ متغيرات المشاركة (shared post)
  Map<String, dynamic>? _sharedPostData;
  bool _isSharedPost = false;

  // ريـلز
  bool _isReel = false;
  String? _reelId;
  String? _videoUrl240p;
  String? _videoUrl480p;
  String? _selectedVideoUrl;
  String _currentQuality = '480p';  // ✅ تم التغيير من 240p إلى 480p
  bool _reelActive = false;
  bool _keepVideoInMemoryFlag = false;
  double _lastVisibleFraction = 0.0;
  bool _wasVisibleBeforePause = false;
  bool _videoPrefetched = false;

  bool _videoIsActive = false;
  
  // ✅ إضافة مفتاح لإعادة بناء ReelPlayer
  Key _videoPlayerKey = UniqueKey();

  bool _showPlayButton = false;
  Timer? _controlsTimer;

  int _likes = 0;
  int _comments = 0;
  int _views = 0;
  int _shares = 0;
  bool _liked = false;

  bool _preferContain = true;
  int _imagesCount = 0;
  bool _viewSent = false;
  String? _thumbnailUrl;

  bool _canViewViewers = false;
  bool _isMounted = false;

  String? _videoFormat;
  String? _videoLevel;
  bool _videoCompatible = true;

  String? _localVideoUrl;
  bool _isLoadingLocalUrl = false;
  bool _hasInternet = true;

  double _estimatedKbps = 750;
  bool _isCheckingSpeed = false;

  bool _videoPreloaded = false;
  bool _upgradeTo480pStarted = false;
  String? _highQualityUrl;
  bool _networkCheckDone = false;
  
  // ✅ متغيرات التنزيل
  bool _isDownloading = false;
  bool _isDownloadingImage = false;
  int _downloadCount = 0;

  // ✅ متغيرات شريط التقدم
  Duration _currentPosition = Duration.zero;
  Duration _totalDuration = Duration.zero;
  
  // ✅ متغير لمنع التبديل المتكرر عند فشل التشغيل
  bool _isSwitchingQuality = false;

  @override
  void initState() {
    super.initState();
    _isMounted = true;
    WidgetsBinding.instance.addObserver(this);
    _hydrateFromProps();
    _checkViewersPermission();
    if (_id.isNotEmpty) {
      _PostCardRegistry.register(this);
      _registerWithVideoManager();
    }

    _checkInternetConnection();
    _loadLocalVideoUrl();

    if (_isReel) {
      _startImmediatePlayback();
    }

    Future.delayed(const Duration(seconds: 2), () {
      if (_isMounted && _isReel && !_networkCheckDone) {
        _checkNetworkSpeedOnce();
      }
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_isMounted) return;
      _preloadNextVideo();
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_isMounted) return;
      if (!_isReel) {
        _registerViewOnce();
      }
      _refreshCounts();
    });
  }

  // ✅ دالة التشغيل الفوري - تعطي الأولوية لـ 480p
  void _startImmediatePlayback() {
    if (_videoUrl480p != null) {
      setState(() {
        _selectedVideoUrl = _preferHls(_videoUrl480p!);
        _currentQuality = '480p';
      });
      _preloadVideoNow();
      print('🎬 تشغيل فوري بـ 480p');
    } else if (_videoUrl240p != null) {
      setState(() {
        _selectedVideoUrl = _preferHls(_videoUrl240p!);
        _currentQuality = '240p';
      });
      _preloadVideoNow();
      print('🎬 تشغيل فوري بـ 240p (480p غير متاح)');
    } else {
      setState(() {
        _hasError = true;
        _errorMessage = 'لا يوجد فيديو متاح';
      });
    }
  }

  // ✅ دالة الاحتياطي عند فشل التشغيل
  Future<void> _fallbackToLowerQuality() async {
    if (_isSwitchingQuality) return;
    _isSwitchingQuality = true;
    
    if (_currentQuality == '480p' && _videoUrl240p != null) {
      print('⚠️ فشل تشغيل 480p، التبديل إلى 240p...');
      final wasPlaying = _reelActive;
      
      setState(() {
        _currentQuality = '240p';
        _selectedVideoUrl = _preferHls(_videoUrl240p!);
        _videoPlayerKey = UniqueKey();
        _hasError = false;
        _errorMessage = null;
      });
      
      if (wasPlaying) {
        Future.delayed(const Duration(milliseconds: 200), () {
          if (_isMounted) {
            _setActive(true);
          }
        });
      }
      _snack('تم التبديل إلى جودة منخفضة (240p) لضمان التشغيل');
    } else {
      print('❌ لا توجد جودة احتياطية متاحة');
      setState(() {
        _hasError = true;
        _errorMessage = 'تعذر تشغيل الفيديو';
      });
    }
    
    _isSwitchingQuality = false;
  }

  Future<void> _checkNetworkSpeedOnce() async {
    if (_networkCheckDone) return;
    
    _networkCheckDone = true;
    _isCheckingSpeed = true;
    
    try {
      _estimatedKbps = MediaCache.I.estimateNetworkKbps();
      print('📊 فحص الشبكة (مرة واحدة): $_estimatedKbps Kbps');
      
      // ✅ تعطيل الترقية التلقائية لأن 480p هو الافتراضي
      // if (_estimatedKbps > 1000 && _currentQuality == '240p' && _videoUrl480p != null) {
      //   _highQualityUrl = _videoUrl480p;
      //   _upgradeTo480pStarted = true;
      // }
    } catch (e) {
      print('⚠️ خطأ في فحص الشبكة: $e');
    } finally {
      _isCheckingSpeed = false;
    }
  }

  void _preloadNextVideo() {
    if (!_isReel || widget.listIndex == null) return;
  }

  Future<void> _preloadVideoNow() async {
    if (_videoPreloaded) return;
    
    final videoUrl = _selectedVideoUrl;
    if (videoUrl == null || videoUrl.isEmpty) return;
    
    _videoPreloaded = true;
    
    try {
      await MediaCache.I.prefetchVideo(videoUrl);
      await MediaCache.I.warmupUrl(videoUrl, seconds: 30, bps: 2000000);
    } catch (e) {
      print('⚠️ فشل التحميل المسبق: $e');
    }
  }

  String? _getCurrentVideoUrl() {
    if (_selectedVideoUrl != null) {
      return _selectedVideoUrl;
    }
    
    if (_hasInternet) {
      return _videoUrl480p ?? _videoUrl240p;
    }
    
    if (_localVideoUrl != null) {
      return _localVideoUrl;
    }
    
    return _videoUrl480p ?? _videoUrl240p;
  }

  Future<void> _checkInternetConnection() async {
    try {
      final connectivityResult = await Connectivity().checkConnectivity();
      if (_isMounted) {
        setState(() {
          _hasInternet = connectivityResult != ConnectivityResult.none;
        });
      }
    } catch (e) {
      if (_isMounted) setState(() => _hasInternet = false);
    }
  }

  Future<void> _loadLocalVideoUrl() async {
    if (!_isReel || _selectedVideoUrl == null) return;
    
    _isLoadingLocalUrl = true;
    try {
      final localUrl = await MediaCache.I.getVideoUrl(_selectedVideoUrl!);
      if (_isMounted && localUrl != _selectedVideoUrl) {
        setState(() {
          _localVideoUrl = localUrl;
          _isLoadingLocalUrl = false;
        });
        print('✅ تم تحميل الرابط المحلي: $_localVideoUrl');
      }
    } catch (e) {
      print('⚠️ فشل تحميل الرابط المحلي: $e');
    } finally {
      if (_isMounted) setState(() => _isLoadingLocalUrl = false);
    }
  }

  @override
  void didUpdateWidget(covariant PostCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.post != widget.post ||
        oldWidget.postId != widget.postId ||
        oldWidget.content != widget.content ||
        oldWidget.mediaUrl != widget.mediaUrl) {
      _hydrateFromProps();
      _checkViewersPermission();
      _PostCardRegistry.unregister(oldWidget.post?['id']?.toString() ?? oldWidget.postId ?? _id);
      if (_id.isNotEmpty) {
        _PostCardRegistry.register(this);
        _registerWithVideoManager();
      }

      _loadLocalVideoUrl();
      _maybePrefetchReelMedia();
      
      if (_isReel) {
        _startImmediatePlayback();
      }

      if (!_viewSent && !_isReel) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!_isMounted) return;
          _registerViewOnce();
        });
      } else {
        _refreshCounts();
      }
    }

    if (oldWidget.pageVisible != widget.pageVisible && _isReel) {
      if (!widget.pageVisible) {
        _setActive(false);
        _PostCardRegistry.reportVisibility(
          id: _id,
          isReel: true,
          fraction: 0.0,
          pageVisible: false,
        );
      } else {
        _PostCardRegistry.reportVisibility(
          id: _id,
          isReel: true,
          fraction: _lastVisibleFraction,
          pageVisible: true,
        );
      }
    }

    if (oldWidget.listIndex != widget.listIndex && _isReel) {
      _PostCardRegistry.reportPosition(
        id: _id,
        index: widget.listIndex ?? 0,
        fraction: _lastVisibleFraction,
      );
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_isReel) return;
    
    if (state == AppLifecycleState.resumed) {
      if (_reelActive) {
        WakelockPlus.enable();
      }
    } else if (state == AppLifecycleState.paused || state == AppLifecycleState.inactive) {
      WakelockPlus.disable();
      _wasVisibleBeforePause = _reelActive;
      if (_reelActive) {
        _setActive(false);
      }
    }
  }

  @override
  void dispose() {
    _isMounted = false;
    WakelockPlus.disable();
    _controlsTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    if (_id.isNotEmpty) {
      _unregisterFromVideoManager();
      _PostCardRegistry.unregister(_id);
    }
    super.dispose();
  }

  @override
  bool get wantKeepAlive => _isReel && _keepVideoInMemoryFlag;

  void _registerWithVideoManager() {
    if (!_isReel) return;
    
    VideoManager().registerVideo(
      videoId: _id,
      pause: () {
        if (_isMounted) {
          _setActive(false);
        }
      },
      play: () {
        if (_isMounted) {
          _setActive(true);
        }
      },
      isReel: true,
      quality: _currentQuality,
      isCompatible: _videoCompatible,
    );
  }

  void _unregisterFromVideoManager() {
    if (!_isReel) return;
    VideoManager().unregisterVideo(_id);
  }

  void _setKeepInMemory(bool value) {
    if (!_isMounted) return;
    if (_keepVideoInMemoryFlag != value) {
      _keepVideoInMemoryFlag = value;
      if (_isMounted) {
        setState(() {});
      }
    }
  }

  Future<void> _checkViewersPermission() async {
    if (!_isMounted) return;
    final me = _sb.auth.currentUser?.id;
    if (me == null || _authorId == null) {
      if (_isMounted) setState(() => _canViewViewers = false);
      return;
    }
    
    if (_isMounted) setState(() => _canViewViewers = (me == _authorId));
  }

  void _openViewsList() {
    if (_id.isEmpty) return;
    
    if (!_canViewViewers) {
      _snack('يمكنك فقط رؤية عدد المشاهدات');
      return;
    }

    if (_isReel) {
      showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (context) => DraggableScrollableSheet(
          initialChildSize: 0.7,
          minChildSize: 0.5,
          maxChildSize: 0.9,
          expand: false,
          builder: (context, scrollController) {
            return Container(
              decoration: BoxDecoration(
                color: AppColors.bgSecondary,
                borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
                border: Border.all(
                  color: AppColors.ambientBlue.withOpacity(0.3),
                  width: 0.5,
                ),
              ),
              child: ClipRRect(
                borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
                child: ReelViewsScreen(
                  reelId: _reelId ?? _id,
                  scrollController: scrollController,
                ),
              ),
            );
          },
        ),
      );
    } else {
      PostViewsScreen.showAsSheet(context, _id);
    }
  }

  void _openReelView() {
    if (!_isMounted) return;
    
    if (_isReel && widget.onOpenReel != null) {
      widget.onOpenReel!(_reelId ?? _id);
    }
  }

  // ✅ معالجة النقر على الفيديو
  void _handleVideoTap() {
    if (!_isReel || !_isMounted) return;
    
    // ✅ إذا كان مطلوب فتحه في عارض الفيديو
    if (widget.openInPlayer) {
      _navigateToVideoPlayer();
      return;
    }
    
    // ✅ باقي الكود الحالي للريلز العادي
    setState(() {
      _showPlayButton = true;
    });
    
    _controlsTimer?.cancel();
    _controlsTimer = Timer(const Duration(seconds: 3), () {
      if (_isMounted) {
        setState(() {
          _showPlayButton = false;
        });
      }
    });
    
    if (_reelActive) {
      _setActive(false);
    } else {
      _PostCardRegistry.forceActivateVideo(_id);
    }
  }

  // ✅ التنقل إلى شاشة عارض الفيديو
  void _navigateToVideoPlayer() {
    if (_id.isEmpty) return;
    
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => VideoPlayerScreen(
          post: {
            'id': _id,
            'author_id': _authorId,
            'author_name': _authorName,
            'author_avatar_url': _authorAvatar,
            'content': _content,
            'media_urls': _mediaUrls,
            'thumbnail_url': _thumbnailUrl,
            'video_url_240p': _videoUrl240p,
            'video_url_480p': _videoUrl480p,
            'created_at': _createdAt?.toIso8601String(),
            'v_likes_count': _likes,
            'v_comments_count': _comments,
            'v_views_count': _views,
            'v_shares_count': _shares,
            'is_liked': _liked,
            'video_format': _videoFormat,
            'video_level': _videoLevel,
            'video_compatible': _videoCompatible,
          },
        ),
      ),
    );
  }

  void _showQualitySelector() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.black87,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (context) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text(
                  'اختر جودة الفيديو',
                  style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold),
                ),
              ),
              if (_videoUrl480p != null)
                ListTile(
                  leading: Icon(Icons.hd, color: _currentQuality == '480p' ? Colors.blue : Colors.grey),
                  title: const Text('480p (عالية)', style: TextStyle(color: Colors.white)),
                  subtitle: Text('يتطلب سرعة إنترنت > 500 Kbps', style: TextStyle(color: Colors.grey[400])),
                  onTap: () {
                    _changeQuality('480p');
                    Navigator.pop(context);
                  },
                ),
              if (_videoUrl240p != null)
                ListTile(
                  leading: Icon(Icons.sd, color: _currentQuality == '240p' ? Colors.blue : Colors.grey),
                  title: const Text('240p (منخفضة)', style: TextStyle(color: Colors.white)),
                  subtitle: Text('مناسب للإنترنت البطيء', style: TextStyle(color: Colors.grey[400])),
                  onTap: () {
                    _changeQuality('240p');
                    Navigator.pop(context);
                  },
                ),
              const SizedBox(height: 16),
            ],
          ),
        );
      },
    );
  }

  void _changeQuality(String quality) {
    String? url;
    
    if (quality == '240p' && _videoUrl240p != null) {
      url = _videoUrl240p;
      print('🔄 تغيير الجودة إلى 240p في PostCard');
    } else if (quality == '480p' && _videoUrl480p != null) {
      url = _videoUrl480p;
      print('🔄 تغيير الجودة إلى 480p في PostCard');
    } else {
      print('⚠️ الجودة المطلوبة غير متاحة: $quality');
      return;
    }
    
    final wasPlaying = _reelActive;
    
    setState(() {
      _currentQuality = quality;
      _selectedVideoUrl = _preferHls(url!);
      _videoPlayerKey = UniqueKey();
      _hasError = false;
      _errorMessage = null;
    });
    
    if (wasPlaying) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_isMounted) {
          _setActive(true);
        }
      });
    }
  }

    // ===== أدوات الروابط/الصور =====
  static final RegExp _urlRx = RegExp(r'https?:\/\/\S+');

  String? _normalizeUrl(String? u) {
    if (u == null) return null;
    var s = u.trim();
    if (s.isEmpty) return null;

    final m = _urlRx.firstMatch(s);
    if (m != null) s = m.group(0)!;

    if (s.startsWith('http://') || s.startsWith('https://')) return s;
    if (s.startsWith('//')) return 'https:$s';
    if (s.contains('.supabase.co/')) return 'https://$s';
    return null;
  }

  List<String> _smartDedupe(List<String> urls) {
    final map = <String, String>{};
    for (final u in urls) {
      if (u.trim().isEmpty) continue;
      final cleaned = u.trim();
      final key = cleaned.split('?').first.toLowerCase();
      map.putIfAbsent(key, () => cleaned);
    }
    return map.values.toList();
  }

  List<String> _extractUrls(dynamic raw) {
    final out = <String>[];

    void addOne(dynamic v) {
      if (v == null) return;
      if (v is String) {
        final matches = _urlRx.allMatches(v);
        if (matches.isNotEmpty) {
          for (final mm in matches) {
            final n = _normalizeUrl(mm.group(0));
            if (n != null) out.add(n);
          }
          return;
        }
        final n = _normalizeUrl(v);
        if (n != null) out.add(n);
      } else if (v is Map) {
        final cand = (v['url'] ?? v['path'] ?? v['downloadUrl'] ?? v['href'])?.toString();
        final n = _normalizeUrl(cand);
        if (n != null) out.add(n);
      } else {
        final n = _normalizeUrl(v.toString());
        if (n != null) out.add(n);
      }
    }

    if (raw == null) return out;

    if (raw is List) {
      for (final v in raw) addOne(v);
    } else if (raw is String) {
      final s = raw.trim();
      if (s.isEmpty) return out;
      
      if ((s.startsWith('[') && s.endsWith(']')) || (s.startsWith('{') && s.endsWith('}'))) {
        try {
          final decoded = jsonDecode(s);
          if (decoded is List) {
            for (final v in decoded) addOne(v);
          } else {
            addOne(decoded);
          }
        } catch (_) {
          addOne(s);
        }
      } else {
        for (final part in s.split(RegExp(r'[,\n\r;|\t ]+'))) {
          if (part.trim().isEmpty) continue;
          addOne(part);
        }
      }
    } else {
      addOne(raw);
    }

    return out;
  }

  List<String> _collectAllMedia(Map<String, dynamic> m) {
    if (m['media_urls'] is List && (m['media_urls'] as List).isNotEmpty) {
      final list = (m['media_urls'] as List).map((e) => e.toString()).toList();
      return _smartDedupe(list);
    }
    
    if (m['video_json'] != null) {
      final jsonUrls = _extractUrls(m['video_json']);
      if (jsonUrls.isNotEmpty) {
        return _smartDedupe(jsonUrls);
      }
    }
    
    final fromVideoUrl = _extractUrls(m['video_url']);
    if (fromVideoUrl.isNotEmpty) {
      return _smartDedupe(fromVideoUrl);
    }
    
    final out = <String>[];
    void add(dynamic v) {
      if (v == null) return;
      if (v is List) {
        out.addAll(v.map((e) => e.toString()));
      } else {
        out.addAll(_extractUrls(v));
      }
    }

    add(m['images']);
    add(m['image_urls']);
    add(m['media']);
    add(m['media_list']);
    add(m['photos']);
    add(m['attachments']);
    add(m['files']);
    add(m['photo']);
    add(m['file']);
    if (widget.mediaUrl != null) add(widget.mediaUrl);
    
    return _smartDedupe(out.where((s) => s.trim().isNotEmpty).toList());
  }

  String _preferHls(String url) {
    try {
      final u = Uri.parse(url);
      if (u.host.contains('videodelivery.net') && u.path.contains('/manifest/video.m3u8')) {
        return url;
      }
      if (u.pathSegments.isNotEmpty && u.pathSegments.first == 'v') {
        final qp = Map<String, String>.from(u.queryParameters);
        if (qp.containsKey('raw')) {
          qp.remove('raw');
          return u.replace(queryParameters: qp.isEmpty ? null : qp).toString();
        }
      }
      return url;
    } catch (_) {
      return url;
    }
  }

  String? _getBestVideoUrl() {
    if (_videoUrl480p != null) {
      return _preferHls(_videoUrl480p!);
    }
    if (_videoUrl240p != null) {
      return _preferHls(_videoUrl240p!);
    }
    return null;
  }

  bool _looksLikeVideo(String? u) {
    if (u == null || u.isEmpty) return false;
    final L = u.toLowerCase();
    return L.endsWith('.mp4') ||
        L.endsWith('.webm') ||
        L.endsWith('.m3u8') ||
        L.contains('/hls/') ||
        L.contains('videodelivery.net') ||
        L.contains('/video') ||
        L.contains('.mov');
  }

  void _hydrateFromProps() {
    final m = widget.post;
    if (m != null) {
      _id = (m['id'] ?? m['post_id'] ?? widget.postId ?? '').toString();
      _authorId = (m['author_id'] ?? m['user_id'] ?? widget.authorId)?.toString();
      _authorName = (m['author_name'] ?? m['full_name'] ?? m['name'] ?? widget.authorName ?? '').toString().trim();
      if (_authorName.isEmpty) _authorName = 'مستخدم';
      _authorAvatar = (m['author_avatar_url'] ?? m['avatar_url'] ?? widget.authorAvatarUrl)?.toString();
      _content = (m['content'] ?? m['body'] ?? m['text'] ?? m['caption'] ?? widget.content ?? '').toString();
      
      _videoFormat = m['video_format']?.toString();
      _videoLevel = m['video_level']?.toString();
      _videoCompatible = m['video_compatible'] ?? true;
      
      _mediaUrls = _collectAllMedia(m);
      
      _thumbnailUrl = null;
      _videoUrl240p = null;
      _videoUrl480p = null;
      _selectedVideoUrl = null;
      _isReel = false;
      _firstImage = _mediaUrls.isNotEmpty ? _mediaUrls.first : null;

      // ✅ التحقق من وجود مشاركة (shared post)
      _isSharedPost = false;
      _sharedPostData = null;
      
      if (m.containsKey('shared_post_id') && m['shared_post_id'] != null && m['shared_post_id'].toString().isNotEmpty) {
        _isSharedPost = true;
        
        _sharedPostData = {
          'id': m['shared_post_id'],
          'type': m['shared_post_type'] ?? m['original_post_type'] ?? 'post',
          'content': m['shared_post_content'] ?? m['original_content'] ?? '',
          'media_url': m['shared_media_url'] ?? m['original_media_url'],
          'media_urls': m['shared_media_urls'] ?? m['original_media_urls'],
          'video_url': m['shared_video_url'] ?? m['original_video_url'],
          'video_url_240p': m['shared_video_url_240p'] ?? m['original_video_url_240p'],
          'video_url_480p': m['shared_video_url_480p'] ?? m['original_video_url_480p'],
          'thumbnail_url': m['shared_thumbnail_url'] ?? m['original_thumbnail_url'],
          'author_name': m['original_author_name'] ?? m['shared_author_name'],
          'author_avatar_url': m['original_author_avatar'] ?? m['shared_author_avatar'],
        };
        
        if (_sharedPostData!['author_name'] == null && m.containsKey('original_author')) {
          try {
            final originalAuthor = m['original_author'] is String 
                ? jsonDecode(m['original_author']) 
                : m['original_author'];
            if (originalAuthor is Map) {
              _sharedPostData!['author_name'] = originalAuthor['name'];
              _sharedPostData!['author_avatar_url'] = originalAuthor['avatar'];
              _sharedPostData!['author_id'] = originalAuthor['id'];
            }
          } catch (e) {
            print('خطأ في فك original_author: $e');
          }
        }
        
        print('📢 تم اكتشاف منشور مشارَك: ${_sharedPostData!['id']}');
      }

      if (m.containsKey('original_author') && !_isSharedPost) {
        try {
          final originalAuthorData = m['original_author'];
          if (originalAuthorData is String) {
            _originalAuthor = jsonDecode(originalAuthorData);
          } else if (originalAuthorData is Map) {
            _originalAuthor = Map<String, dynamic>.from(originalAuthorData);
          }
          print('📢 تم استخراج بيانات المؤلف الأصلي: ${_originalAuthor?['name']}');
        } catch (e) {
          print('خطأ في فك تشفير original_author: $e');
        }
      }

      final rawType = (m['type'] ?? m['post_type'] ?? '').toString().toLowerCase();
      
      if (_mediaUrls.isNotEmpty) {
        for (final url in _mediaUrls) {
          if (url.contains('_240p.mp4')) {
            _videoUrl240p = url;
            print('🎬 تم العثور على فيديو 240p: $url');
          } else if (url.contains('_480p.mp4')) {
            _videoUrl480p = url;
            print('🎬 تم العثور على فيديو 480p: $url');
          } else if (_looksLikeVideo(url) && !url.contains('_240p') && !url.contains('_480p')) {
            _videoUrl480p = url;
            print('🎬 تم العثور على فيديو (جودة افتراضية): $url');
          }
        }
      }
      
      if (_videoUrl240p == null && _videoUrl480p == null) {
        for (final url in _mediaUrls) {
          if (_looksLikeVideo(url)) {
            _videoUrl480p = url;
            _isReel = true;
            break;
          }
        }
      }
      
      if (_videoUrl240p == null && _videoUrl480p == null && m['video_url'] != null) {
        final vu = _extractUrls(m['video_url']);
        if (vu.isNotEmpty) {
          _videoUrl480p = vu.first;
          _isReel = true;
        }
      }
      
      if (_videoUrl240p == null && _videoUrl480p == null && m['video_json'] != null) {
        final jsonUrls = _extractUrls(m['video_json']);
        if (jsonUrls.isNotEmpty) {
          _videoUrl480p = jsonUrls.first;
          _isReel = true;
        }
      }
      
      if (rawType == 'reel') {
        _isReel = true;
      }
      
      if (_isReel) {
        if (_mediaUrls.isNotEmpty && !_looksLikeVideo(_mediaUrls[0])) {
          _thumbnailUrl = _mediaUrls[0];
        }
        
        if (_thumbnailUrl == null) {
          for (final url in _mediaUrls) {
            if (!_looksLikeVideo(url)) {
              _thumbnailUrl = url;
              break;
            }
          }
        }
        
        if (_thumbnailUrl == null && m['thumbnail_url'] != null) {
          _thumbnailUrl = _normalizeUrl(m['thumbnail_url']);
        }
        
        print('🎬 فيديو - thumbnail: $_thumbnailUrl, 240p: $_videoUrl240p, 480p: $_videoUrl480p');
      } else {
        if (_mediaUrls.isNotEmpty) {
          _thumbnailUrl = _mediaUrls.first;
        } else if (m['image_url'] != null) {
          _thumbnailUrl = _normalizeUrl(m['image_url']);
        } else if (m['media_url'] != null) {
          _thumbnailUrl = _normalizeUrl(m['media_url']);
        }
      }

      _reelId = _extractReelId(_id, fallback: (m['id'] ?? '').toString());

      final created = (m['created_at'] ?? widget.createdAt)?.toString();
      _createdAt = created != null ? DateTime.tryParse(created) : widget.createdAt;

      _likes = _asInt(m['v_likes_count'] ?? m['likes_count']);
      _comments = _asInt(m['v_comments_count'] ?? m['comments_count']);
      _views = _asInt(m['v_views_count'] ?? m['views_count']);
      _shares = _asInt(m['v_shares_count'] ?? m['shares_count']);
      _liked = _asBool(m['is_liked']);
      _downloadCount = _asInt(m['download_count']);

      _preferContain = m.containsKey('prefer_contain') ? _asBool(m['prefer_contain']) : true;
      _imagesCount = _asInt(m['images_count']);
      if (_imagesCount == 0) _imagesCount = _mediaUrls.length;

      _videoPrefetched = false;
      
      print('📊 تشخيص المنشور:');
      print('  - id: $_id');
      print('  - type: $rawType');
      print('  - isReel: $_isReel');
      print('  - isSharedPost: $_isSharedPost');
      print('  - videoUrl 240p: $_videoUrl240p');
      print('  - videoUrl 480p: $_videoUrl480p');
      print('  - thumbnailUrl: $_thumbnailUrl');
      
    } else {
      _id = widget.postId ?? '';
      _isReel = false;
      _isSharedPost = false;
      _sharedPostData = null;
      _reelId = null;
      _videoUrl240p = null;
      _videoUrl480p = null;
      _selectedVideoUrl = null;
      _thumbnailUrl = null;
      _authorId = widget.authorId;
      _authorName = (widget.authorName ?? '').trim();
      if (_authorName.isEmpty) _authorName = 'مستخدم';
      _authorAvatar = widget.authorAvatarUrl;
      _content = widget.content ?? '';
      _mediaUrls = _extractUrls(widget.mediaUrl);
      _firstImage = _mediaUrls.isNotEmpty ? _mediaUrls.first : null;
      _thumbnailUrl = _firstImage;
      _createdAt = widget.createdAt;
      _likes = 0;
      _comments = 0;
      _views = 0;
      _shares = 0;
      _liked = false;
      _downloadCount = 0;
      _preferContain = true;
      _imagesCount = _mediaUrls.length;
      _videoPrefetched = false;
      _videoFormat = null;
      _videoLevel = null;
      _videoCompatible = true;
    }
  }

  void _maybePrefetchReelMedia() {
    if (!_isReel) return;
    if (_videoPrefetched) return;
    final v = _getBestVideoUrl();
    if (v != null && v.trim().isNotEmpty) {
      _videoPrefetched = true;
      MediaCache.I.prefetchVideo(v.trim());
    }
  }

  String? _extractReelId(String id, {String? fallback}) {
    if (id.startsWith('reel:')) return id.substring('reel:'.length);
    if (id.startsWith('reels:')) return id.substring('reels:'.length);
    if (fallback != null && fallback.isNotEmpty && !fallback.contains(':')) return fallback;
    return null;
  }

  int _asInt(dynamic v) {
    if (v == null) return 0;
    if (v is int) return v;
    if (v is num) return v.toInt();
    if (v is String) return int.tryParse(v) ?? 0;
    return 0;
  }

  bool _asBool(dynamic v) {
    if (v == null) return false;
    if (v is bool) return v;
    if (v is int) return v != 0;
    if (v is String) return v.toLowerCase() == 'true' || v == '1';
    return false;
  }

  String _relativeTime(DateTime? t) {
    if (t == null) return '';
    final now = DateTime.now();
    final d = now.difference(t);
    if (d.inSeconds < 45) return 'الآن';
    if (d.inMinutes < 1) return 'منذ ${d.inSeconds} ثانية';
    if (d.inMinutes == 1) return 'منذ دقيقة';
    if (d.inMinutes < 60) return 'منذ ${d.inMinutes} دقيقة';
    if (d.inHours == 1) return 'منذ ساعة';
    if (d.inHours < 24) return 'منذ ${d.inHours} ساعة';
    if (d.inDays == 1) return 'أمس';
    if (d.inDays < 7) return 'منذ ${d.inDays} يوم';
    if (d.inDays < 30) {
      final w = (d.inDays / 7).floor();
      return w == 1 ? 'منذ أسبوع' : 'منذ $w أسابيع';
    }
    if (d.inDays < 365) {
      final m = (d.inDays / 30).floor();
      return m == 1 ? 'منذ شهر' : 'منذ $m أشهر';
    }
    final y = (d.inDays / 365).floor();
    return y == 1 ? 'منذ سنة' : 'منذ $y سنوات';
  }

  bool _isConflict(Object e) {
    final s = e.toString().toLowerCase();
    return s.contains('409') ||
        s.contains('duplicate') ||
        s.contains('already exists') ||
        s.contains('unique constraint') ||
        s.contains('violates unique') ||
        s.contains('conflict');
  }

  bool _isBadRequest(Object e) {
    final s = e.toString().toLowerCase();
    return s.contains('400') || s.contains('bad request');
  }

  Future<void> _refreshCounts() async {
    if (_id.isEmpty || !_isMounted) return;
    try {
      final row = await _sb
          .from('posts_with_counts_view')
          .select('v_likes_count, v_comments_count, v_views_count, v_shares_count, is_liked, download_count')
          .eq('id', _id)
          .maybeSingle();

      if (row != null && _isMounted) {
        setState(() {
          _likes   = _asInt(row['v_likes_count']);
          _comments= _asInt(row['v_comments_count']);
          _views   = _asInt(row['v_views_count']);
          _shares  = _asInt(row['v_shares_count']);
          _downloadCount = _asInt(row['download_count']);
          if (row['is_liked'] != null) _liked = _asBool(row['is_liked']);
        });
        _emitChanged();
      }
    } catch (e) {
      print('⚠️ Error refreshing counts: $e');
    }
  }

  Future<void> _toggleLike() async {
    if (_id.isEmpty || !_isMounted) return;
    
    final uid = _sb.auth.currentUser?.id;
    if (uid == null) {
      _snack('يلزم تسجيل الدخول');
      return;
    }
    
    setState(() {
      _liked = !_liked;
      _likes += _liked ? 1 : -1;
    });

    try {
      if (_liked) {
        await _sb.from('likes').upsert(
          {'post_id': _id, 'user_id': uid},
          onConflict: 'post_id,user_id',
        );
      } else {
        await _sb.from('likes').delete().match({'post_id': _id, 'user_id': uid});
      }
      _emitChanged();
      _refreshCounts();
    } catch (e) {
      if (_liked && _isConflict(e)) {
        _emitChanged();
        _refreshCounts();
        return;
      }
      if (_isMounted) {
        setState(() {
          _liked = !_liked;
          _likes += _liked ? 1 : -1;
        });
      }
      _snack('تعذّر تعديل الإعجاب');
      _refreshCounts();
    }
  }

  Future<void> _registerViewOnce() async {
    if (_id.isEmpty || _isReel || !_isMounted) return;
    if (_viewSent || _viewedCache.contains(_id)) return;
    _viewSent = true;
    _viewedCache.add(_id);

    if (_isMounted) {
      setState(() => _views += 1);
    }
    _emitChanged();

    try {
      final uid = _sb.auth.currentUser?.id;
      if (uid != null) {
        try {
          await _sb.from('views').upsert(
            {'post_id': _id, 'user_id': uid},
            onConflict: 'post_id,user_id',
          );
        } catch (e) {
          if (_isBadRequest(e)) {
            try {
              await _sb.from('views').insert({'post_id': _id, 'user_id': uid});
            } catch (ee) {
              if (!_isConflict(ee)) rethrow;
            }
          } else if (!_isConflict(e)) {
            rethrow;
          }
        }
      } else {
        try {
          await _sb.from('views').insert({'post_id': _id});
        } catch (e) {
          if (!_isConflict(e)) rethrow;
        }
      }
    } catch (_) {}
    _refreshCounts();
  }

  // ✅ تنزيل الفيديو
  Future<void> _downloadVideo() async {
    final downloadUrl = _selectedVideoUrl ?? _getBestVideoUrl();
    
    if (downloadUrl == null || downloadUrl.isEmpty) {
      _snack('❌ لا يوجد فيديو للتنزيل');
      return;
    }

    if (kIsWeb) {
      _snack('🌐 جاري فتح الرابط...');
      try {
        final Uri uri = Uri.parse(downloadUrl);
        if (await canLaunchUrl(uri)) {
          await launchUrl(uri, mode: LaunchMode.externalApplication);
          _snack('✅ تم فتح الرابط');
        } else {
          _snack('❌ لا يمكن فتح الرابط');
        }
      } catch (e) {
        _snack('❌ تعذر فتح الرابط');
      }
      return;
    }

    try {
      if (!await _requestPermissions()) return;

      setState(() => _isDownloading = true);
      _snack('⏬ جاري التحميل...');

      final response = await http.get(Uri.parse(downloadUrl));
      if (response.statusCode != 200) {
        throw Exception('فشل التحميل');
      }

      final dir = await getTemporaryDirectory();
      final fileName = 'reel_${DateTime.now().millisecondsSinceEpoch}.mp4';
      final file = File('${dir.path}/$fileName');
      await file.writeAsBytes(response.bodyBytes);

      _snack('💾 جاري الحفظ...');
      await Gal.putVideo(file.path);
      
      try { await file.delete(); } catch (_) {}

      final uid = _sb.auth.currentUser?.id;
      if (uid != null) {
        try {
          await _sb.rpc('increment_download_count', params: {'post_id': _id});
          setState(() {
            _downloadCount++;
          });
        } catch (e) {
          print('⚠️ فشل تحديث عداد التنزيل: $e');
        }
      }

      if (mounted && _isMounted) _snack('✅ تم حفظ الفيديو');
    } catch (e) {
      print('❌ خطأ في التنزيل: $e');
      if (mounted && _isMounted) _snack('❌ حدث خطأ');
    } finally {
      if (mounted && _isMounted) setState(() => _isDownloading = false);
    }
  }

  // ✅ تنزيل الصور
  Future<void> _downloadImage(String imageUrl) async {
    if (imageUrl.isEmpty) {
      _snack('❌ لا توجد صورة للتنزيل');
      return;
    }

    if (kIsWeb) {
      _snack('🌐 جاري فتح الرابط...');
      try {
        final Uri uri = Uri.parse(imageUrl);
        if (await canLaunchUrl(uri)) {
          await launchUrl(uri, mode: LaunchMode.externalApplication);
          _snack('✅ تم فتح الرابط');
        } else {
          _snack('❌ لا يمكن فتح الرابط');
        }
      } catch (e) {
        _snack('❌ تعذر فتح الرابط');
      }
      return;
    }

    try {
      if (!await _requestPermissions()) return;

      setState(() => _isDownloadingImage = true);
      _snack('⏬ جاري تحميل الصورة...');

      final response = await http.get(Uri.parse(imageUrl));
      if (response.statusCode != 200) {
        throw Exception('فشل التحميل');
      }

      final dir = await getTemporaryDirectory();
      final fileName = 'image_${DateTime.now().millisecondsSinceEpoch}.jpg';
      final file = File('${dir.path}/$fileName');
      await file.writeAsBytes(response.bodyBytes);

      _snack('💾 جاري الحفظ...');
      await Gal.putImage(file.path);
      
      try { await file.delete(); } catch (_) {}

      if (mounted && _isMounted) _snack('✅ تم حفظ الصورة');
    } catch (e) {
      print('❌ خطأ في تنزيل الصورة: $e');
      if (mounted && _isMounted) _snack('❌ حدث خطأ');
    } finally {
      if (mounted && _isMounted) setState(() => _isDownloadingImage = false);
    }
  }

  Future<bool> _requestPermissions() async {
    if (kIsWeb) return true;
    
    try {
      if (Platform.isAndroid) {
        if (await Permission.photos.isDenied) await Permission.photos.request();
        if (await Permission.videos.isDenied) await Permission.videos.request();
        if (await Permission.audio.isDenied) await Permission.audio.request();
        if (await Permission.storage.isDenied) await Permission.storage.request();
      }
      
      final status = await Gal.requestAccess();
      if (!status) {
        _snack('⚠️ الرجاء السماح بالوصول إلى المعرض');
        return false;
      }
      return true;
    } catch (e) {
      print('❌ خطأ في طلب الصلاحيات: $e');
      return false;
    }
  }

  // ✅ مشاركة محسنة
  Future<void> _sharePost() async {
    if (_id.isEmpty || !_isMounted) return;
    
    final me = _sb.auth.currentUser?.id;
    final shareTextWithMention = 'شارك هذا المنشور من @${_authorName} #${_authorName.replaceAll(' ', '')}';
    
    final result = await showModalBottomSheet<int>(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      backgroundColor: AppColors.bgSecondary,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                'مشاركة المنشور',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.white),
              ),
            ),
            const Divider(height: 1, color: Colors.white24),
            
            ListTile(
              leading: CircleAvatar(
                backgroundColor: AppColors.ambientBlue.withOpacity(0.1),
                child: Icon(Icons.person, color: AppColors.ambientBlue),
              ),
              title: const Text('المشاركة في الملف الشخصي', style: TextStyle(color: Colors.white)),
              subtitle: Text('@$_authorName', style: const TextStyle(color: Colors.white54, fontSize: 12)),
              onTap: () => Navigator.pop(context, 1),
            ),
            
            ListTile(
              leading: CircleAvatar(
                backgroundColor: AppColors.ambientPurple.withOpacity(0.1),
                child: Icon(Icons.message, color: AppColors.ambientPurple),
              ),
              title: const Text('المشاركة في الرسائل', style: TextStyle(color: Colors.white)),
              subtitle: Text('@$_authorName', style: const TextStyle(color: Colors.white54, fontSize: 12)),
              onTap: () => Navigator.pop(context, 2),
            ),
            
            ListTile(
              leading: CircleAvatar(
                backgroundColor: Colors.redAccent.withOpacity(0.1),
                child: Icon(Icons.share, color: Colors.redAccent),
              ),
              title: const Text('مشاركة خارجية', style: TextStyle(color: Colors.white)),
              subtitle: Text('@$_authorName', style: const TextStyle(color: Colors.white54, fontSize: 12)),
              onTap: () => Navigator.pop(context, 3),
            ),
            
            ListTile(
              leading: const CircleAvatar(
                backgroundColor: Colors.grey,
                child: Icon(Icons.close, color: Colors.white),
              ),
              title: const Text('إلغاء', style: TextStyle(color: Colors.white)),
              onTap: () => Navigator.pop(context, 0),
            ),
          ],
        ),
      ),
    );

    if (result == null || result == 0) return;

    if (_isMounted) {
      setState(() => _shares += 1);
    }
    _emitChanged();

    switch (result) {
      case 1:
        await _shareToProfile();
        break;
      case 2:
        await _shareToMessages();
        break;
      case 3:
        await _shareExternal();
        break;
    }

    _refreshCounts();
  }

  Future<void> _shareToProfile() async {
    final me = _sb.auth.currentUser?.id;
    if (me == null) {
      _snack('يلزم تسجيل الدخول للمشاركة');
      return;
    }

    String? shareText = await showDialog<String>(
      context: context,
      builder: (context) => _ShareTextDialog(
        initialText: _content.isNotEmpty 
            ? 'شارك هذا المنشور من @$_authorName #${_authorName.replaceAll(' ', '')}\n\n$_content' 
            : 'شارك هذا المنشور من @$_authorName #${_authorName.replaceAll(' ', '')}',
      ),
    );

    if (shareText == null) return;

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => const Center(
        child: CircularProgressIndicator(),
      ),
    );

    try {
      final Map<String, dynamic> postData = {
        'user_id': me,
        'content': shareText,
        'created_at': DateTime.now().toUtc().toIso8601String(),
        'type': _isReel ? 'reel' : 'share',
      };
      
      if (!_isReel) {
        postData['shared_post_id'] = _id;
      }
      
      final Map<String, dynamic> originalAuthor = {};
      
      if (_authorId != null && _authorId!.isNotEmpty) {
        originalAuthor['id'] = _authorId;
      }
      
      if (_authorName.isNotEmpty) {
        originalAuthor['name'] = _authorName;
      }
      
      if (_authorAvatar != null && _authorAvatar!.isNotEmpty) {
        originalAuthor['avatar'] = _authorAvatar;
      }
      
      if (originalAuthor.isNotEmpty) {
        postData['original_author'] = jsonEncode(originalAuthor);
      }
      
      if (_isReel) {
        final List<String> mediaList = [];
        
        if (_thumbnailUrl != null && _thumbnailUrl!.isNotEmpty && !_looksLikeVideo(_thumbnailUrl)) {
          mediaList.add(_thumbnailUrl!);
          postData['thumbnail_url'] = _thumbnailUrl;
        }
        
        final videoUrl = _getBestVideoUrl();
        if (videoUrl != null && videoUrl.isNotEmpty) {
          mediaList.add(videoUrl);
          postData['video_url'] = videoUrl;
        }
        
        if (_videoFormat != null) postData['video_format'] = _videoFormat;
        if (_videoLevel != null) postData['video_level'] = _videoLevel;
        postData['video_compatible'] = _videoCompatible;
        
        if (mediaList.isNotEmpty) {
          postData['media_urls'] = mediaList;
          postData['media_url'] = mediaList.first;
        }
      } else {
        if (_mediaUrls.isNotEmpty) {
          postData['media_urls'] = _mediaUrls;
          postData['media_url'] = _mediaUrls.first;
        }
        
        if (_thumbnailUrl != null && _thumbnailUrl!.isNotEmpty) {
          postData['thumbnail_url'] = _thumbnailUrl;
        }
      }
      
      try {
        await _sb.from('posts').insert(postData);
      } catch (e) {
        print('⚠️ خطأ في الإدراج الأول: $e');
        
        final Map<String, dynamic> simplifiedData = {
          'user_id': me,
          'content': shareText,
          'created_at': DateTime.now().toUtc().toIso8601String(),
          'type': _isReel ? 'reel' : 'share',
        };
        
        if (!_isReel) {
          simplifiedData['shared_post_id'] = _id;
        }
        
        if (originalAuthor.isNotEmpty) {
          simplifiedData['original_author'] = jsonEncode(originalAuthor);
        }
        
        if (_isReel) {
          final videoUrl = _getBestVideoUrl();
          if (videoUrl != null && videoUrl.isNotEmpty) {
            simplifiedData['video_url'] = videoUrl;
          }
          if (_thumbnailUrl != null && _thumbnailUrl!.isNotEmpty) {
            simplifiedData['thumbnail_url'] = _thumbnailUrl;
          }
          if (_videoFormat != null) simplifiedData['video_format'] = _videoFormat;
          if (_videoLevel != null) simplifiedData['video_level'] = _videoLevel;
          simplifiedData['video_compatible'] = _videoCompatible;
        } else {
          if (_mediaUrls.isNotEmpty) {
            simplifiedData['media_url'] = _mediaUrls.first;
          }
        }
        
        await _sb.from('posts').insert(simplifiedData);
      }

      if (_isMounted) Navigator.pop(context);
      _snack('✅ تمت المشاركة في ملفك الشخصي');

      try {
        await _sb.from('shares').upsert(
          {'post_id': _id, 'user_id': me},
          onConflict: 'post_id,user_id',
        );
      } catch (_) {}
      
    } catch (e) {
      if (_isMounted) Navigator.pop(context);
      print('❌ خطأ في المشاركة: $e');
      _snack('فشلت المشاركة: ${e.toString()}');
    }
  }

  Future<void> _shareToMessages() async {
    final me = _sb.auth.currentUser?.id;
    if (me == null) {
      _snack('يلزم تسجيل الدخول للمشاركة');
      return;
    }

    String? shareText = await showDialog<String>(
      context: context,
      builder: (context) => _ShareTextDialog(
        initialText: _content.isNotEmpty 
            ? 'شارك هذا المنشور من @$_authorName #${_authorName.replaceAll(' ', '')}\n\n$_content' 
            : 'شارك هذا المنشور من @$_authorName #${_authorName.replaceAll(' ', '')}',
      ),
    );

    if (shareText == null) return;

    try {
      final shareData = {
        'id': _id,
        'content': shareText,
        'shareText': shareText,
        'mediaUrls': _mediaUrls,
        'mediaUrl': _mediaUrls.isNotEmpty ? _mediaUrls.first : null,
        'thumbnailUrl': _thumbnailUrl,
        'videoUrl': _getBestVideoUrl(),
        'isReel': _isReel,
        'authorName': _authorName,
        'authorId': _authorId,
        'authorAvatar': _authorAvatar,
        'videoFormat': _videoFormat,
        'videoLevel': _videoLevel,
        'videoCompatible': _videoCompatible,
      };
      
      final result = await Navigator.of(context).pushNamed(
        '/messages',
        arguments: {
          'sharePost': shareData,
        },
      );

      if (result == true) {
        _snack('✅ تم إرسال المنشور');

        try {
          await _sb.from('shares').upsert(
            {'post_id': _id, 'user_id': me},
            onConflict: 'post_id,user_id',
          );
        } catch (_) {}
      }
    } catch (e) {
      print('❌ خطأ في المشاركة بالرسائل: $e');
      _snack('فشلت المشاركة في الرسائل');
    }
  }

  Future<void> _shareExternal() async {
    final shareTextWithMention = 'شارك هذا المنشور من @$_authorName #${_authorName.replaceAll(' ', '')}';
    final textParts = <String>[];
    if (_content.trim().isNotEmpty) textParts.add(_content.trim());
    
    textParts.add(shareTextWithMention);
    textParts.add('https://vinto.app/post/$_id');
    
    if (_mediaUrls.isNotEmpty) {
      await Share.share(textParts.join('\n\n') + '\n\n' + _mediaUrls.first);
    } else {
      await Share.share(textParts.join('\n\n'));
    }

    try {
      final uid = _sb.auth.currentUser?.id;
      if (uid != null) {
        await _sb.from('shares').upsert(
          {'post_id': _id, 'user_id': uid},
          onConflict: 'post_id,user_id',
        );
      } else {
        await _sb.from('shares').insert({'post_id': _id});
      }
    } catch (_) {}
  }

  Future<void> _openProfileByUsername(String username) async {
    try {
      Map<String, dynamic>? row = await _sb
          .from('profiles')
          .select('id, name, full_name')
          .or('name.ilike.%$username%,full_name.ilike.%$username%')
          .maybeSingle();

      if (row == null) {
        final list = await _sb
            .from('profiles')
            .select('id, name, full_name')
            .or('name.ilike.%$username%,full_name.ilike.%$username%')
            .limit(1);
        if (list is List && list.isNotEmpty) {
          row = (list.first as Map<String, dynamic>);
        }
      }

      if (!_isMounted) return;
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

  Future<void> _editPost() async {
    if (_id.isEmpty) return;
    if (_isReel) {
      _openReelView();
      return;
    }

    final me = _sb.auth.currentUser?.id;
    if (me == null || me != _authorId) {
      _snack('لا تملك صلاحية تعديل هذا المنشور');
      return;
    }

    final newText = await showDialog<String>(
      context: context,
      builder: (_) => _MentionEditDialog(initial: _content),
    );

    if (newText == null) return;
    final normalized = newText.trim();
    if (normalized == _content.trim()) return;

    try {
      Map<String, dynamic>? unified;

      try {
        final rpcRes = await _sb.rpc('rpc_update_post_content', params: {
          'p_post_id': _id,
          'p_new_content': normalized,
        });
        if (rpcRes is Map<String, dynamic> && (rpcRes['id']?.toString() == _id)) {
          unified = Map<String, dynamic>.from(rpcRes);
        }
      } catch (_) {}

      if (unified == null) {
        await _sb
            .from('posts')
            .update({
              'body': normalized,
              'updated_at': DateTime.now().toUtc().toIso8601String(),
            })
            .eq('id', _id)
            .eq('user_id', me);

        unified = await _selectOneFromView(_id);
      }

      if (unified != null) {
        _applyUnifiedRow(unified, overrideContent: normalized);
        _snack('تم تحديث المنشور');
      } else {
        if (_isMounted) setState(() => _content = normalized);
        _emitChanged();
        _snack('تم التحديث محليًا (تعذّر جلب الصفّ من العرض)');
      }
    } catch (e) {
      _snack('تعذّر التحديث: $e');
    }
  }

  Future<Map<String, dynamic>?> _selectOneFromView(String postId) async {
    try {
      final row = await _sb
          .from('posts_with_counts_view')
          .select(r'''
            id, author_id, author_name, author_avatar_url,
            content, body, caption,
            media_url, media_urls, image_url, images, images_count, prefer_contain,
            created_at,
            v_likes_count, v_comments_count, v_views_count, v_shares_count,
            is_liked,
            video_format, video_level, video_compatible, download_count
          ''')
          .eq('id', postId)
          .maybeSingle();

      return (row == null) ? null : Map<String, dynamic>.from(row);
    } catch (e) {
      print('⚠️ Error selecting from view: $e');
      return null;
    }
  }

  void _applyUnifiedRow(Map<String, dynamic> m, {String? overrideContent}) {
    final newContent = overrideContent ?? (m['content'] ?? m['body'] ?? m['caption'] ?? '').toString();

    if (!_isMounted) return;
    
    setState(() {
      _authorId     = (m['author_id'] ?? _authorId)?.toString();
      _authorName   = (m['author_name'] ?? _authorName ?? 'مستخدم').toString();
      _authorAvatar = (m['author_avatar_url'] ?? _authorAvatar)?.toString();
      _content      = newContent;
      _mediaUrls   = _collectAllMedia(m);
      _firstImage  = _mediaUrls.isNotEmpty ? _mediaUrls.first : null;

      int _int(dynamic v) => _asInt(v);
      _likes    = _int(m['v_likes_count'] ?? m['likes_count']);
      _comments = _int(m['v_comments_count'] ?? m['comments_count']);
      _views    = _int(m['v_views_count'] ?? m['views_count']);
      _shares   = _int(m['v_shares_count'] ?? m['shares_count']);
      _downloadCount = _int(m['download_count']);
      _liked    = _asBool(m['is_liked']);

      _preferContain = m.containsKey('prefer_contain') ? _asBool(m['prefer_contain']) : true;
      _imagesCount   = _asInt(m['images_count']);
      if (_imagesCount == 0) _imagesCount = _mediaUrls.length;

      final s = (m['created_at'] ?? _createdAt)?.toString();
      _createdAt = s != null ? DateTime.tryParse(s) ?? _createdAt : _createdAt;
      
      _videoFormat = m['video_format']?.toString();
      _videoLevel = m['video_level']?.toString();
      _videoCompatible = m['video_compatible'] ?? true;
    });

    _emitChanged();
  }

  Future<void> _deletePost() async {
    if (_id.isEmpty) return;
    if (_isReel) {
      _openReelView();
      return;
    }

    final me = _sb.auth.currentUser?.id;
    if (me == null) {
      _snack('يلزم تسجيل الدخول');
      return;
    }
    if (_authorId == null || _authorId != me) {
      _snack('لا تملك صلاحية حذف هذا المنشور');
      return;
    }

    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('حذف المنشور'),
        content: const Text('هل أنت متأكد من حذف المنشور؟ لا يمكن التراجع.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('حذف')),
        ],
      ),
    );
    if (ok != true) return;

    try {
      final success = await PostBridge.deletePost(postId: _id, currentUserId: me);
      if (success) {
        widget.onDeleted?.call();
      } else {
        _snack('تعذّر الحذف: تحقق من صلاحيات RLS لجدول posts');
      }
    } catch (e) {
      _snack('تعذّر الحذف: $e');
    }
  }

  Future<bool> _tryPush(String route, {Object? args}) async {
    try {
      await Navigator.of(context).pushNamed(route, arguments: args ?? _id);
      await _refreshCounts();
      return true;
    } catch (_) {
      return false;
    }
  }

  void _openComments() async {
    if (_id.isEmpty) return;
    
    final args = {'postId': _id};
    
    final navigated = await _tryPush('/posts/comments', args: args) ||
                     await _tryPush('/post/comments', args: args) ||
                     await _tryPush('/comments', args: args);
    
    if (!navigated) {
      _snack('لم يتم العثور على صفحة التعليقات');
    }
  }

  void _openAuthorProfile() {
    if (_authorId != null && _authorId!.isNotEmpty) {
      Navigator.of(context).pushNamed('/profile', arguments: _authorId).catchError((_) {
        Navigator.of(context).pushNamed('/profiles', arguments: _authorId).catchError((_) {
          _snack('مسار الملف الشخصي غير مُسجّل.');
        });
      });
    }
  }

  void _openOriginalAuthorProfile(String? authorId) {
    if (authorId != null && authorId.isNotEmpty) {
      Navigator.of(context).pushNamed('/profile', arguments: authorId).catchError((_) {
        Navigator.of(context).pushNamed('/profiles', arguments: authorId).catchError((_) {
          _snack('مسار الملف الشخصي غير مُسجّل.');
        });
      });
    }
  }

  void _setActive(bool v) {
    if (!_isReel || !_isMounted) return;
    if (_reelActive == v) return;
    
    setState(() {
      _reelActive = v;
      _videoIsActive = v;
    });
    
    if (v) {
      WakelockPlus.enable();
      _currentPosition = Duration.zero;
    } else {
      WakelockPlus.disable();
    }
  }

  void _openImageViewer(int initialIndex) {
    if (_mediaUrls.isEmpty) return;

    int index = initialIndex.clamp(0, _mediaUrls.length - 1);
    showDialog(
      context: context,
      barrierColor: Colors.black.withOpacity(.9),
      builder: (_) {
        return StatefulBuilder(
          builder: (ctx, setS) => GestureDetector(
            onTap: () => Navigator.pop(ctx),
            child: Stack(
              alignment: Alignment.center,
              children: [
                PageView.builder(
                  controller: PageController(initialPage: index),
                  onPageChanged: (i) => setS(() => index = i),
                  itemCount: _mediaUrls.length,
                  itemBuilder: (c, i) => InteractiveViewer(
                    minScale: .5,
                    maxScale: 4,
                    child: CachedNetworkImage(
                      imageUrl: _mediaUrls[i],
                      cacheManager: MediaCache.I.imagesCache,
                      fit: BoxFit.contain,
                      placeholder: (_, __) => const Center(child: CircularProgressIndicator()),
                      errorWidget: (_, __, ___) => const SizedBox.shrink(),
                    ),
                  ),
                ),
                Positioned(
                  bottom: 24,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: List.generate(_mediaUrls.length, (i) {
                      final active = i == index;
                      return Container(
                        width: active ? 10 : 6,
                        height: active ? 10 : 6,
                        margin: const EdgeInsets.symmetric(horizontal: 4),
                        decoration: BoxDecoration(
                          color: active ? Colors.white : Colors.white54,
                          shape: BoxShape.circle,
                        ),
                      );
                    }),
                  ),
                ),
                Positioned(
                  top: 32,
                  right: 16,
                  child: IconButton(
                    onPressed: () => Navigator.pop(ctx),
                    icon: const Icon(Icons.close, color: Colors.white),
                  ),
                ),
                if (_mediaUrls.isNotEmpty && index < _mediaUrls.length)
                  Positioned(
                    bottom: 32,
                    right: 16,
                    child: GestureDetector(
                      onTap: () => _downloadImage(_mediaUrls[index]),
                      child: Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: Colors.black.withOpacity(0.6),
                          borderRadius: BorderRadius.circular(30),
                        ),
                        child: _isDownloadingImage
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                              )
                            : const Icon(Icons.download, color: Colors.white, size: 20),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _emitChanged() {
    if (widget.onChanged == null) return;
    final base = widget.post != null ? Map<String, dynamic>.from(widget.post!) : <String, dynamic>{};
    base['id'] = _id;
    base['author_id'] = _authorId;
    base['author_name'] = _authorName;
    base['author_avatar_url'] = _authorAvatar;
    base['content'] = _content;

    base['media_urls'] = _mediaUrls;
    base['images'] = _mediaUrls;
    base['image_url'] = _mediaUrls.isNotEmpty ? _mediaUrls.first : null;
    base['media_url'] = _mediaUrls.isNotEmpty ? _mediaUrls.first : null;
    base['images_count'] = _imagesCount;
    base['prefer_contain'] = _preferContain;

    base['created_at'] = _createdAt?.toIso8601String();
    base['likes_count'] = _likes;
    base['comments_count'] = _comments;
    base['views_count'] = _views;
    base['shares_count'] = _shares;
    base['download_count'] = _downloadCount;
    base['is_liked'] = _liked;

    base['video_format'] = _videoFormat;
    base['video_level'] = _videoLevel;
    base['video_compatible'] = _videoCompatible;

    if (_isReel) base['type'] = 'reel';
    widget.onChanged!(base);
  }

  void _snack(String msg) {
    if (!_isMounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Widget _buildOriginalAuthor() {
    if (_originalAuthor == null) return const SizedBox.shrink();
    
    final originalAuthorId = _originalAuthor!['id']?.toString();
    final originalAuthorName = _originalAuthor!['name']?.toString() ?? 'مستخدم';
    final originalAuthorAvatar = _originalAuthor!['avatar']?.toString();
    
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.ambientBlue.withOpacity(0.05),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: AppColors.ambientBlue.withOpacity(0.2),
          width: 1,
        ),
      ),
      child: Row(
        children: [
          GestureDetector(
            onTap: () => _openOriginalAuthorProfile(originalAuthorId),
            child: Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: AppColors.ambientBlue.withOpacity(0.3),
                  width: 1,
                ),
              ),
              child: ClipOval(
                child: (originalAuthorAvatar != null && originalAuthorAvatar.isNotEmpty)
                    ? CachedNetworkImage(
                        imageUrl: originalAuthorAvatar,
                        cacheManager: MediaCache.I.imagesCache,
                        width: double.infinity,
                        height: double.infinity,
                        fit: BoxFit.cover,
                        placeholder: (_, __) => Container(
                          color: AppColors.bgSecondary,
                          child: const Center(child: Icon(Icons.person, color: Colors.white, size: 16)),
                        ),
                        errorWidget: (_, __, ___) => Container(
                          color: AppColors.bgSecondary,
                          child: const Center(child: Icon(Icons.person, color: Colors.white, size: 16)),
                        ),
                      )
                    : Container(
                        color: AppColors.bgSecondary,
                        child: const Center(child: Icon(Icons.person, color: Colors.white, size: 16)),
                      ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'تمت المشاركة من',
                  style: TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 12,
                  ),
                ),
                const SizedBox(height: 2),
                GestureDetector(
                  onTap: () => _openOriginalAuthorProfile(originalAuthorId),
                  child: Text(
                    originalAuthorName,
                    style: TextStyle(
                      color: AppColors.ambientBlue,
                      fontWeight: FontWeight.w600,
                      fontSize: 14,
                      decoration: TextDecoration.underline,
                      decorationColor: AppColors.ambientBlue.withOpacity(0.3),
                    ),
                  ),
                ),
              ],
            ),
          ),
          Icon(
            Icons.share,
            size: 16,
            color: AppColors.ambientBlue.withOpacity(0.5),
          ),
        ],
      ),
    ).animate().fadeIn(duration: 300.ms);
  }

  // ✅ بناء شريط التقدم
  Widget _buildProgressBar() {
    if (_totalDuration.inSeconds == 0) return const SizedBox.shrink();
    
    final progress = _totalDuration.inSeconds > 0 
        ? _currentPosition.inSeconds / _totalDuration.inSeconds 
        : 0.0;
    
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          height: 3,
          width: double.infinity,
          color: Colors.white.withOpacity(0.3),
          child: Align(
            alignment: Alignment.centerLeft,
            child: FractionallySizedBox(
              widthFactor: progress.clamp(0.0, 1.0),
              child: Container(
                color: Colors.red,
                height: 3,
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              Text(
                _formatDuration(_currentPosition),
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  shadows: [Shadow(blurRadius: 2, color: Colors.black)],
                ),
              ),
              const SizedBox(width: 4),
              Text(
                '/',
                style: const TextStyle(color: Colors.white70, fontSize: 12),
              ),
              const SizedBox(width: 4),
              Text(
                _formatDuration(_totalDuration),
                style: const TextStyle(
                  color: Colors.white70,
                  fontSize: 12,
                  shadows: [Shadow(blurRadius: 2, color: Colors.black)],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  String _formatDuration(Duration duration) {
    String twoDigits(int n) => n.toString().padLeft(2, '0');
    final minutes = twoDigits(duration.inMinutes.remainder(60));
    final seconds = twoDigits(duration.inSeconds.remainder(60));
    return '$minutes:$seconds';
  }

  // ✅ بناء قسم الوسائط للريلز
  Widget _buildMediaSection() {
    if (_isReel) {
      final videoUrl = _getCurrentVideoUrl();
      final coverImage = _thumbnailUrl;
      
      // ✅ تحديد حجم الفيديو ونمط العرض حسب الوضع
      final bool isPlayerMode = widget.openInPlayer;
      
      double videoHeight;
      BoxFit videoFit;
      
if (isPlayerMode) {
  // ✅ وضع عارض الفيديو: حجم مناسب مع BoxFit.cover لملء الشاشة
  videoHeight = MediaQuery.of(context).size.height * 0.6;
  videoFit = BoxFit.cover;
} else {
  // ✅ وضع الريلز العادي: ملء الشاشة
  videoHeight = MediaQuery.of(context).size.height * 0.75;
  videoFit = BoxFit.cover;
}

      return Container(
        width: double.infinity,
        height: videoHeight,
        margin: const EdgeInsets.symmetric(vertical: 0),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(isPlayerMode ? 12 : 0),
          child: VisibilityDetector(
            key: ValueKey('reel-post-${_id}_$_currentQuality'),
            onVisibilityChanged: (info) {
              if (!_isMounted) return;
              
              if (info.visibleFraction > 0.20) {
                _maybePrefetchReelMedia();
              }

              _lastVisibleFraction = info.visibleFraction;
              
              if (widget.listIndex != null) {
                _PostCardRegistry.reportPosition(
                  id: _id,
                  index: widget.listIndex!,
                  fraction: _lastVisibleFraction,
                );
              }
              
              _PostCardRegistry.reportVisibility(
                id: _id,
                isReel: true,
                fraction: _lastVisibleFraction,
                pageVisible: widget.pageVisible,
              );
            },
            child: Stack(
              fit: StackFit.expand,
              children: [
                GestureDetector(
                  onTap: _handleVideoTap,
                  child: ReelPlayer(
                    key: _videoPlayerKey,
                    reelId: _reelId ?? _id,
                    videoUrl: videoUrl ?? '',
                    thumbnailUrl: coverImage,
                    autoplay: _reelActive,
                    visible: widget.pageVisible && _reelActive,
                    loop: true,
                    fit: videoFit,
                    onError: (error, url) {
                      print('❌ ReelPlayer error in PostCard: $error');
                      if (_isMounted) {
                        if (_currentQuality == '480p' && _videoUrl240p != null) {
                          _fallbackToLowerQuality();
                        } else {
                          setState(() {
                            _hasError = true;
                            _errorMessage = 'تعذر تشغيل الفيديو';
                          });
                        }
                      }
                    },
                    onReady: () {
                      print('✅ ReelPlayer ready in PostCard');
                      if (_isMounted) {
                        setState(() {
                          _hasError = false;
                          _errorMessage = null;
                        });
                      }
                    },
                    onStateChanged: (isPlaying) {
                      if (_isMounted && _reelActive != isPlaying) {
                        _setActive(isPlaying);
                      }
                    },
                    onProgress: (position, duration) {
                      if (_isMounted) {
                        setState(() {
                          _currentPosition = position;
                          _totalDuration = duration;
                        });
                      }
                    },
                    videoFormat: _videoFormat,
                    videoLevel: _videoLevel,
                    videoCompatible: _videoCompatible,
                    onQualityChanged: (quality, newUrl, position) {
                      print('🎬 Quality changed in PostCard: $quality');
                      setState(() {
                        _currentQuality = quality;
                        if (quality == '240p' && _videoUrl240p != null) {
                          _selectedVideoUrl = _preferHls(_videoUrl240p!);
                        } else if (quality == '480p' && _videoUrl480p != null) {
                          _selectedVideoUrl = _preferHls(_videoUrl480p!);
                        }
                        _videoPlayerKey = UniqueKey();
                      });
                    },
                  ),
                ),
                
                // ✅ شريط التقدم
                Positioned(
                  bottom: 0,
                  left: 0,
                  right: 0,
                  child: _buildProgressBar(),
                ),
                
                // ✅ زر الجودة
                Positioned(
                  top: 12,
                  left: 12,
                  child: GestureDetector(
                    onTap: _showQualitySelector,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: Colors.black.withOpacity(0.6),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: _getQualityColor(),
                          width: 1,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            _currentQuality == '480p' ? Icons.hd : 
                            (_currentQuality == '240p' ? Icons.sd : Icons.auto_awesome),
                            size: 14, 
                            color: _getQualityColor(),
                          ),
                          const SizedBox(width: 4),
                          Text(
                            _currentQuality,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                
                // ✅ اسم المستخدم وصورته (في وضع الريلز العادي فقط)
                if (!widget.openInPlayer)
                  Positioned(
                    top: 50,
                    right: 16,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        GestureDetector(
                          onTap: _openAuthorProfile,
                          child: Container(
                            width: 40,
                            height: 40,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(color: Colors.white, width: 1.5),
                            ),
                            child: ClipOval(
                              child: (_authorAvatar != null && _authorAvatar!.isNotEmpty)
                                  ? CachedNetworkImage(
                                      imageUrl: _authorAvatar!,
                                      cacheManager: MediaCache.I.imagesCache,
                                      fit: BoxFit.cover,
                                      placeholder: (_, __) => Container(
                                        color: Colors.grey[800],
                                        child: const Center(child: Icon(Icons.person, color: Colors.white, size: 20)),
                                      ),
                                      errorWidget: (_, __, ___) => Container(
                                        color: Colors.grey[800],
                                        child: const Center(child: Icon(Icons.person, color: Colors.white, size: 20)),
                                      ),
                                    )
                                  : Container(
                                      color: Colors.grey[800],
                                      child: const Center(child: Icon(Icons.person, color: Colors.white, size: 20)),
                                    ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        GestureDetector(
                          onTap: _openAuthorProfile,
                          child: Text(
                            _authorName,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                              shadows: [Shadow(blurRadius: 2, color: Colors.black)],
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                
                // ✅ زر التنزيل والتاريخ (في وضع openInPlayer فقط)
                if (widget.openInPlayer) ...[
                  Positioned(
                    bottom: 40,
                    left: 16,
                    child: GestureDetector(
                      onTap: _downloadVideo,
                      child: Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: Colors.black.withOpacity(0.6),
                          borderRadius: BorderRadius.circular(30),
                        ),
                        child: _isDownloading
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                              )
                            : const Icon(Icons.download, color: Colors.white, size: 20),
                      ),
                    ),
                  ),
                  Positioned(
                    bottom: 40,
                    left: 60,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: Colors.black.withOpacity(0.6),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        _relativeTime(_createdAt),
                        style: const TextStyle(color: Colors.white70, fontSize: 11),
                      ),
                    ),
                  ),
                ],
                
                // ✅ التاريخ (في وضع الريلز العادي)
                if (!widget.openInPlayer)
                  Positioned(
                    bottom: 40,
                    left: 16,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: Colors.black.withOpacity(0.6),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        _relativeTime(_createdAt),
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 11,
                        ),
                      ),
                    ),
                  ),
                
                // ✅ أزرار التفاعل العمودية (في وضع الريلز العادي فقط)
                if (!widget.openInPlayer)
                  Positioned(
                    bottom: 120,
                    left: 12,
                    child: _buildVerticalActionButtons(),
                  ),
                
                // ✅ زر التشغيل/الإيقاف
                if (_showPlayButton)
                  Center(
                    child: Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Colors.black.withOpacity(0.5),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        _reelActive ? Icons.pause : Icons.play_arrow,
                        color: Colors.white,
                        size: 48,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
    }

    // ✅ باقي الكود للصور...
    if (_mediaUrls.isEmpty) return const SizedBox.shrink();

    if (_mediaUrls.length == 1) {
      return Stack(
        children: [
          Container(
            height: 350,
            width: double.infinity,
            margin: const EdgeInsets.symmetric(vertical: 8),
            child: _CardFittedImage(
              url: _mediaUrls.first,
              onTap: () => _openImageViewer(0),
            ),
          ),
          Positioned(
            bottom: 16,
            right: 16,
            child: GestureDetector(
              onTap: () => _downloadImage(_mediaUrls.first),
              child: Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: Colors.black.withOpacity(0.6),
                  borderRadius: BorderRadius.circular(30),
                ),
                child: _isDownloadingImage
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                      )
                    : const Icon(Icons.download, color: Colors.white, size: 20),
              ),
            ),
          ),
        ],
      );
    }

    return Container(
      height: 350,
      width: double.infinity,
      margin: const EdgeInsets.symmetric(vertical: 8),
      child: _CardFittedPager(
        urls: _mediaUrls,
        onTapImage: (i) => _openImageViewer(i),
      ),
    );
  }

  // ✅ أزرار التفاعل العمودية (للوضع العادي)
  Widget _buildVerticalActionButtons() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _buildVerticalButton(
          icon: _liked ? Icons.favorite : Icons.favorite_border,
          iconColor: _liked ? Colors.red : Colors.white,
          count: _likes,
          onPressed: _toggleLike,
        ),
        const SizedBox(height: 10),
        _buildVerticalButton(
          icon: Icons.mode_comment_outlined,
          iconColor: Colors.white,
          count: _comments,
          onPressed: _openComments,
        ),
        const SizedBox(height: 10),
        _buildVerticalButton(
          icon: Icons.send,
          iconColor: Colors.white,
          count: _shares,
          onPressed: _sharePost,
        ),
        const SizedBox(height: 10),
        _buildVerticalButton(
          icon: _isDownloading ? Icons.downloading : Icons.download,
          iconColor: Colors.white,
          count: null,
          onPressed: _isDownloading ? null : _downloadVideo,
          showCount: false,
        ),
        const SizedBox(height: 10),
        _buildVerticalButton(
          icon: Icons.remove_red_eye_outlined,
          iconColor: Colors.white,
          count: _views,
          onPressed: _canViewViewers ? _openViewsList : null,
        ),
      ],
    );
  }

  Widget _buildVerticalButton({
    required IconData icon,
    required Color iconColor,
    int? count,
    required VoidCallback? onPressed,
    bool showCount = true,
  }) {
    return GestureDetector(
      onTap: onPressed,
      child: Column(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: Colors.black.withOpacity(0.5),
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white.withOpacity(0.2), width: 0.5),
            ),
            child: Icon(icon, color: iconColor, size: 20),
          ),
          if (showCount && count != null && count > 0) ...[
            const SizedBox(height: 2),
            Text(
              _formatCount(count),
              style: const TextStyle(
                color: Colors.white,
                fontSize: 10,
                fontWeight: FontWeight.w600,
                shadows: [Shadow(blurRadius: 2, color: Colors.black)],
              ),
            ),
          ],
        ],
      ),
    );
  }

  // ✅ أزرار تفاعل أفقية (لوضع openInPlayer - أسفل الفيديو)
  Widget _buildHorizontalStatsButtons() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          _buildStatButton(
            icon: _liked ? Icons.favorite : Icons.favorite_border,
            iconColor: _liked ? Colors.red : Colors.white,
            count: _likes,
            onTap: _navigateToVideoPlayer,
          ),
          _buildStatButton(
            icon: Icons.mode_comment_outlined,
            iconColor: Colors.white,
            count: _comments,
            onTap: _navigateToVideoPlayer,
          ),
          _buildStatButton(
            icon: Icons.send,
            iconColor: Colors.white,
            count: _shares,
            onTap: _navigateToVideoPlayer,
          ),
          _buildStatButton(
            icon: Icons.bookmark_border,
            iconColor: Colors.white,
            count: _downloadCount,
            onTap: _navigateToVideoPlayer,
            showCount: _downloadCount > 0,
          ),
          _buildStatButton(
            icon: Icons.remove_red_eye_outlined,
            iconColor: Colors.white,
            count: _views,
            onTap: _canViewViewers ? _navigateToVideoPlayer : null,
          ),
        ],
      ),
    );
  }

  Widget _buildStatButton({
    required IconData icon,
    required Color iconColor,
    int? count,
    required VoidCallback? onTap,
    bool showCount = true,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: iconColor, size: 24),
          if (showCount && count != null && count > 0) ...[
            const SizedBox(height: 4),
            Text(
              _formatCount(count),
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ],
      ),
    );
  }

  String _formatCount(int count) {
    if (count >= 1000000) return '${(count / 1000000).toStringAsFixed(1)}M';
    if (count >= 1000) return '${(count / 1000).toStringAsFixed(1)}K';
    return count.toString();
  }

  Color _getQualityColor() {
    if (_currentQuality == '480p') return Colors.green;
    if (_currentQuality == '240p') return Colors.orange;
    return Colors.blue;
  }

  Widget _buildCaptionText() {
    if (_content.trim().isEmpty) return const SizedBox.shrink();
    
    return Container(
      margin: const EdgeInsets.only(top: 12, bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.black.withOpacity(0.3),
        borderRadius: BorderRadius.circular(12),
      ),
      child: _ExpandableMentionText(
        text: _content.trim(),
        trimLines: 2,
        onTapMention: _openProfileByUsername,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 14,
          height: 1.4,
        ),
      ),
    );
  }

  // ✅ العرض المصغر للقائمة (لشاشة عارض الفيديو)
  Widget _buildCompactCard() {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(
        children: [
          // ✅ صورة مصغرة
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: SizedBox(
              width: 120,
              height: 68,
              child: _thumbnailUrl != null && _thumbnailUrl!.isNotEmpty
                  ? CachedNetworkImage(
                      imageUrl: _thumbnailUrl!,
                      cacheManager: MediaCache.I.imagesCache,
                      fit: BoxFit.cover,
                      placeholder: (_, __) => Container(
                        color: Colors.grey[800],
                        child: const Center(child: CircularProgressIndicator()),
                      ),
                      errorWidget: (_, __, ___) => Container(
                        color: Colors.grey[800],
                        child: const Icon(Icons.broken_image, size: 24),
                      ),
                    )
                  : Container(
                      color: Colors.grey[800],
                      child: const Icon(Icons.videocam, size: 24),
                    ),
            ),
          ),
          const SizedBox(width: 12),
          // ✅ معلومات الفيديو
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _content.isNotEmpty ? _content : 'فيديو',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '${_authorName} • ${_formatCount(_views)} مشاهدة',
                  style: const TextStyle(
                    color: Colors.white54,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    
    // ✅ إذا كان العرض مصغراً (لشاشة عارض الفيديو)
    if (widget.isCompact) {
      return _buildCompactCard();
    }
    
    final me = _sb.auth.currentUser?.id;
    final isMine = me != null && _authorId != null && me == _authorId;
    final screenWidth = MediaQuery.of(context).size.width;

    // ✅ عرض المنشور المُشارَك
    if (_isSharedPost && _sharedPostData != null) {
      final originalAuthorName = _sharedPostData!['author_name'] ?? 'مستخدم';
      final originalAuthorAvatar = _sharedPostData!['author_avatar_url'] ?? '';
      
      return _GlassCardBorder(
        borderRadius: 22,
        child: Container(
          width: screenWidth,
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  InkWell(
                    onTap: _openAuthorProfile,
                    borderRadius: BorderRadius.circular(30),
                    child: Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: AppColors.ambientBlue.withOpacity(0.3),
                          width: 1.5,
                        ),
                      ),
                      child: ClipOval(
                        child: (_authorAvatar != null && _authorAvatar!.isNotEmpty)
                            ? CachedNetworkImage(
                                imageUrl: _authorAvatar!,
                                cacheManager: MediaCache.I.imagesCache,
                                width: double.infinity,
                                height: double.infinity,
                                fit: BoxFit.cover,
                                placeholder: (_, __) => Container(
                                  color: AppColors.bgSecondary,
                                  child: const Center(child: Icon(Icons.person, color: Colors.white, size: 24)),
                                ),
                                errorWidget: (_, __, ___) => Container(
                                  color: AppColors.bgSecondary,
                                  child: const Center(child: Icon(Icons.person, color: Colors.white, size: 24)),
                                ),
                              )
                            : Container(
                                color: AppColors.bgSecondary,
                                child: const Center(child: Icon(Icons.person, color: Colors.white, size: 24)),
                              ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: InkWell(
                      onTap: _openAuthorProfile,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _authorName.isEmpty ? 'مستخدم' : _authorName,
                            style: const TextStyle(
                              fontWeight: FontWeight.w600,
                              color: AppColors.textPrimary,
                              fontSize: 16,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          Text(
                            _relativeTime(_createdAt),
                            style: const TextStyle(
                              color: AppColors.textSecondary,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (isMine)
                    IconButton(
                      icon: const Icon(Icons.more_vert, color: AppColors.textSecondary),
                      onPressed: () {
                        showModalBottomSheet(
                          context: context,
                          builder: (_) => SafeArea(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                ListTile(
                                  leading: const Icon(Icons.edit, color: AppColors.ambientBlue),
                                  title: const Text('تعديل', style: TextStyle(color: AppColors.textPrimary)),
                                  onTap: () {
                                    Navigator.pop(context);
                                    _editPost();
                                  },
                                ),
                                ListTile(
                                  leading: const Icon(Icons.delete, color: Colors.redAccent),
                                  title: const Text('حذف', style: TextStyle(color: Colors.redAccent)),
                                  onTap: () {
                                    Navigator.pop(context);
                                    _deletePost();
                                  },
                                ),
                                ListTile(
                                  leading: const Icon(Icons.close, color: AppColors.textSecondary),
                                  title: const Text('إلغاء', style: TextStyle(color: AppColors.textSecondary)),
                                  onTap: () => Navigator.pop(context),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                ],
              ).animate().fadeIn(duration: 400.ms),

              if (_content.trim().isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8, bottom: 8),
                  child: _ExpandableMentionText(
                    text: _content.trim(),
                    trimLines: 3,
                    onTapMention: _openProfileByUsername,
                    style: const TextStyle(
                      color: AppColors.textPrimary,
                      fontSize: 15,
                      height: 1.5,
                    ),
                  ),
                ),

              const SizedBox(height: 8),

              Container(
                margin: const EdgeInsets.symmetric(vertical: 8),
                decoration: BoxDecoration(
                  color: Colors.black.withOpacity(0.2),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: AppColors.ambientBlue.withOpacity(0.3),
                    width: 1,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(8),
                      child: Row(
                        children: [
                          Container(
                            width: 32,
                            height: 32,
                            decoration: BoxDecoration(shape: BoxShape.circle),
                            child: ClipOval(
                              child: originalAuthorAvatar.isNotEmpty
                                  ? CachedNetworkImage(
                                      imageUrl: originalAuthorAvatar,
                                      cacheManager: MediaCache.I.imagesCache,
                                      fit: BoxFit.cover,
                                      placeholder: (_, __) => Container(
                                        color: AppColors.bgSecondary,
                                        child: const Center(child: Icon(Icons.person, color: Colors.white, size: 16)),
                                      ),
                                      errorWidget: (_, __, ___) => Container(
                                        color: AppColors.bgSecondary,
                                        child: const Center(child: Icon(Icons.person, color: Colors.white, size: 16)),
                                      ),
                                    )
                                  : Container(
                                      color: AppColors.bgSecondary,
                                      child: const Center(child: Icon(Icons.person, color: Colors.white, size: 16)),
                                    ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              originalAuthorName,
                              style: const TextStyle(
                                color: AppColors.ambientBlue,
                                fontWeight: FontWeight.w600,
                                fontSize: 13,
                              ),
                            ),
                          ),
                          const Icon(Icons.repeat, size: 14, color: Colors.white54),
                        ],
                      ),
                    ),
                    _buildSharedMediaContent(),
                  ],
                ),
              ),

              const SizedBox(height: 8),

              _buildPostActions(),
            ],
          ),
        ),
      );
    }

    // ✅ تخطيط الريلز
    if (_isReel) {
      return _GlassCardBorder(
        borderRadius: 22,
        child: Container(
          width: screenWidth,
          padding: const EdgeInsets.all(0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildMediaSection(),
              // ✅ الأزرار الأفقية (في وضع openInPlayer فقط)
              if (widget.openInPlayer) ...[
                _buildHorizontalStatsButtons(),
              ],
              if (_content.trim().isNotEmpty && !widget.openInPlayer)
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: _buildCaptionText(),
                ),
            ],
          ),
        ),
      );
    }

    // ✅ تخطيط الصور العادي
    return _GlassCardBorder(
      borderRadius: 22,
      child: Container(
        width: screenWidth,
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                InkWell(
                  onTap: _openAuthorProfile,
                  borderRadius: BorderRadius.circular(30),
                  child: Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: AppColors.ambientBlue.withOpacity(0.3),
                        width: 1.5,
                      ),
                    ),
                    child: ClipOval(
                      child: (_authorAvatar != null && _authorAvatar!.isNotEmpty)
                          ? CachedNetworkImage(
                              imageUrl: _authorAvatar!,
                              cacheManager: MediaCache.I.imagesCache,
                              width: double.infinity,
                              height: double.infinity,
                              fit: BoxFit.cover,
                              placeholder: (_, __) => Container(
                                color: AppColors.bgSecondary,
                                child: const Center(child: Icon(Icons.person, color: Colors.white, size: 24)),
                              ),
                              errorWidget: (_, __, ___) => Container(
                                color: AppColors.bgSecondary,
                                child: const Center(child: Icon(Icons.person, color: Colors.white, size: 24)),
                              ),
                            )
                          : Container(
                              color: AppColors.bgSecondary,
                              child: const Center(child: Icon(Icons.person, color: Colors.white, size: 24)),
                            ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: InkWell(
                    onTap: _openAuthorProfile,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _authorName.isEmpty ? 'مستخدم' : _authorName,
                          style: const TextStyle(
                            fontWeight: FontWeight.w600,
                            color: AppColors.textPrimary,
                            fontSize: 16,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          _relativeTime(_createdAt),
                          style: const TextStyle(
                            color: AppColors.textSecondary,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (isMine)
                  IconButton(
                    icon: const Icon(Icons.more_vert, color: AppColors.textSecondary),
                    onPressed: () {
                      showModalBottomSheet(
                        context: context,
                        builder: (_) => SafeArea(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              ListTile(
                                leading: const Icon(Icons.edit, color: AppColors.ambientBlue),
                                title: const Text('تعديل', style: TextStyle(color: AppColors.textPrimary)),
                                onTap: () {
                                  Navigator.pop(context);
                                  _editPost();
                                },
                              ),
                              ListTile(
                                leading: const Icon(Icons.delete, color: Colors.redAccent),
                                title: const Text('حذف', style: TextStyle(color: Colors.redAccent)),
                                onTap: () {
                                  Navigator.pop(context);
                                  _deletePost();
                                },
                              ),
                              ListTile(
                                leading: const Icon(Icons.close, color: AppColors.textSecondary),
                                title: const Text('إلغاء', style: TextStyle(color: AppColors.textSecondary)),
                                onTap: () => Navigator.pop(context),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
              ],
            ).animate().fadeIn(duration: 400.ms),

            const SizedBox(height: 16),

            if (_originalAuthor != null) ...[
              _buildOriginalAuthor(),
              const SizedBox(height: 8),
            ],

            if (_content.trim().isNotEmpty && !_isReel)
              _ExpandableMentionText(
                text: _content.trim(),
                trimLines: 3,
                onTapMention: _openProfileByUsername,
                style: const TextStyle(
                  color: AppColors.textPrimary,
                  fontSize: 15,
                  height: 1.5,
                ),
              ).animate().fadeIn(duration: 400.ms, delay: 100.ms),

            if (_content.trim().isNotEmpty && !_isReel) 
              const SizedBox(height: 16),

            _buildMediaSection().animate().fadeIn(duration: 400.ms, delay: 200.ms),

            _buildPostActions(),
          ],
        ),
      ),
    );
  }

  Widget _buildSharedMediaContent() {
    final isVideo = _sharedPostData!['type'] == 'reel' ||
        (_sharedPostData!['video_url'] != null && _sharedPostData!['video_url'].toString().isNotEmpty);

    final mediaUrl = _sharedPostData!['media_url']?.toString() ??
        _sharedPostData!['video_url']?.toString() ??
        (_sharedPostData!['media_urls'] is List && (_sharedPostData!['media_urls'] as List).isNotEmpty
            ? (_sharedPostData!['media_urls'] as List).first.toString()
            : null);

    final thumbnailUrl = _sharedPostData!['thumbnail_url']?.toString();

    if (isVideo && mediaUrl != null) {
      return Container(
        height: 200,
        width: double.infinity,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          color: Colors.black,
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: Stack(
            children: [
              if (thumbnailUrl != null && thumbnailUrl.isNotEmpty)
                CachedNetworkImage(
                  imageUrl: thumbnailUrl,
                  cacheManager: MediaCache.I.imagesCache,
                  fit: BoxFit.cover,
                  width: double.infinity,
                  height: double.infinity,
                ),
              Container(
                color: Colors.black26,
                child: const Center(
                  child: Icon(
                    Icons.play_circle_outline,
                    color: Colors.white,
                    size: 48,
                  ),
                ),
              ),
              Positioned(
                bottom: 8,
                left: 8,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: Colors.black.withOpacity(0.6),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.person, size: 12, color: Colors.white70),
                      const SizedBox(width: 4),
                      Text(
                        _sharedPostData!['author_name'] ?? 'مستخدم',
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 11,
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
    } else if (mediaUrl != null) {
      return CachedNetworkImage(
        imageUrl: mediaUrl,
        cacheManager: MediaCache.I.imagesCache,
        height: 200,
        width: double.infinity,
        fit: BoxFit.cover,
        placeholder: (_, __) => Container(
          height: 200,
          color: Colors.grey[900],
          child: const Center(child: CircularProgressIndicator()),
        ),
        errorWidget: (_, __, ___) => Container(
          height: 200,
          color: Colors.grey[900],
          child: const Icon(Icons.broken_image, size: 40),
        ),
      );
    }
    return const SizedBox.shrink();
  }

  Widget _buildPostActions() {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Column(
        children: [
          Row(
            children: [
              Flexible(
                flex: 1,
                child: _buildActionButton(
                  icon: Icons.mode_comment_outlined,
                  count: _comments,
                  color: AppColors.ambientBlue,
                  onPressed: _openComments,
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                flex: 1,
                child: _buildActionButton(
                  icon: _liked ? Icons.favorite : Icons.favorite_border,
                  count: _likes,
                  color: Colors.redAccent,
                  onPressed: _toggleLike,
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                flex: 1,
                child: _buildActionButton(
                  icon: Icons.share,
                  count: _shares,
                  color: AppColors.ambientPurple,
                  onPressed: _sharePost,
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                flex: 1,
                child: _buildActionButton(
                  icon: _isDownloading ? Icons.downloading : Icons.download,
                  count: null,
                  color: AppColors.ambientBlue,
                  onPressed: _isReel ? (_isDownloading ? null : _downloadVideo) : null,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: GestureDetector(
                  onTap: _canViewViewers ? _openViewsList : null,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                    decoration: BoxDecoration(
                      color: _canViewViewers 
                          ? AppColors.ambientBlue.withOpacity(0.1)
                          : Colors.grey.withOpacity(0.1),
                      borderRadius: BorderRadius.circular(30),
                      border: Border.all(
                        color: _canViewViewers 
                            ? AppColors.ambientBlue.withOpacity(0.3)
                            : Colors.grey.withOpacity(0.2),
                        width: 1,
                      ),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          Icons.remove_red_eye,
                          size: 20,
                          color: _canViewViewers ? AppColors.ambientBlue : Colors.grey,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          _views > 0 ? '$_views' : '0',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: _canViewViewers ? AppColors.ambientBlue : Colors.grey,
                          ),
                        ),
                        const SizedBox(width: 4),
                        Text(
                          'مشاهدة',
                          style: TextStyle(
                            fontSize: 14,
                            color: _canViewViewers ? AppColors.ambientBlue : Colors.grey,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    ).animate().fadeIn(duration: 400.ms, delay: 300.ms);
  }

  Widget _buildActionButton({
    required IconData icon,
    int? count,
    required Color color,
    required VoidCallback? onPressed,
  }) {
    return GestureDetector(
      onTap: onPressed,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: color.withOpacity(0.1),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: color.withOpacity(0.2),
            width: 0.5,
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 18, color: color),
            if (count != null && count > 0) ...[
              const SizedBox(width: 4),
              Text(
                '$count',
                style: TextStyle(
                  color: color,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
                overflow: TextOverflow.ellipsis,
                maxLines: 1,
              ),
            ],
          ],
        ),
      ),
    );
  }
  
  // ✅ إضافة متغيرات الخطأ
  bool _hasError = false;
  String? _errorMessage;
}

// ===== باقي الكود المساعد =====
class _ShareTextDialog extends StatefulWidget {
  final String initialText;
  const _ShareTextDialog({required this.initialText});

  @override
  State<_ShareTextDialog> createState() => _ShareTextDialogState();
}

class _ShareTextDialogState extends State<_ShareTextDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialText);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: AlertDialog(
        title: const Text('اكتب نص المشاركة', style: TextStyle(color: AppColors.textPrimary)),
        backgroundColor: AppColors.bgSecondary,
        content: TextField(
          controller: _controller,
          maxLines: 5,
          style: const TextStyle(color: AppColors.textPrimary),
          decoration: InputDecoration(
            hintText: 'يمكنك كتابة نص إضافي...',
            hintStyle: const TextStyle(color: AppColors.textSecondary),
            border: OutlineInputBorder(
              borderSide: BorderSide(color: AppColors.ambientBlue.withOpacity(0.3)),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('إلغاء', style: TextStyle(color: AppColors.textSecondary)),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.ambientBlue,
            ),
            onPressed: () => Navigator.pop(context, _controller.text.trim()),
            child: const Text('مشاركة'),
          ),
        ],
      ),
    );
  }
}

class _CardFittedImage extends StatefulWidget {
  final String url;
  final VoidCallback? onTap;
  const _CardFittedImage({required this.url, this.onTap});

  @override
  State<_CardFittedImage> createState() => _CardFittedImageState();
}

class _CardFittedImageState extends State<_CardFittedImage> {
  double? _aspect;

  @override
  void initState() {
    super.initState();
    _resolve();
  }

  Future<void> _resolve() async {
    final s = await _NetworkAspectResolver.resolve(widget.url);
    if (!mounted) return;
    setState(() {
      _aspect = (s != null && s.height > 0) ? (s.width / s.height) : (16 / 9);
    });
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (ctx, cons) {
      final cardWidth = cons.maxWidth;
      final ar = _aspect ?? (16 / 9);
      final calculatedHeight = (cardWidth / ar).clamp(250.0, 350.0);
      final finalHeight = calculatedHeight;
      
      return AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        height: finalHeight,
        child: GestureDetector(
          onTap: widget.onTap,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: CachedNetworkImage(
              imageUrl: widget.url,
              cacheManager: MediaCache.I.imagesCache,
              fit: BoxFit.cover,
              width: double.infinity,
              height: double.infinity,
              placeholder: (_, __) => Container(
                color: AppColors.bgSecondary,
                child: const Center(child: CircularProgressIndicator()),
              ),
              errorWidget: (_, __, ___) =>
                  Container(
                    color: AppColors.bgSecondary,
                    child: const Center(
                      child: Icon(Icons.broken_image, size: 48, color: AppColors.textSecondary),
                    ),
                  ),
            ),
          ),
        ),
      );
    });
  }
}

class _CardFittedPager extends StatefulWidget {
  final List<String> urls;
  final void Function(int index)? onTapImage;
  const _CardFittedPager({required this.urls, this.onTapImage});

  @override
  State<_CardFittedPager> createState() => _CardFittedPagerState();
}

class _CardFittedPagerState extends State<_CardFittedPager> {
  int _index = 0;
  late List<double?> _aspects;

  @override
  void initState() {
    super.initState();
    _aspects = List<double?>.filled(widget.urls.length, null, growable: false);
    _preloadAspects();
  }

  Future<void> _preloadAspects() async {
    for (var i = 0; i < widget.urls.length; i++) {
      final s = await _NetworkAspectResolver.resolve(widget.urls[i]);
      if (!mounted) return;
      setState(() {
        _aspects[i] = (s != null && s.height > 0) ? (s.width / s.height) : (16 / 9);
      });
    }
  }

  @override
  void didUpdateWidget(covariant _CardFittedPager oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.urls.length != widget.urls.length) {
      _aspects = List<double?>.filled(widget.urls.length, null, growable: false);
      _index = 0;
      _preloadAspects();
    }
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (ctx, cons) {
      final cardWidth = cons.maxWidth;
      final ar = _aspects[_index] ?? (16 / 9);
      final calculatedHeight = (cardWidth / ar).clamp(250.0, 350.0);
      final finalHeight = calculatedHeight;
      
      return AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        height: finalHeight,
        child: Stack(
          children: [
            PageView.builder(
              onPageChanged: (i) => setState(() => _index = i),
              itemCount: widget.urls.length,
              itemBuilder: (_, i) => GestureDetector(
                onTap: () => widget.onTapImage?.call(i),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: CachedNetworkImage(
                    imageUrl: widget.urls[i],
                    cacheManager: MediaCache.I.imagesCache,
                    fit: BoxFit.cover,
                    width: double.infinity,
                    height: double.infinity,
                    placeholder: (_, __) => Container(
                      color: AppColors.bgSecondary,
                      child: const Center(child: CircularProgressIndicator()),
                    ),
                    errorWidget: (_, __, ___) =>
                        Container(
                          color: AppColors.bgSecondary,
                          child: const Center(
                            child: Icon(Icons.broken_image, size: 48, color: AppColors.textSecondary),
                          ),
                        ),
                  ),
                ),
              ),
            ),
            Positioned(
              top: 12,
              right: 12,
              child: _CounterChip(current: _index + 1, total: widget.urls.length),
            ),
            Positioned(
              bottom: 12,
              left: 0,
              right: 0,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: List.generate(widget.urls.length, (i) {
                  final active = i == _index;
                  return AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    width: active ? 20 : 8,
                    height: 8,
                    margin: const EdgeInsets.symmetric(horizontal: 4),
                    decoration: BoxDecoration(
                      color: active ? Colors.white : Colors.white70,
                      borderRadius: BorderRadius.circular(12),
                      boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 2)],
                    ),
                  );
                }),
              ),
            ),
            Positioned(
              bottom: 16,
              right: 16,
              child: GestureDetector(
                onTap: () => _downloadImageFromPager(),
                child: Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: Colors.black.withOpacity(0.6),
                    borderRadius: BorderRadius.circular(30),
                  ),
                  child: const Icon(Icons.download, color: Colors.white, size: 20),
                ),
              ),
            ),
          ],
        ),
      );
    });
  }
  
  void _downloadImageFromPager() {}
}

class _NetworkAspectResolver {
  static final _cache = <String, Size>{};

  static Future<Size?> resolve(String url) async {
    if (_cache.containsKey(url)) return _cache[url]!;
    final completer = Completer<Size?>();
    final img = Image.network(url);
    final stream = img.image.resolve(const ImageConfiguration());
    late final ImageStreamListener sub;
    sub = ImageStreamListener((ImageInfo info, bool _) {
      final s = Size(info.image.width.toDouble(), info.image.height.toDouble());
      _cache[url] = s;
      completer.complete(s);
      stream.removeListener(sub);
    }, onError: (error, stackTrace) {
      completer.complete(null);
      stream.removeListener(sub);
    });
    stream.addListener(sub);
    return completer.future;
  }
}

class _CounterChip extends StatelessWidget {
  final int current;
  final int total;
  const _CounterChip({required this.current, required this.total});

  @override
  Widget build(BuildContext context) {
    if (total <= 1) return const SizedBox.shrink();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: Colors.black54,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        '$current / $total',
        style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w500),
      ),
    );
  }
}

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

  final RegExp _mentionRx = RegExp(r'@([A-Za-z0-9_.\-\u0600-\u06FF]+)');

  List<TextSpan> _buildSpans(BuildContext context) {
    final List<TextSpan> spans = [];
    final text = widget.text;
    int last = 0;

    for (final m in _mentionRx.allMatches(text)) {
      if (m.start > last) {
        spans.add(TextSpan(text: text.substring(last, m.start), style: widget.style));
      }
      final uname = m.group(1)!;
      final Color linkColor = AppColors.ambientBlue;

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
            onTap: () => setState(() => _expanded = !_expanded),
            child: rich,
          ),
          if (_exceeds)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton(
                onPressed: () => setState(() => _expanded = !_expanded),
                child: Text(
                  _expanded ? 'عرض أقل' : 'عرض المزيد',
                  style: const TextStyle(color: AppColors.ambientBlue),
                ),
              ),
            ),
        ],
      );
    });
  }
}

class _MentionEditDialog extends StatefulWidget {
  final String initial;
  const _MentionEditDialog({required this.initial});

  @override
  State<_MentionEditDialog> createState() => _MentionEditDialogState();
}

class _MentionEditDialogState extends State<_MentionEditDialog> {
  final _sb = Supabase.instance.client;
  late final TextEditingController _ctrl;
  final FocusNode _focus = FocusNode();

  Timer? _debounce;
  final Duration _wait = const Duration(milliseconds: 140);

  int _mentionStart = -1;
  String _mentionQuery = '';
  List<_MentionRow> _rows = [];
  bool _showSuggestions = false;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.initial);
    _ctrl.addListener(_onChanged);
    _focus.addListener(() {
      if (!_focus.hasFocus) {
        setState(() => _showSuggestions = false);
      }
    });
  }

  @override
  void dispose() {
    _ctrl.removeListener(_onChanged);
    _debounce?.cancel();
    _focus.dispose();
    _ctrl.dispose();
    super.dispose();
  }

  void _onChanged() {
    final text = _ctrl.text;
    final sel = _ctrl.selection.baseOffset;

    if (sel <= 0 || sel > text.length) {
      _clearMention();
      return;
    }

    final at = text.lastIndexOf('@', sel - 1);
    if (at == -1) {
      _clearMention();
      return;
    }

    if (at > 0) {
      final prev = text[at - 1];
      final goodBoundary = RegExp("[\\s().,!?:;\"'\\[\\]{}\\\\/|\\+\\-]").hasMatch(prev);
      if (!goodBoundary) {
        _clearMention();
        return;
      }
    }

    final buf = StringBuffer();
    for (int i = at + 1; i < sel; i++) {
      final ch = text[i];
      if (RegExp(r'[^\s@#:/\\]').hasMatch(ch)) {
        buf.write(ch);
      } else {
        break;
      }
    }

    _mentionStart = at;
    _mentionQuery = buf.toString();
    _debouncedFetch();
  }

  void _clearMention() {
    _mentionStart = -1;
    _mentionQuery = '';
    _rows = [];
    _showSuggestions = false;
    if (mounted) setState(() {});
  }

  void _debouncedFetch() {
    _debounce?.cancel();
    _debounce = Timer(_wait, _fetchSuggestions);
  }

  Future<void> _fetchSuggestions() async {
    if (!mounted) return;
    if (_mentionStart < 0) {
      if (_showSuggestions) setState(() => _showSuggestions = false);
      return;
    }
    try {
      final q = _mentionQuery.trim();
      List<dynamic> rows;
      if (q.isEmpty) {
        rows = await _sb
            .from('profiles')
            .select('id, name, full_name, avatar_url')
            .order('created_at', ascending: false)
            .limit(10);
      } else {
        rows = await _sb
            .from('profiles')
            .select('id, name, full_name, avatar_url')
            .or('name.ilike.%$q%,full_name.ilike.%$q%')
            .limit(10);
      }
      _rows = rows
          .map((e) => _MentionRow(
                id: (e['id'] ?? '').toString(),
                username: (e['name'] ?? e['full_name'] ?? '').toString(),
                name: (e['name'] ?? e['full_name'] ?? '').toString(),
                avatarUrl: (e['avatar_url'] ?? '').toString(),
                type: 'user',
              ))
          .toList()
          .cast<_MentionRow>();

      if (mounted) {
        setState(() => _showSuggestions = _rows.isNotEmpty);
      }
    } catch (_) {
      if (mounted) setState(() => _showSuggestions = false);
    }
  }

  void _insertMention(_MentionRow row) {
    if (_mentionStart < 0) return;
    final text = _ctrl.text;
    final caret = _ctrl.selection.baseOffset;
    final before = text.substring(0, _mentionStart);
    final after = text.substring(caret);
    final token = '@${row.username.isNotEmpty ? row.username : row.name}';

    final newText = '$before$token $after';
    final newCaret = (before.length + token.length + 1).clamp(0, newText.length);
    _ctrl.text = newText;
    _ctrl.selection = TextSelection.collapsed(offset: newCaret);

    _clearMention();
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: AlertDialog(
        title: const Text('تعديل المنشور', style: TextStyle(color: AppColors.textPrimary)),
        backgroundColor: AppColors.bgSecondary,
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 400),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: _ctrl,
                maxLines: null,
                focusNode: _focus,
                style: const TextStyle(color: AppColors.textPrimary),
                decoration: InputDecoration(
                  hintText: 'اكتب النص الجديد... (يدعم @)',
                  hintStyle: const TextStyle(color: AppColors.textSecondary),
                  border: OutlineInputBorder(
                    borderSide: BorderSide(color: AppColors.ambientBlue.withOpacity(0.3)),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderSide: BorderSide(color: AppColors.ambientBlue.withOpacity(0.3)),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderSide: BorderSide(color: AppColors.ambientBlue),
                  ),
                ),
              ),
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 150),
                child: !_showSuggestions
                    ? const SizedBox.shrink()
                    : Container(
                        key: const ValueKey('suggestions'),
                        margin: const EdgeInsets.only(top: 8),
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        decoration: BoxDecoration(
                          color: AppColors.bgSecondary,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: AppColors.ambientBlue.withOpacity(0.3)),
                        ),
                        constraints: const BoxConstraints(maxHeight: 260),
                        child: ListView.separated(
                          shrinkWrap: true,
                          itemCount: _rows.length,
                          separatorBuilder: (_, __) =>
                              Divider(height: 1, color: Colors.white.withOpacity(0.1)),
                          itemBuilder: (_, i) {
                            final r = _rows[i];
                            final title = (r.name.isNotEmpty ? r.name : r.username).trim();
                            return ListTile(
                              dense: true,
                              leading: CircleAvatar(
                                backgroundColor: AppColors.bgSecondary,
                                child: ClipOval(
                                  child: (r.avatarUrl != null && r.avatarUrl!.isNotEmpty)
                                      ? CachedNetworkImage(
                                          imageUrl: r.avatarUrl!,
                                          cacheManager: MediaCache.I.imagesCache,
                                          width: double.infinity,
                                          height: double.infinity,
                                          fit: BoxFit.cover,
                                          placeholder: (_, __) => const SizedBox.shrink(),
                                          errorWidget: (_, __, ___) => const Icon(Icons.person, color: Colors.white),
                                        )
                                      : const Icon(Icons.person, color: Colors.white),
                                ),
                              ),
                              title: Text(title, 
                                maxLines: 1, 
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(color: AppColors.textPrimary),
                              ),
                              subtitle: r.username.isEmpty
                                  ? null
                                  : Text('@${r.username}',
                                      maxLines: 1, 
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(color: AppColors.textSecondary),
                                    ),
                              onTap: () => _insertMention(r),
                            );
                          },
                        ),
                      ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('إلغاء', style: TextStyle(color: AppColors.textSecondary)),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.ambientBlue,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(context, _ctrl.text.trim()),
            child: const Text('حفظ'),
          ),
        ],
      ),
    );
  }
}

class _MentionRow {
  final String id;
  final String username;
  final String name;
  final String? avatarUrl;
  final String type;
  
  _MentionRow({
    required this.id,
    required this.username,
    required this.name,
    required this.avatarUrl,
    required this.type,
  });
}