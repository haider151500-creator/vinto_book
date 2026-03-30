// lib/managers/video_manager.dart
// ✅ النسخة فائقة السرعة (v4.2) - مع إصلاح حفظ الموضع
// ✅ إصلاح: تحديث الجودة يعيد تعيين الموضع إلى 0
// ✅ إضافة updateVideoQuality لتحديث الجودة عند تغييرها
// ✅ إضافة _PreloadedVideo لإدارة الفيديوهات المسخنة مسبقاً
// ✅ إضافة registerPreloadedVideo, markVideoAsReady, isVideoPreloaded
// ✅ تنظيف الفيديوهات المسخنة القديمة

import 'dart:async';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

// ✅ معلومات محسنة للفيديو
class VideoControllerInfo {
  final String videoId;
  final VoidCallback pause;
  final VoidCallback play;
  final bool isReel;
  final DateTime registeredAt;
  final String? debugTag;
  
  // ✅ إضافات جديدة
  final String? currentQuality;     // الجودة الحالية
  final bool isCompatible;          // هل الفيديو متوافق
  final int priority;               // أولوية الاحتفاظ (1-10)
  final double lastKnownPosition;    // آخر موضع معروف (بالثواني)
  final Duration loadTime;           // وقت التحميل
  
  VideoControllerInfo({
    required this.videoId,
    required this.pause,
    required this.play,
    this.isReel = true,
    this.debugTag,
    this.currentQuality = '480p',
    this.isCompatible = true,
    this.priority = 5,
    this.lastKnownPosition = 0.0,
    Duration? loadTime,
  })  : registeredAt = DateTime.now(),
        loadTime = loadTime ?? Duration.zero;
  
  // ✅ عمر الفيديو بالثواني
  int get ageInSeconds => DateTime.now().difference(registeredAt).inSeconds;
  
  // ✅ هل يمكن التخلص منه؟
  bool get canDispose => 
      priority < 8 && ageInSeconds > 30 && !isActive;
  
  bool isActive = false;
  
  @override
  String toString() {
    return 'VideoControllerInfo('
        'id: $videoId, '
        'quality: $currentQuality, '
        'compatible: $isCompatible, '
        'age: ${ageInSeconds}s, '
        'priority: $priority, '
        'tag: $debugTag)';
  }
}

// ✅ **جديد: كلاس للفيديوهات المسخنة مسبقاً**
class _PreloadedVideo {
  final String url;
  final int priority;
  final DateTime preloadedAt;
  bool isReady;
  DateTime? markedReadyAt;
  
  _PreloadedVideo({
    required this.url,
    required this.priority,
    required this.preloadedAt,
    this.isReady = false,
    this.markedReadyAt,
  });
  
  // ✅ عمر الفيديو المسخن بالثواني
  int get ageInSeconds => DateTime.now().difference(preloadedAt).inSeconds;
  
  // ✅ الوقت منذ أن أصبح جاهزاً
  int? get readySeconds => markedReadyAt != null 
      ? DateTime.now().difference(markedReadyAt!).inSeconds 
      : null;
  
  // ✅ هل يمكن التخلص منه؟ (أقدم من 5 دقائق وأولوية منخفضة)
  bool get canDispose => ageInSeconds > 300 && priority < 5;
  
  @override
  String toString() {
    return '_PreloadedVideo('
        'url: ${url.substring(0, min(30, url.length))}..., '
        'priority: $priority, '
        'age: ${ageInSeconds}s, '
        'ready: $isReady)';
  }
  
  static int min(int a, int b) => a < b ? a : b;
}

class VideoManager {
  static final VideoManager _instance = VideoManager._internal();
  factory VideoManager() => _instance;
  VideoManager._internal();

  // ==================== الثوابت ====================
  static const int _maxCacheSize = 15;           // الحد الأقصى للفيديوهات المخزنة
  static const int _maxPreloadedCacheSize = 30;  // ✅ الحد الأقصى للفيديوهات المسخنة
  static const int _maxPerformanceLogs = 3;      // ✅ تقليل logs إلى 3 مرات فقط
  static const Duration _maxActiveDuration = Duration(minutes: 10);
  static const Duration _cleanupInterval = Duration(minutes: 2); // ✅ كل دقيقتين بدلاً من 30 ثانية
  
  // ==================== المتغيرات ====================
  final Map<String, VideoControllerInfo> _registeredVideos = {};
  final ValueNotifier<String?> _activeVideoId = ValueNotifier<String?>(null);
  final StreamController<String> _videoStateController = StreamController<String>.broadcast();
  
  // ✅ إضافة خريطة للجودة حسب الفيديو
  final Map<String, String> _videoQualities = {};
  
  // ✅ إضافة خريطة لأوقات التحميل
  final Map<String, Duration> _videoLoadTimes = {};
  
  // ✅ **جديد: خريطة للفيديوهات المسخنة مسبقاً**
  final Map<String, _PreloadedVideo> _preloadedVideos = {};
  
  String? _lastActivatedVideoId;
  Timer? _cleanupTimer;
  
  bool _isPaused = false;
  int _performanceLogCount = 0;
  
  // ==================== Getters ====================
  ValueNotifier<String?> get activeVideoId => _activeVideoId;
  Stream<String> get videoStateStream => _videoStateController.stream;
  int get registeredCount => _registeredVideos.length;
  int get preloadedCount => _preloadedVideos.length;
  List<String> get registeredVideos => _registeredVideos.keys.toList();
  List<String> get preloadedVideos => _preloadedVideos.keys.toList();
  
  // ✅ الحصول على جودة فيديو معين
  String? getVideoQuality(String videoId) => _videoQualities[videoId];
  
  // ✅ الحصول على وقت تحميل فيديو معين
  Duration? getVideoLoadTime(String videoId) => _videoLoadTimes[videoId];
  
  // ✅ **جديد: التحقق من أن الفيديو مسخن وجاهز**
  bool isVideoPreloaded(String videoId) {
    return _preloadedVideos.containsKey(videoId) && 
           _preloadedVideos[videoId]!.isReady;
  }
  
  // ✅ **جديد: الحصول على معلومات فيديو مسخن**
  _PreloadedVideo? getPreloadedVideo(String videoId) => _preloadedVideos[videoId];

  // ==================== دورة الحياة ====================
  void _startCleanupTimer() {
    _cleanupTimer?.cancel();
    _cleanupTimer = Timer.periodic(_cleanupInterval, (_) {
      _performCleanup();
      _cleanupPreloadedVideos(); // ✅ تنظيف الفيديوهات المسخنة أيضاً
    });
  }

  // ==================== التسجيل والإلغاء ====================
  void registerVideo({
    required String videoId,
    required VoidCallback pause,
    required VoidCallback play,
    bool isReel = true,
    String? debugTag,
    String? quality,
    bool isCompatible = true,
    int priority = 5,
    Duration? loadTime,
  }) {
    if (videoId.isEmpty) {
      if (_performanceLogCount < _maxPerformanceLogs) {
        print('⚠️ VideoManager: Cannot register video with empty ID');
      }
      return;
    }

    // ✅ تسجيل معلومات الجودة
    if (quality != null) {
      _videoQualities[videoId] = quality;
    }
    
    // ✅ تسجيل وقت التحميل
    if (loadTime != null) {
      _videoLoadTimes[videoId] = loadTime;
    }

    if (_registeredVideos.containsKey(videoId)) {
      // تحديث المعلومات
      final oldInfo = _registeredVideos[videoId]!;
      final updatedInfo = VideoControllerInfo(
        videoId: videoId,
        pause: pause,
        play: play,
        isReel: isReel,
        debugTag: debugTag,
        currentQuality: quality ?? oldInfo.currentQuality,
        isCompatible: isCompatible,
        priority: priority,
        lastKnownPosition: 0.0, // ✅ إعادة تعيين الموضع إلى 0
        loadTime: loadTime ?? oldInfo.loadTime,
      );
      updatedInfo.isActive = oldInfo.isActive;
      _registeredVideos[videoId] = updatedInfo;
      
      if (_performanceLogCount < _maxPerformanceLogs) {
        print('🔄 VideoManager: Updated video $videoId');
      }
      _videoStateController.add('updated:$videoId');
      return;
    }
    
    // تسجيل جديد
    final newInfo = VideoControllerInfo(
      videoId: videoId,
      pause: pause,
      play: play,
      isReel: isReel,
      debugTag: debugTag,
      currentQuality: quality,
      isCompatible: isCompatible,
      priority: priority,
      loadTime: loadTime ?? Duration.zero,
    );
    
    _registeredVideos[videoId] = newInfo;
    
    if (_performanceLogCount < _maxPerformanceLogs) {
      print('✅ VideoManager: Registered video $videoId');
      _performanceLogCount++;
    }
    _videoStateController.add('registered:$videoId');
    
    // ✅ بدء مؤقت التنظيف إذا لم يكن موجوداً
    if (_cleanupTimer == null) {
      _startCleanupTimer();
    }
    
    // ✅ تشغيل إذا كان نشطاً
    if (_activeVideoId.value == videoId) {
      newInfo.isActive = true;
      _safePlayVideo(newInfo);
    }
    
    // ✅ التحقق من حجم الذاكرة
    _enforceCacheLimit();
  }

  void unregisterVideo(String videoId) {
    if (videoId.isEmpty) {
      if (_performanceLogCount < _maxPerformanceLogs) {
        print('⚠️ VideoManager: Cannot unregister video with empty ID');
      }
      return;
    }

    final videoInfo = _registeredVideos[videoId];
    if (videoInfo == null) {
      if (_performanceLogCount < _maxPerformanceLogs) {
        print('⚠️ VideoManager: Video $videoId not found for unregister');
      }
      return;
    }
    
    // إيقاف إذا كان نشطاً
    if (_activeVideoId.value == videoId) {
      _safePauseVideo(videoInfo);
      _activeVideoId.value = null;
    }
    
    // إزالة المعلومات
    _registeredVideos.remove(videoId);
    _videoQualities.remove(videoId);
    _videoLoadTimes.remove(videoId);
    
    if (_performanceLogCount < _maxPerformanceLogs) {
      print('🗑️ VideoManager: Unregistered video $videoId');
    }
    _videoStateController.add('unregistered:$videoId');
    
    if (_lastActivatedVideoId == videoId) {
      _lastActivatedVideoId = null;
    }
  }

  // ✅ **جديد: تحديث جودة الفيديو - مع إعادة تعيين الموضع إلى 0**
  void updateVideoQuality(String videoId, String newQuality) {
    if (videoId.isEmpty) return;
    
    final videoInfo = _registeredVideos[videoId];
    if (videoInfo != null) {
      // ✅ تحديث الجودة في VideoControllerInfo - إعادة تعيين الموضع إلى 0
      final updatedInfo = VideoControllerInfo(
        videoId: videoId,
        pause: videoInfo.pause,
        play: videoInfo.play,
        isReel: videoInfo.isReel,
        debugTag: videoInfo.debugTag,
        currentQuality: newQuality,
        isCompatible: videoInfo.isCompatible,
        priority: videoInfo.priority,
        lastKnownPosition: 0.0, // ✅ إعادة تعيين الموضع إلى 0 (بداية الفيديو)
        loadTime: videoInfo.loadTime,
      );
      updatedInfo.isActive = videoInfo.isActive;
      _registeredVideos[videoId] = updatedInfo;
      
      // ✅ تحديث خريطة الجودة
      _videoQualities[videoId] = newQuality;
      
      if (_performanceLogCount < _maxPerformanceLogs) {
        print('🔄 VideoManager: Updated quality for $videoId to $newQuality (position reset to 0)');
      }
      
      _videoStateController.add('quality_updated:$videoId:$newQuality');
    } else if (_performanceLogCount < _maxPerformanceLogs) {
      print('⚠️ VideoManager: Cannot update quality for unknown video $videoId');
    }
  }

  // ✅ **جديد: تسجيل فيديو مسخن مسبقاً**
  void registerPreloadedVideo({
    required String videoId,
    required String url,
    int priority = 3,
  }) {
    if (videoId.isEmpty) {
      if (_performanceLogCount < _maxPerformanceLogs) {
        print('⚠️ VideoManager: Cannot register preloaded video with empty ID');
      }
      return;
    }

    // ✅ التحقق من وجود الفيديو مسبقاً
    if (_preloadedVideos.containsKey(videoId)) {
      final existing = _preloadedVideos[videoId]!;
      if (existing.url == url) {
        // تحديث الوقت فقط
        _preloadedVideos[videoId] = _PreloadedVideo(
          url: url,
          priority: priority,
          preloadedAt: DateTime.now(),
          isReady: existing.isReady,
          markedReadyAt: existing.markedReadyAt,
        );
        
        if (_performanceLogCount < _maxPerformanceLogs) {
          print('🔄 VideoManager: Updated preloaded video $videoId');
        }
      } else {
        // عنوان مختلف - استبدال
        _preloadedVideos[videoId] = _PreloadedVideo(
          url: url,
          priority: priority,
          preloadedAt: DateTime.now(),
        );
        
        if (_performanceLogCount < _maxPerformanceLogs) {
          print('🔄 VideoManager: Replaced preloaded video $videoId');
        }
      }
    } else {
      // تسجيل جديد
      _preloadedVideos[videoId] = _PreloadedVideo(
        url: url,
        priority: priority,
        preloadedAt: DateTime.now(),
      );
      
      if (_performanceLogCount < _maxPerformanceLogs) {
        print('📥 VideoManager: Registered preloaded video $videoId');
      }
    }
    
    // ✅ تطبيق حد الذاكرة للفيديوهات المسخنة
    _enforcePreloadedCacheLimit();
  }

  // ✅ **جديد: تحديد أن الفيديو جاهز للتشغيل**
  void markVideoAsReady(String videoId) {
    final video = _preloadedVideos[videoId];
    if (video != null) {
      video.isReady = true;
      video.markedReadyAt = DateTime.now();
      
      if (_performanceLogCount < _maxPerformanceLogs) {
        print('✅ VideoManager: Video $videoId is ready (${video.ageInSeconds}s)');
      }
      
      _videoStateController.add('ready:$videoId');
    } else if (_performanceLogCount < _maxPerformanceLogs) {
      print('⚠️ VideoManager: Cannot mark unknown video $videoId as ready');
    }
  }

  // ✅ **جديد: تطبيق حد الذاكرة للفيديوهات المسخنة**
  void _enforcePreloadedCacheLimit() {
    if (_preloadedVideos.length <= _maxPreloadedCacheSize) return;
    
    if (_performanceLogCount < _maxPerformanceLogs) {
      print('⚠️ VideoManager: Preloaded cache limit reached');
    }
    
    // ترتيب الفيديوهات المسخنة حسب الأولوية والعمر
    final sortedVideos = _preloadedVideos.entries.toList()
      ..sort((a, b) {
        // 1. الفيديوهات الجاهزة لها أولوية أعلى
        if (a.value.isReady && !b.value.isReady) return -1;
        if (!a.value.isReady && b.value.isReady) return 1;
        
        // 2. الأولوية الأعلى تبقى
        if (a.value.priority != b.value.priority) {
          return b.value.priority.compareTo(a.value.priority);
        }
        
        // 3. الأحدث يبقى
        return b.value.preloadedAt.compareTo(a.value.preloadedAt);
      });
    
    // إزالة الفائض
    final toRemove = sortedVideos.sublist(_maxPreloadedCacheSize);
    for (final entry in toRemove) {
      if (_performanceLogCount < _maxPerformanceLogs) {
        print('🧹 VideoManager: Removing excess preloaded video ${entry.key}');
      }
      _preloadedVideos.remove(entry.key);
    }
  }

  // ✅ **جديد: تنظيف الفيديوهات المسخنة القديمة**
  void _cleanupPreloadedVideos() {
    final now = DateTime.now();
    final toRemove = <String>[];
    
    for (final entry in _preloadedVideos.entries) {
      final video = entry.value;
      
      // ✅ شروط التنظيف:
      // 1. أقدم من 5 دقائق (300 ثانية)
      // 2. أولوية منخفضة (< 5)
      // 3. ليس فيديو مسجل (إذا كان مسجلاً، نحتفظ به)
      final isOld = video.ageInSeconds > 300;
      final isLowPriority = video.priority < 5;
      final isNotRegistered = !_registeredVideos.containsKey(entry.key);
      
      if (isOld && isLowPriority && isNotRegistered) {
        toRemove.add(entry.key);
      }
    }
    
    for (final videoId in toRemove) {
      _preloadedVideos.remove(videoId);
    }
    
    if (toRemove.isNotEmpty && _performanceLogCount < _maxPerformanceLogs) {
      print('🧹 VideoManager: Cleaned up ${toRemove.length} old preloaded videos');
    }
  }

  // ✅ تطبيق حد الذاكرة مع أولويات ذكية
  void _enforceCacheLimit() {
    if (_registeredVideos.length <= _maxCacheSize) return;
    
    if (_performanceLogCount < _maxPerformanceLogs) {
      print('⚠️ VideoManager: Cache limit reached');
    }
    
    // ترتيب الفيديوهات حسب معايير الإبقاء
    final sortedVideos = _registeredVideos.entries.toList()
      ..sort((a, b) {
        // 1. الفيديو النشط له الأولوية القصوى
        if (a.key == _activeVideoId.value) return -1;
        if (b.key == _activeVideoId.value) return 1;
        
        // 2. الأولوية الأعلى تبقى
        if (a.value.priority != b.value.priority) {
          return b.value.priority.compareTo(a.value.priority);
        }
        
        // 3. الأحدث يبقى
        return b.value.registeredAt.compareTo(a.value.registeredAt);
      });
    
    // إزالة الفائض
    final toRemove = sortedVideos.sublist(_maxCacheSize);
    for (final entry in toRemove) {
      if (_performanceLogCount < _maxPerformanceLogs) {
        print('🧹 VideoManager: Removing excess video ${entry.key}');
      }
      unregisterVideo(entry.key);
    }
  }

  // ==================== التفعيل والتشغيل ====================
  void activateVideo(String videoId) {
    if (videoId.isEmpty) {
      if (_performanceLogCount < _maxPerformanceLogs) {
        print('⚠️ VideoManager: Cannot activate video with empty ID');
      }
      return;
    }

    // ✅ إزالة Debounce - تنفيذ فوري
    _executeActivation(videoId);
  }

  void _executeActivation(String videoId) {
    if (_isPaused) {
      if (_performanceLogCount < _maxPerformanceLogs) {
        print('⏸️ VideoManager: Cannot activate - manager is paused');
      }
      return;
    }

    if (_activeVideoId.value == videoId) {
      // لا حاجة لطباعة "already active" في كل مرة
      return;
    }
    
    if (_performanceLogCount < _maxPerformanceLogs) {
      print('🎯 VideoManager: Activating video $videoId');
    }
    
    final newVideo = _registeredVideos[videoId];
    if (newVideo == null) {
      if (_performanceLogCount < _maxPerformanceLogs) {
        print('❌ VideoManager: Video $videoId not registered');
      }
      _videoStateController.add('not_found:$videoId');
      return;
    }
    
    // إيقاف الفيديو الحالي
    if (_activeVideoId.value != null) {
      final previousId = _activeVideoId.value!;
      final previousVideo = _registeredVideos[previousId];
      if (previousVideo != null) {
        previousVideo.isActive = false;
        _safePauseVideo(previousVideo);
      }
    }
    
    // تشغيل الجديد
    newVideo.isActive = true;
    _safePlayVideo(newVideo);
  }

  void _safePlayVideo(VideoControllerInfo videoInfo) {
    try {
      videoInfo.play();
      _activeVideoId.value = videoInfo.videoId;
      _lastActivatedVideoId = videoInfo.videoId;
      _videoStateController.add('playing:${videoInfo.videoId}');
      
      if (_performanceLogCount < _maxPerformanceLogs) {
        print('✅ VideoManager: Activated video ${videoInfo.videoId}');
      }
    } catch (e) {
      if (_performanceLogCount < _maxPerformanceLogs) {
        print('⚠️ VideoManager: Error activating video ${videoInfo.videoId}: $e');
      }
      _videoStateController.add('error:${videoInfo.videoId}:$e');
      
      _registeredVideos.remove(videoInfo.videoId);
      if (_activeVideoId.value == videoInfo.videoId) {
        _activeVideoId.value = null;
      }
    }
  }

  void _safePauseVideo(VideoControllerInfo videoInfo) {
    try {
      videoInfo.pause();
      _videoStateController.add('paused:${videoInfo.videoId}');
    } catch (e) {
      if (_performanceLogCount < _maxPerformanceLogs) {
        print('⚠️ VideoManager: Error pausing video ${videoInfo.videoId}: $e');
      }
      _registeredVideos.remove(videoInfo.videoId);
      if (_activeVideoId.value == videoInfo.videoId) {
        _activeVideoId.value = null;
      }
    }
  }

  // ==================== إيقاف وتشغيل ====================
  void pauseAllVideos() {
    if (_registeredVideos.isEmpty) {
      return;
    }

    if (_performanceLogCount < _maxPerformanceLogs) {
      print('⏸️ VideoManager: Pausing all videos');
    }
    
    int pausedCount = 0;
    final videosToPause = List<VideoControllerInfo>.from(_registeredVideos.values);
    
    for (final videoInfo in videosToPause) {
      try {
        videoInfo.isActive = false;
        videoInfo.pause();
        pausedCount++;
      } catch (e) {
        _registeredVideos.remove(videoInfo.videoId);
      }
    }
    
    _activeVideoId.value = null;
    _lastActivatedVideoId = null;
    _videoStateController.add('all_paused:$pausedCount');
  }

  void stopAllVideos() {
    pauseAllVideos();
  }

  void pauseVideo(String videoId) {
    if (videoId.isEmpty) return;
    
    final videoInfo = _registeredVideos[videoId];
    if (videoInfo != null) {
      videoInfo.isActive = false;
      _safePauseVideo(videoInfo);
      
      if (_activeVideoId.value == videoId) {
        _activeVideoId.value = null;
      }
    }
  }

  void playVideo(String videoId) {
    if (videoId.isEmpty) return;
    
    final videoInfo = _registeredVideos[videoId];
    if (videoInfo != null) {
      if (_isPaused) return;
      
      videoInfo.isActive = true;
      _safePlayVideo(videoInfo);
    }
  }

  void toggleVideo(String videoId) {
    if (isVideoActive(videoId)) {
      pauseVideo(videoId);
    } else {
      playVideo(videoId);
    }
  }

  // ==================== إدارة الحالة ====================
  void pause() {
    _isPaused = true;
    pauseAllVideos();
  }

  void resume() {
    _isPaused = false;
  }

  String? get currentlyPlaying => _activeVideoId.value;
  
  bool isVideoActive(String videoId) => _activeVideoId.value == videoId;
  
  bool isVideoRegistered(String videoId) => _registeredVideos.containsKey(videoId);
  
  VideoControllerInfo? getVideoInfo(String videoId) => _registeredVideos[videoId];

  // ==================== التنظيف ====================
  void _performCleanup() {
    final now = DateTime.now();
    final toRemove = <String>[];
    
    for (final entry in _registeredVideos.entries) {
      final videoInfo = entry.value;
      
      // ✅ شروط التنظيف:
      // 1. فيديو غير نشط وأقدم من دقيقة
      // 2. أولوية منخفضة (< 5)
      // 3. ليس الفيديو النشط حالياً
      
      final isOld = videoInfo.ageInSeconds > 60;
      final isLowPriority = videoInfo.priority < 5;
      final isNotActive = entry.key != _activeVideoId.value;
      
      if (isOld && isLowPriority && isNotActive) {
        toRemove.add(entry.key);
      }
    }
    
    for (final videoId in toRemove) {
      unregisterVideo(videoId);
    }
    
    if (toRemove.isNotEmpty && _performanceLogCount < _maxPerformanceLogs) {
      print('🧹 VideoManager: Auto-cleaned ${toRemove.length} videos');
    }
  }

  void cleanupOldVideos({Duration? maxAge}) {
    final cutoffTime = DateTime.now().subtract(maxAge ?? const Duration(minutes: 5));
    final toRemove = <String>[];
    
    for (final entry in _registeredVideos.entries) {
      if (entry.value.registeredAt.isBefore(cutoffTime) && 
          entry.key != _activeVideoId.value) {
        toRemove.add(entry.key);
      }
    }
    
    for (final videoId in toRemove) {
      unregisterVideo(videoId);
    }
  }

  // ✅ **تم إصلاح المشكلة هنا - إضافة ?? 0 للتعامل مع int?**
  void cleanupInactiveVideos(List<String> visibleVideoIds) {
    if (visibleVideoIds.isEmpty) return;
    
    final visibleSet = Set<String>.from(visibleVideoIds);
    final toRemove = <String>[];
    
    for (final videoId in _registeredVideos.keys) {
      // ✅ نحتفظ فقط بالفيديوهات المرئية والفيديو النشط
      if (!visibleSet.contains(videoId) && 
          videoId != _activeVideoId.value &&
          (_registeredVideos[videoId]?.priority ?? 0) < 8) {  // ✅ تم الإصلاح بإضافة ?? 0
        toRemove.add(videoId);
      }
    }
    
    for (final videoId in toRemove) {
      unregisterVideo(videoId);
    }
  }

  void cleanup() {
    cleanupOldVideos(maxAge: const Duration(minutes: 2));
    _cleanupPreloadedVideos(); // ✅ تنظيف المسخنة أيضاً
  }

  void reset() {
    _cleanupTimer?.cancel();
    _cleanupTimer = null;
    
    pauseAllVideos();
    _registeredVideos.clear();
    _videoQualities.clear();
    _videoLoadTimes.clear();
    _preloadedVideos.clear(); // ✅ تنظيف المسخنة
    _activeVideoId.value = null;
    _lastActivatedVideoId = null;
    _isPaused = false;
    
    _videoStateController.add('reset');
  }

  // ==================== التحقق والصحة ====================
  bool validateSystem() {
    bool isValid = true;
    
    if (_activeVideoId.value != null && 
        !_registeredVideos.containsKey(_activeVideoId.value)) {
      _activeVideoId.value = null;
      isValid = false;
    }
    
    return isValid;
  }

  // ==================== الأداء والإحصائيات ====================
  void trackPerformance() {
    _performanceLogCount++;
    if (_performanceLogCount > _maxPerformanceLogs) return;
    
    print('\n📈 VideoManager Performance:');
    print('  - Registered videos: ${_registeredVideos.length}/$_maxCacheSize');
    print('  - Preloaded videos: ${_preloadedVideos.length}/$_maxPreloadedCacheSize');
    print('  - Active video: ${_activeVideoId.value ?? "None"}');
    print('  - Is paused: $_isPaused');
  }

  void debugPrintStatus({bool fullDetails = false}) {
    if (_performanceLogCount >= _maxPerformanceLogs) return;
    
    print('\n🎬 === VideoManager Status ===');
    print('📊 Total registered: ${_registeredVideos.length}/$_maxCacheSize');
    print('📥 Total preloaded: ${_preloadedVideos.length}/$_maxPreloadedCacheSize');
    print('▶️ Currently playing: ${_activeVideoId.value ?? "None"}');
    print('⏱️ Last activated: $_lastActivatedVideoId');
    print('⏸️ Is paused: $_isPaused');
    
    if (fullDetails && _performanceLogCount < _maxPerformanceLogs) {
      print('📋 Registered videos:');
      int index = 0;
      
      // ترتيب حسب النشاط ثم الأولوية
      final sortedEntries = _registeredVideos.entries.toList()
        ..sort((a, b) {
          if (a.key == _activeVideoId.value) return -1;
          if (b.key == _activeVideoId.value) return 1;
          return b.value.priority.compareTo(a.value.priority);
        });
      
      for (final entry in sortedEntries) {
        final videoInfo = entry.value;
        final isActive = entry.key == _activeVideoId.value;
        
        print('  ${++index}. ${entry.key}');
        print('     ├─ Status: ${isActive ? "ACTIVE" : "inactive"}');
        print('     ├─ Quality: ${videoInfo.currentQuality}');
        print('     ├─ Priority: ${videoInfo.priority}/10');
        print('     ├─ Age: ${videoInfo.ageInSeconds}s');
        print('     └─ Tag: ${videoInfo.debugTag ?? "N/A"}');
      }
      
      if (_preloadedVideos.isNotEmpty) {
        print('📋 Preloaded videos:');
        index = 0;
        final sortedPreloaded = _preloadedVideos.entries.toList()
          ..sort((a, b) {
            if (a.value.isReady && !b.value.isReady) return -1;
            if (!a.value.isReady && b.value.isReady) return 1;
            return b.value.priority.compareTo(a.value.priority);
          });
        
        for (final entry in sortedPreloaded) {
          final video = entry.value;
          print('  ${++index}. ${entry.key}');
          print('     ├─ Ready: ${video.isReady ? "YES" : "NO"}');
          print('     ├─ Priority: ${video.priority}/10');
          print('     ├─ Age: ${video.ageInSeconds}s');
          print('     └─ URL: ${video.url.substring(0, min(40, video.url.length))}...');
        }
      }
    }
    print('🎬 ============================\n');
  }

  // ==================== التخلص ====================
  void dispose() {
    _cleanupTimer?.cancel();
    _cleanupTimer = null;
    
    pauseAllVideos();
    _registeredVideos.clear();
    _videoQualities.clear();
    _videoLoadTimes.clear();
    _preloadedVideos.clear(); // ✅ تنظيف المسخنة
    _activeVideoId.dispose();
    
    if (!_videoStateController.isClosed) {
      _videoStateController.close();
    }
  }
}

// دالة مساعدة للتقصير في الطباعة
int min(int a, int b) => a < b ? a : b;