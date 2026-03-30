// lib/widgets/reel_player.dart
// ✅ النسخة فائقة السرعة (v5.6) - إصلاح مشكلة حفظ الموضع عند إعادة استخدام المشغل
// ✅ إضافة seekTo(Duration.zero) عند إعادة استخدام المشغل القديم
// ✅ إضافة seekTo(Duration.zero) عند نجاح التهيئة
// ✅ إضافة onTap معالج النقر
// ✅ إصلاح مشكلة عودة الفيديو إلى نفس الموضع عند التمرير
// ✅ دعم كامل لتغيير الجودة
// ✅ إضافة فحص الشبكة الذكي
// ✅ تحسين إعادة تهيئة المشغل عند تغيير الجودة
// ✅ تحسين كشف التوقف وسياسة الرؤية
// ✅ دعم upcomingVideoUrls للتسخين المسبق
// ✅ إضافة دعم onProgress لشريط التقدم والعداد

import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb, debugPrint;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:video_player/video_player.dart';
import 'package:visibility_detector/visibility_detector.dart';
import 'package:chewie/chewie.dart';
import 'package:connectivity_plus/connectivity_plus.dart';

import '../services/media_cache.dart';
import '../managers/video_manager.dart';
import 'reel_player_controller_web.dart'
    if (dart.library.io) 'reel_player_controller_io.dart'
    as rp;

class ReelPlayer extends StatefulWidget {
  final String reelId;
  final String videoUrl;
  final String? thumbnailUrl;
  final bool? isActive;
  final bool visible;
  final bool? autoPlay;
  final bool autoplay;
  final bool loop;
  final BoxFit fit;
  final double? aspectRatio;
  final void Function(Object error, String sourceUrl)? onError;
  final VoidCallback? onReady;
  final VoidCallback? onEnded;
  final void Function(bool isPlaying)? onStateChanged;
  final void Function(Duration position, Duration duration)? onProgress;
  final VoidCallback? onTap; // ✅ إضافة معالج النقر

  final String? videoFormat;
  final String? videoLevel;
  final bool videoCompatible;

  final void Function(VideoPlayerController?)? onVideoControllerCreated;
  final void Function(ChewieController?)? onChewieControllerCreated;

  final List<String>? upcomingVideoUrls;
  final void Function(String quality, String newUrl, Duration? position)? onQualityChanged;

  const ReelPlayer({
    super.key,
    required this.reelId,
    required this.videoUrl,
    this.thumbnailUrl,
    this.isActive,
    this.visible = true,
    this.autoPlay,
    this.autoplay = true,
    this.loop = true,
    this.fit = BoxFit.cover,
    this.aspectRatio,
    this.onError,
    this.onReady,
    this.onEnded,
    this.onStateChanged,
    this.onProgress,
    this.onTap, // ✅ إضافة معالج النقر
    this.videoFormat,
    this.videoLevel,
    this.videoCompatible = true,
    this.onVideoControllerCreated,
    this.onChewieControllerCreated,
    this.upcomingVideoUrls,
    this.onQualityChanged,
  });

  @override
  State<ReelPlayer> createState() => _ReelPlayerState();
}

class _PooledController {
  final VideoPlayerController controller;
  final DateTime expiresAt;
  final String videoId;
  final String url;
  bool isReady;
  bool isActive;
  DateTime lastUsed;

  _PooledController({
    required this.controller,
    required this.expiresAt,
    required this.videoId,
    required this.url,
    this.isReady = false,
    this.isActive = false,
  }) : lastUsed = DateTime.now();

  bool get isExpired => DateTime.now().isAfter(expiresAt);
  
  void markUsed() {
    lastUsed = DateTime.now();
  }
}

class _ReelPlayerState extends State<ReelPlayer> with WidgetsBindingObserver {
  static const int _maxPoolSize = 8;
  static const int _maxRetries = 3;
  static const int _visibilityDebounceMs = 50;
  static const List<String> _qualityOrder = ['240p', '480p', '720p'];
  static const Duration _poolExpiration = Duration(minutes: 5);

  static final Map<String, _PooledController> _pool = {};

  VideoPlayerController? _c;
  ChewieController? _chewieController;
  bool _initializing = false;
  bool _ready = false;
  bool _visibleDetector = true;
  bool _firstFrameRendered = false;
  bool _isFirstReelInSession = true;
  bool _lastPlayingState = false;
  bool _usingFallbackQuality = false;
  bool _isPreloading = false;
  bool _isPreloadingUpcoming = false;

  Object? _lastInitError;
  String? _currentUrl;
  String _currentQuality = '240p';
  String? _chosenKey;
  String? _thumbFromJson;

  final Map<String, String> _urls = {};

  int _retryCount = 0;
  int _stalledTicks = 0;
  Duration _lastPos = Duration.zero;

  Timer? _visibilityDebounce;
  Timer? _stallTimer;
  Timer? _retryTimer;
  Timer? _poolCleanupTimer;

  // ✅ متغيرات فحص الشبكة
  bool _hasInternet = true;
  double _estimatedKbps = 750;
  bool _networkCheckDone = false;
  Timer? _networkCheckTimer;

  // ✅ متغيرات تتبع التقدم
  Timer? _progressTimer;
  Duration _lastReportedPosition = Duration.zero;

  bool get _effectiveVisible => (widget.visible) && ((widget.isActive ?? true));
  bool get _effectiveAutoplay => (widget.autoPlay ?? widget.autoplay);

  String? get _coverUrl {
    if (widget.thumbnailUrl != null && widget.thumbnailUrl!.isNotEmpty) {
      return widget.thumbnailUrl;
    }
    return _thumbFromJson;
  }

  @override
  void initState() {
    super.initState();
    _log('🚀 INIT STATE - Format: ${widget.videoFormat}, Compatible: ${widget.videoCompatible}');

    WidgetsBinding.instance.addObserver(this);
    VisibilityDetectorController.instance.updateInterval =
        const Duration(milliseconds: 120);

    _parseVideoSource();
    _attachOrCreate();
    
    _startPoolCleanupTimer();
    
    // ✅ فحص الشبكة في الخلفية
    _checkNetworkConnection();
    
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _preloadUpcomingVideos();
      _startProgressTimer();
    });
  }

  // ✅ دالة فحص الشبكة
  Future<void> _checkNetworkConnection() async {
    try {
      final connectivityResult = await Connectivity().checkConnectivity();
      setState(() {
        _hasInternet = connectivityResult != ConnectivityResult.none;
      });
      
      if (_hasInternet && !_networkCheckDone) {
        _networkCheckDone = true;
        _estimatedKbps = MediaCache.I.estimateNetworkKbps();
        _log('📊 Network speed: $_estimatedKbps Kbps');
        
        if (_estimatedKbps > 1000 && _currentQuality == '240p' && _urls.containsKey('480p')) {
          _log('🌐 Good network detected,可以考虑 upgrade to 480p');
        }
      }
    } catch (e) {
      _log('⚠️ Network check failed: $e');
    }
  }

  // ✅ بدء مؤشر التقدم
  void _startProgressTimer() {
    _progressTimer?.cancel();
    _progressTimer = Timer.periodic(const Duration(milliseconds: 500), (_) {
      if (!mounted) return;
      final c = _c;
      if (c != null && c.value.isInitialized && widget.onProgress != null) {
        final position = c.value.position;
        final duration = c.value.duration;
        
        if (position != _lastReportedPosition && duration > Duration.zero) {
          _lastReportedPosition = position;
          widget.onProgress?.call(position, duration);
        }
      }
    });
  }

  @override
  void didUpdateWidget(covariant ReelPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    
    if (oldWidget.upcomingVideoUrls != widget.upcomingVideoUrls) {
      _preloadUpcomingVideos();
    }
    
    if (oldWidget.videoUrl != widget.videoUrl ||
        oldWidget.reelId != widget.reelId) {
      _log('🔄 Widget updated, resetting');
      _reset();
      _parseVideoSource();
      _attachOrCreate();
      return;
    }
    _applyVisibilityPolicyDebounced();
  }

  @override
  void dispose() {
    _log('🗑️ DISPOSE');
    _networkCheckTimer?.cancel();
    _progressTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);

    VideoManager().unregisterVideo(widget.reelId);

    widget.onVideoControllerCreated?.call(null);
    widget.onChewieControllerCreated?.call(null);

    _pause();
    _removeListener();
    _cancelAllTimers();
    _poolCleanupTimer?.cancel();

    _chewieController?.dispose();
    _chewieController = null;

    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      _pause();
    } else if (state == AppLifecycleState.resumed) {
      _handleResume();
      _checkNetworkConnection();
    }
  }

  void _log(String message) {
    print('🎬 ReelPlayer ${widget.reelId}: $message');
  }

  void _reset() {
    _firstFrameRendered = false;
    _isFirstReelInSession = false;
    _retryCount = 0;
    _usingFallbackQuality = false;
    _isPreloading = false;
    _lastInitError = null;
  }

  void _cancelAllTimers() {
    _stallTimer?.cancel();
    _visibilityDebounce?.cancel();
    _retryTimer?.cancel();
    _stallTimer = null;
  }

  void _startPoolCleanupTimer() {
    _poolCleanupTimer?.cancel();
    _poolCleanupTimer = Timer.periodic(const Duration(minutes: 1), (_) {
      _cleanupPool();
    });
  }

  void _cleanupPool() {
    final now = DateTime.now();
    final toRemove = <String>[];
    
    _pool.forEach((key, pooled) {
      if (pooled.isExpired || 
          now.difference(pooled.lastUsed) > const Duration(minutes: 3)) {
        toRemove.add(key);
      }
    });
    
    for (final key in toRemove) {
      final pooled = _pool.remove(key);
      if (pooled != null) {
        _log('🧹 تنظيف Pool: $key');
        try {
          pooled.controller.pause();
          pooled.controller.dispose();
        } catch (_) {}
        VideoManager().unregisterVideo(key);
      }
    }
  }

  void _parseVideoSource() {
    _urls.clear();
    _thumbFromJson = null;
    _chosenKey = null;

    final raw = widget.videoUrl.trim();

    if (raw.startsWith('http')) {
      _urls['240p'] = raw;
      _chosenKey = '240p';
      _currentQuality = '240p';

      if (!widget.videoCompatible) {
        final fallbackUrl = raw.replaceFirst('_240p.mp4', '_240p.mp4');
        if (fallbackUrl != raw) {
          _urls['240p'] = fallbackUrl;
        }
      }
      return;
    }

    if (_looksLikeJson(raw)) {
      try {
        final obj = jsonDecode(raw);
        if (obj is Map) {
          _extractUrlsFromJson(obj);
          _extractThumbFromJson(obj);
        }
      } catch (_) {
        _urls['240p'] = _extractFirstHttpUrl(raw);
      }
    } else {
      _urls['240p'] = _extractFirstHttpUrl(raw);
    }

    _chosenKey = _pickBestQuality();
    if (_chosenKey != null) {
      _currentQuality = _chosenKey!;
      _tryWarmup(_urls[_chosenKey!]!);
    }
  }

  void _extractUrlsFromJson(Map obj) {
    final url240 = _toUrl(obj['video_240p'] ?? obj['240p']);
    final url480 = _toUrl(obj['video_480p'] ?? obj['480p']);
    final url720 = _toUrl(obj['video_720p'] ?? obj['720p']);

    if (url240 != null && url240.isNotEmpty) _urls['240p'] = url240;
    if (url480 != null && url480.isNotEmpty) _urls['480p'] = url480;
    if (url720 != null && url720.isNotEmpty) _urls['720p'] = url720;
  }

  void _extractThumbFromJson(Map obj) {
    final t = (obj['video_thumb'] ?? obj['thumbnail_url'])?.toString();
    if (t != null && t.isNotEmpty) _thumbFromJson = t;
  }

  String? _pickBestQuality() {
    if (_urls.containsKey('240p')) {
      return '240p';
    }
    
    if (_urls.containsKey('480p')) {
      return '480p';
    }

    if (_urls.containsKey('720p')) {
      return '720p';
    }

    return _urls.isNotEmpty ? _urls.keys.first : null;
  }

  bool _looksLikeJson(String s) => s.trimLeft().startsWith(RegExp(r'[\{\[]'));

  String? _toUrl(dynamic v) {
    if (v == null) return null;
    if (v is Map && v['url'] is String) return v['url'] as String;
    if (v is String) return v;
    return null;
  }

  String _extractFirstHttpUrl(String raw) {
    final reg = RegExp(r'https?:\/\/[^\s\)\(<>"]+');
    final match = reg.firstMatch(raw);
    return match != null ? match.group(0)! : raw;
  }

  Future<void> _tryWarmup(String url) async {
    try {
      await MediaCache.I.warmupUrl(url, seconds: 6, bps: 120000);
    } catch (_) {}
  }

  Future<void> _attachOrCreate() async {
    _log('🎬 _attachOrCreate()');
    _lastInitError = null;
    _firstFrameRendered = false;
    _ready = false;

    final startUrl = _getStartUrl();

    if (_pool.containsKey(widget.reelId)) {
      final pooled = _pool[widget.reelId]!;
      if (!pooled.isExpired && pooled.url == startUrl) {
        _log('♻️ Using pooled controller');
        _c = pooled.controller;
        pooled.markUsed();
        pooled.isActive = true;
      } else {
        _log('🗑️ Disposing expired/different from pool');
        await _disposeFromPool(widget.reelId);
      }
    }

    if (_c == null) {
      await _createNewController(startUrl);
    } else {
      _reuseExistingController();
    }

    _startPreloading();
  }

  String _getStartUrl() {
    return (_chosenKey != null && _urls[_chosenKey!] != null)
        ? _urls[_chosenKey!]!
        : (_urls.values.isNotEmpty ? _urls.values.first : widget.videoUrl);
  }

  Future<void> _createNewController(String startUrl) async {
    _initializing = true;
    if (mounted) setState(() {});

    try {
      VideoPlayerController? controller;
      Object? lastError;

      try {
        _currentUrl = startUrl;
        final playable = await MediaCache.I.getVideoUrl(startUrl);
        _log('🔗 MediaCache URL: $playable');

        controller = VideoPlayerController.network(
          playable ?? startUrl,
          videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true),
          httpHeaders: {
            'User-Agent': 'Mozilla/5.0',
            'Accept': 'video/mp4,video/*;q=0.9,*/*;q=0.8',
          },
        );

        _setupFirstFrameListener(controller);

        _log('⏳ Initializing controller...');
        await controller.initialize();
        _log('✅ Controller initialized!');

        await controller.setLooping(widget.loop);
        await controller.setVolume(1.0);

        _registerInVideoManager();
        widget.onVideoControllerCreated?.call(controller);
      } catch (e) {
        _log('❌ ERROR initializing: $e');
        lastError = e;
        try {
          await controller?.dispose();
        } catch (_) {}
        controller = null;
      }

      if (controller == null) {
        _handleInitFailure(lastError, startUrl);
      } else {
        _handleInitSuccess(controller);
      }
    } finally {
      _initializing = false;
      _log('🏁 _attachOrCreate() COMPLETED');
      if (mounted) setState(() {});
    }
  }

  void _registerInVideoManager() {
    VideoManager().registerVideo(
      videoId: widget.reelId,
      pause: () {
        if (mounted && _c != null) {
          _pause();
        }
      },
      play: () {
        if (mounted && _c != null && _c!.value.isInitialized) {
          _safePlay();
        }
      },
      isReel: true,
      debugTag: 'reel_player',
      quality: _currentQuality,
      isCompatible: widget.videoCompatible,
    );
  }

  void _handleInitFailure(Object? error, String url) {
    _lastInitError = error ?? Exception('Video init failed');
    _log('❌ Failed to create controller');
    widget.onError?.call(_lastInitError!, _currentUrl ?? url);
    _scheduleRetry();
  }

  void _handleInitSuccess(VideoPlayerController controller) {
    if (_pool.length >= _maxPoolSize) {
      final oldest = _pool.keys.first;
      _disposeFromPool(oldest);
    }
    
    _pool[widget.reelId] = _PooledController(
      controller: controller,
      expiresAt: DateTime.now().add(_poolExpiration),
      videoId: widget.reelId,
      url: _currentUrl ?? '',
      isReady: true,
      isActive: true,
    );
    
    _c = controller;
    
    // ✅ ✅ ✅ إضافة هذا السطر - إعادة تعيين الموضع إلى 0 عند نجاح التهيئة
    controller.seekTo(Duration.zero);
    _log('🔄 Position reset to 0 on init success');

    if (widget.onChewieControllerCreated != null) {
      _chewieController = ChewieController(
        videoPlayerController: controller,
        autoPlay: false,
        looping: widget.loop,
        showControls: false,
        deviceOrientationsAfterFullScreen: [
          DeviceOrientation.portraitUp,
          DeviceOrientation.portraitDown,
        ],
        allowFullScreen: true,
        allowMuting: true,
      );
      widget.onChewieControllerCreated!(_chewieController);
    }

    _installListener();
    _startStallGuard();
    _ready = true;
    _retryCount = 0;

    _updatePlayingState(controller.value.isPlaying);

    _log('✅ Controller READY! Quality: $_currentQuality${_usingFallbackQuality ? ' (fallback)' : ''}');

    widget.onReady?.call();
    VideoManager().markVideoAsReady(widget.reelId);
    _handleAutoPlay();
  }

  void _handleAutoPlay() {
    if (_effectiveVisible && _effectiveAutoplay) {
      if (_isFirstReelInSession) {
        _log('👑 FIRST REEL - FORCING PLAYBACK');
        _forcePlayFirstReel();
      } else {
        _log('🎯 Should auto-play!');
        _applyVisibilityPolicy();
      }
    }
  }

  void _reuseExistingController() {
    _log('♻️ Reusing existing controller');
    
    if (_pool.containsKey(widget.reelId)) {
      _pool[widget.reelId]!.markUsed();
      _pool[widget.reelId]!.isActive = true;
    }
    
    _removeListener();
    _installListener();
    _startStallGuard();
    _ready = _c?.value.isInitialized ?? false;

    if (_c?.value.isInitialized == true) {
      _updatePlayingState(_c!.value.isPlaying);
      
      // ✅ ✅ ✅ إضافة هذا السطر - إعادة تعيين الموضع إلى 0 عند إعادة استخدام المشغل
      _c!.seekTo(Duration.zero);
      _log('🔄 Position reset to 0 on reuse');
    }

    _applyVisibilityPolicy();
    if (mounted) setState(() {});
  }

  void _startPreloading() {
    if (_isPreloading) return;
    _isPreloading = true;
    _preloadCurrentVideo();
  }

  Future<void> _preloadCurrentVideo() async {
    final url = _urls[_chosenKey];
    if (url == null) return;

    try {
      _log('📥 بدء التحميل المسبق للفيديو الحالي...');
      await MediaCache.I.warmupUrl(
        url,
        seconds: 8,
        bps: 1000000,
      );
      _log('✅ اكتمل التحميل المسبق للفيديو الحالي');
      
      VideoManager().registerPreloadedVideo(
        videoId: widget.reelId,
        url: url,
        priority: 5,
      );
    } catch (e) {
      _log('⚠️ فشل التحميل المسبق للفيديو الحالي: $e');
    } finally {
      _isPreloading = false;
    }
  }

  Future<void> _preloadUpcomingVideos() async {
    if (_isPreloadingUpcoming) return;
    if (widget.upcomingVideoUrls == null || widget.upcomingVideoUrls!.isEmpty) return;
    
    _isPreloadingUpcoming = true;
    _log('📥 بدء تسخين ${widget.upcomingVideoUrls!.length} فيديوهات قادمة');
    
    int priority = 4;
    
    for (final url in widget.upcomingVideoUrls!) {
      try {
        await MediaCache.I.warmupUrl(
          url,
          seconds: 3,
          bps: 500000,
        );
        
        final uri = Uri.tryParse(url);
        final videoId = uri?.pathSegments.last ?? 'unknown_${DateTime.now().millisecondsSinceEpoch}';
        
        VideoManager().registerPreloadedVideo(
          videoId: videoId,
          url: url,
          priority: priority--,
        );
        
        _log('✅ تم تسخين فيديو قادم: $videoId');
      } catch (e) {
        _log('⚠️ فشل تسخين فيديو قادم: $e');
      }
      await Future.delayed(const Duration(milliseconds: 50));
    }
    
    _isPreloadingUpcoming = false;
    _log('✅ اكتمل تسخين الفيديوهات القادمة');
  }

  // ✅ دالة تغيير الجودة المحسنة
  void changeQuality(String quality, String newUrl, {Duration? position}) {
    if (!mounted) return;
    
    _log('🔄 تغيير الجودة إلى $quality');
    
    final wasPlaying = _c?.value.isPlaying ?? false;
    final currentPosition = position ?? _lastPos;
    
    // ✅ إيقاف جميع المؤقتات
    _cancelAllTimers();
    
    // ✅ إزالة المستمع القديم
    _removeListener();
    
    // ✅ إعادة تعيين الحالة
    setState(() {
      _currentQuality = quality;
      _chosenKey = quality;
      _currentUrl = newUrl;
      _usingFallbackQuality = quality == '240p';
      _ready = false;
      _firstFrameRendered = false;
      _initializing = true;
    });
    
    // ✅ تدمير المشغل القديم
    final oldController = _c;
    _c = null;
    
    if (oldController != null && oldController.value.isInitialized) {
      try {
        oldController.pause();
        oldController.removeListener(_onTick);
      } catch (e) {
        _log('⚠️ Error cleaning old controller: $e');
      }
    }
    
    // ✅ إزالة من الـ pool القديم
    if (_pool.containsKey(widget.reelId)) {
      _pool.remove(widget.reelId);
    }
    
    // ✅ إنشاء مشغل جديد
    _createNewController(newUrl).then((_) {
      if (!mounted) return;
      
      // ✅ إعادة التشغيل إذا كان الفيديو نشطاً
      if (wasPlaying && mounted) {
        _safePlay();
      }
      
      _log('✅ تم تغيير الجودة بنجاح إلى $quality');
      
    }).catchError((e) {
      _log('❌ فشل تغيير الجودة: $e');
      if (mounted) {
        setState(() {
          _initializing = false;
        });
        widget.onError?.call(e, newUrl);
      }
    });
    
    widget.onQualityChanged?.call(quality, newUrl, null);
  }

  void _scheduleRetry() {
    if (_retryCount >= _maxRetries) {
      _log('❌ Max retries ($_maxRetries) reached');
      return;
    }

    _retryCount++;
    final delay = Duration(seconds: _retryCount * 2);

    _log('🔄 Scheduling retry $_retryCount in ${delay.inSeconds}s');

    _retryTimer?.cancel();
    _retryTimer = Timer(delay, () {
      if (mounted) {
        _log('🔄 Executing retry $_retryCount');
        _attachOrCreate();
      }
    });
  }

  void _forcePlayFirstReel() {
    if (!mounted || _c == null || !_c!.value.isInitialized) {
      _log('⚠️ Cannot force play - not ready');
      return;
    }

    try {
      if (!_c!.value.isPlaying) {
        _log('▶️ FORCE PLAYING FIRST REEL');
        _safePlay().then((_) {
          _log('🎉 First reel play() successful');
          _isFirstReelInSession = false;
        }).catchError((e) {
          _log('❌ First reel play() failed: $e');
        });
      } else {
        _log('⏯️ First reel already playing');
        _isFirstReelInSession = false;
      }
    } catch (e) {
      _log('❌ Error in _forcePlayFirstReel: $e');
    }
  }

  Future<void> _safePlay() async {
    if (_c == null || !_c!.value.isInitialized) {
      _log('⚠️ Cannot play - not initialized');
      return;
    }

    try {
      await _c!.play();
      _log('▶️ تم بدء التشغيل بنجاح');
    } catch (e) {
      _log('⚠️ فشل التشغيل: $e');
      _scheduleRetry();
    }
  }

  void _pause() {
    final c = _c;
    if (c != null && c.value.isInitialized && c.value.isPlaying) {
      c.pause();
      _log('⏸️ Paused');
    }
  }

  void _handleResume() {
    if (_c != null && _c!.value.isInitialized) {
      if (_effectiveVisible && _effectiveAutoplay) {
        _safePlay();
      }
    } else {
      _applyVisibilityPolicyDebounced(forceInit: true);
    }
  }

  void _setupFirstFrameListener(VideoPlayerController controller) {
    controller.addListener(() {
      final value = controller.value;

      if (value.isInitialized && _lastPlayingState != value.isPlaying) {
        _updatePlayingState(value.isPlaying);
      }

      if (value.isInitialized &&
          value.position > Duration.zero &&
          value.duration > Duration.zero &&
          !_firstFrameRendered) {
        _log('✅ FIRST FRAME DETECTED!');
        if (mounted && !_firstFrameRendered) {
          setState(() => _firstFrameRendered = true);
        }
      }

      if (value.isInitialized &&
          value.position >= value.duration - const Duration(milliseconds: 100) &&
          value.isPlaying) {
        widget.onEnded?.call();
      }
    });
  }

  void _updatePlayingState(bool isPlaying) {
    if (_lastPlayingState != isPlaying) {
      _lastPlayingState = isPlaying;
      widget.onStateChanged?.call(isPlaying);
    }
  }

  void _installListener() => _c?.addListener(_onTick);
  void _removeListener() => _c?.removeListener(_onTick);

  void _onTick() {
    final c = _c;
    if (c == null || !c.value.isInitialized) return;

    if (!_firstFrameRendered &&
        c.value.isInitialized &&
        c.value.position > Duration.zero &&
        c.value.duration > Duration.zero) {
      if (mounted) {
        setState(() => _firstFrameRendered = true);
      }
    }
    
    _lastPos = c.value.position;
  }

  void _startStallGuard() {
    _stallTimer?.cancel();
    _stalledTicks = 0;
    _lastPos = Duration.zero;

    final c = _c;
    if (c == null) return;

    _stallTimer = Timer.periodic(const Duration(seconds: 3), (_) async {
      if (!mounted) return;
      final v = c.value;
      if (!v.isInitialized) return;

      final pos = v.position;
      final progressed = (pos - _lastPos).inMilliseconds.abs() >= 250;
      _lastPos = pos;

      if (v.isPlaying && !progressed) {
        _stalledTicks++;
        if (_stalledTicks >= 4) {
          _log('⚠️ Detected stall, restarting...');
          _stalledTicks = 0;
          try {
            await c.pause();
            await Future.delayed(const Duration(milliseconds: 100));
            await c.play();
            _log('✅ Restarted after stall');
          } catch (_) {}
        }
      } else {
        _stalledTicks = 0;
      }
    });
  }

  void _applyVisibilityPolicyDebounced({bool forceInit = false}) {
    _visibilityDebounce?.cancel();
    _visibilityDebounce = Timer(
      const Duration(milliseconds: _visibilityDebounceMs),
      () async {
        if (!mounted) return;
        if (forceInit) {
          await _attachOrCreate();
          return;
        }
        _applyVisibilityPolicy();
      },
    );
  }

  void _applyVisibilityPolicy() {
    if (!mounted) return;

    final c = _c;
    final shouldPlay = _effectiveVisible &&
        _visibleDetector &&
        _effectiveAutoplay &&
        _ready;

    if (c == null || !c.value.isInitialized) {
      return;
    }

    try {
      if (shouldPlay) {
        if (!c.value.isPlaying) {
          // ✅ إعادة تعيين الموضع إلى 0 عند بدء التشغيل
          if (c.value.position > Duration.zero) {
            c.seekTo(Duration.zero);
            _log('🔄 Position reset to 0 on play');
          }
          _safePlay();
        }
      } else {
        if (c.value.isPlaying && !_effectiveVisible) {
          _pause();
        }
      }
    } catch (e) {
      _log('⚠️ Error in _applyVisibilityPolicy: $e');
    }
  }
  
  static Future<void> _disposeFromPool(String key) async {
    final old = _pool.remove(key);
    if (old != null) {
      try {
        await old.controller.pause();
      } catch (_) {}
      await old.controller.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = _c;
    final initialized = c?.value.isInitialized == true;
    final ar = widget.aspectRatio ?? (initialized ? c!.value.aspectRatio : (9 / 16));

    Widget media;

    if (_lastInitError != null) {
      media = _ErrorOverlay(
        onRetry: _attachOrCreate,
        errorDetails: _lastInitError.toString(),
      );
    } else if (_initializing || !initialized) {
      media = _buildLoadingState();
    } else {
      media = _buildVideoWithTransition();
    }

    return GestureDetector(
      onTap: widget.onTap, // ✅ إضافة معالج النقر
      child: Stack(
        children: [
          VisibilityDetector(
            key: Key('reel-player-${widget.reelId}'),
            onVisibilityChanged: (info) {
              if (!mounted) return;
              final now = info.visibleFraction > 0.1;
              if (now != _visibleDetector) {
                _visibleDetector = now;
                _applyVisibilityPolicyDebounced();
                if (mounted) setState(() {});
              }
            },
            child: AspectRatio(aspectRatio: ar, child: media),
          ),
        ],
      ),
    );
  }

  Widget _buildLoadingState() {
    return Stack(
      fit: StackFit.expand,
      children: [
        if (_coverUrl != null && _coverUrl!.isNotEmpty)
          Image.network(
            _coverUrl!,
            fit: widget.fit,
            errorBuilder: (_, __, ___) => _placeholder(),
          )
        else
          _placeholder(),
        const Center(
          child: SizedBox(
            width: 28,
            height: 28,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
      ],
    );
  }

  Widget _buildVideoWithTransition() {
    final c = _c!;

    return Stack(
      fit: StackFit.expand,
      children: [
        if (_coverUrl != null && _coverUrl!.isNotEmpty && !_firstFrameRendered)
          Image.network(
            _coverUrl!,
            fit: widget.fit,
            errorBuilder: (_, __, ___) => _placeholder(),
          ),
        Positioned.fill(
          child: AnimatedOpacity(
            opacity: _firstFrameRendered ? 1.0 : 0.0,
            duration: const Duration(milliseconds: 300),
            child: FittedBox(
              fit: widget.fit,
              clipBehavior: Clip.hardEdge,
              child: SizedBox(
                width: c.value.aspectRatio >= 1 ? 360 * c.value.aspectRatio : 360,
                height: c.value.aspectRatio >= 1 ? 360 : 360 / c.value.aspectRatio,
                child: VideoPlayer(c),
              ),
            ),
          ),
        ),
        if (!_firstFrameRendered)
          const Center(
            child: SizedBox(
              width: 28,
              height: 28,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          ),
      ],
    );
  }

  Widget _placeholder() => Container(
        color: Colors.black12,
        alignment: Alignment.center,
        child: const Icon(Icons.movie, size: 40, color: Colors.black45),
      );
}

class _ErrorOverlay extends StatelessWidget {
  final VoidCallback onRetry;
  final String errorDetails;

  const _ErrorOverlay({
    required this.onRetry,
    required this.errorDetails,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      color: Colors.black,
      alignment: Alignment.center,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'تعذّر تشغيل الفيديو.\nحاول مجددًا أو استخدم شبكة أقوى.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white70, fontSize: 12),
            ),
            const SizedBox(height: 8),
            Text(
              errorDetails,
              style: const TextStyle(color: Colors.redAccent, fontSize: 10),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: onRetry,
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.white,
                side: const BorderSide(color: Colors.white70),
              ),
              icon: const Icon(Icons.refresh, size: 18),
              label: const Text('إعادة المحاولة'),
            ),
          ],
        ),
      ),
    );
  }
}