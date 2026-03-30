// lib/services/media_cache.dart
import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'offline_cache.dart'; // ✅ استيراد OfflineCache لنظام التخزين الكامل

class MediaCache {
  MediaCache._internal();
  static final MediaCache I = MediaCache._internal();

  // كاش الصور والفيديو المحلي
  BaseCacheManager? _imagesCache;
  BaseCacheManager get imagesCache => _imagesCache ?? DefaultCacheManager();

  // للتخزين على الويب
  SharedPreferences? _prefs;
  final Map<String, String> _memoryCache = {}; // كاش مؤقت في الذاكرة

  // ========================= إعدادات عامة =========================

  // رابط الـ Worker
  String _workerBase = 'https://reels-worker.haider151500.workers.dev';

  void setWorkerBase(String base) {
    if (base.trim().isNotEmpty) _workerBase = base.trim();
  }

  // جودة يختارها المستخدم (اختياري)
  String _preferred = 'auto'; // ✅ تم التعديل: auto افتراضياً بدلاً من 480p

  void setUserPreferredQuality(String tier) {
    if (['auto', '240p', '480p', '720p'].contains(tier)) {
      _preferred = tier;
    }
  }

  // ✅ دالة جديدة: setPreferredQuality (لتوافق مع reel_card.dart)
  void setPreferredQuality(String quality) {
    if (['auto', '240p', '360p', '480p', '720p'].contains(quality)) {
      _preferred = quality;
      print('🎬 MediaCache: Preferred quality set to $quality');
      
      // ✅ حفظ الجودة في SharedPreferences للاستخدام المستقبلي
      if (_prefs != null) {
        _prefs!.setString('preferred_quality', quality);
      }
    }
  }

  // ✅ دالة للحصول على الجودة المفضلة
  String getPreferredQuality() => _preferred;

  // سرعة الإنترنت (kbps)
  double _lastKbps = 750;

  void setNetworkKbps(double kbps) {
    if (kbps > 1) _lastKbps = kbps;
  }

  double estimateNetworkKbps() => _lastKbps;

  void updateSpeedFromSample({required int bytes, required Duration elapsed}) {
    if (elapsed.inMilliseconds <= 0 || bytes <= 0) return;
    final sec = elapsed.inMilliseconds / 1000.0;
    final kbps = (bytes * 8.0) / 1024.0 / sec;
    setNetworkKbps(kbps);
  }

  // ========================= أدوات داخلية =========================

  bool _isHls(String url) {
    final L = url.toLowerCase();
    return L.endsWith('.m3u8') || L.contains('/hls/');
  }

  bool _isVideo(String url) {
    final L = url.toLowerCase();
    return L.endsWith('.mp4') || L.endsWith('.webm') || L.endsWith('.mov');
  }

  bool _isImage(String url) {
    final L = url.toLowerCase();
    return L.endsWith('.jpg') || 
           L.endsWith('.jpeg') || 
           L.endsWith('.png') || 
           L.endsWith('.gif') || 
           L.endsWith('.webp');
  }

  String? _normalize(String? raw) {
    if (raw == null) return null;
    var u = raw.trim();
    if (u.isEmpty) return null;

    u = u
        .replaceAll('\\', '')
        .replaceAll('"', '')
        .replaceAll('[', '')
        .replaceAll(']', '')
        .trim();

    try {
      if (u.contains('%2F') || u.contains('%3A')) {
        u = Uri.decodeFull(u);
      }
    } catch (_) {}

    if (u.startsWith('//')) u = 'https:$u';
    if (!u.startsWith('http')) return null;

    return u;
  }

  // ========================= Warmup =========================

  static const int _warmupDedupeSeconds = 60;
  final Map<String, DateTime> _recentWarmups = {};

  String? _extractVKey(String url) {
    try {
      final u = Uri.parse(url);
      final idx = u.pathSegments.indexOf('v');
      if (idx >= 0 && idx + 1 < u.pathSegments.length) {
        return u.pathSegments.sublist(idx + 1).join('/');
      }
    } catch (_) {}
    return null;
  }

  Future<void> _maybeWarmup(String url, {int secs = 8, int bps = 120000}) async {
    if (kIsWeb) return; // ✅ الويب لا يحتاج warmup
    
    final key = _extractVKey(url);
    if (key == null) return;

    final now = DateTime.now();
    final last = _recentWarmups[key];
    if (last != null && now.difference(last).inSeconds < _warmupDedupeSeconds) {
      return;
    }
    _recentWarmups[key] = now;

    try {
      final ep = Uri.parse('$_workerBase/warmup/${Uri.encodeComponent(key)}?secs=$secs&bps=$bps');
      await http.post(ep, headers: {'Accept': 'application/json'});
    } catch (_) {}
  }

  Future<void> warmupUrl(String url, {int seconds = 8, int bps = 120000}) async {
    if (kIsWeb) return; // ✅ الويب لا يحتاج warmup
    await _maybeWarmup(url, secs: seconds, bps: bps);
  }

  // ========================= استخراج الجودات =========================

  Map<String, String> _extractQualityMap(dynamic jsonOrString) {
    final out = <String, String>{};

    Map<String, dynamic>? map;

    if (jsonOrString is Map) {
      map = Map<String, dynamic>.from(jsonOrString);
    } else if (jsonOrString is String) {
      try {
        final decoded = jsonDecode(jsonOrString);
        if (decoded is Map) map = Map<String, dynamic>.from(decoded);
      } catch (_) {
        final n = _normalize(jsonOrString);
        if (n != null) out['480p'] = n;
      }
    }

    if (map != null) {
      void put(String key, dynamic v) {
        if (v == null) return;
        final url = _normalize(v.toString());
        if (url != null) out[key] = url;
      }

      put('240p', map['video_240p'] ?? map['240p']);
      put('360p', map['video_360p'] ?? map['360p']); // ✅ إضافة 360p
      put('480p', map['video_480p'] ?? map['480p']);
      put('720p', map['video_720p'] ?? map['720p']);
      put('thumb', map['video_thumb'] ?? map['thumbnail_url']);
      put('auto', map['video_auto'] ?? map['auto']);
    }

    return out;
  }

  // ✅ دالة لاختيار الجودة المناسبة مع مراعاة معلومات التنسيق - تم تعديلها
  String? _pickQuality(Map<String, String> m, {String? videoFormat, String? videoLevel, bool videoCompatible = true}) {
    // 1) إذا كان الفيديو غير متوافق، استخدم 240p مباشرة
    if (!videoCompatible) {
      if (m.containsKey('240p')) return m['240p'];
    }

    // 2) لو المستخدم اختار جودة يدوياً
    if (_preferred != 'auto' && m.containsKey(_preferred)) {
      return m[_preferred];
    }

    // 3) سرعة إنترنت منخفضة -> 360p (بدلاً من 240p)
    if (_lastKbps < 400 && m.containsKey('360p')) {
      return m['360p'];
    }
    if (_lastKbps < 400 && m.containsKey('240p')) {
      return m['240p'];
    }

    // 4) سرعة إنترنت متوسطة -> 480p
    if (_lastKbps < 800 && m.containsKey('480p')) {
      return m['480p'];
    }

    // 5) سرعة عالية -> 720p
    if (m.containsKey('720p')) return m['720p'];

    // 6) 480p إذا كان متاحاً
    if (m.containsKey('480p')) return m['480p'];

    // 7) 360p إذا كان متاحاً
    if (m.containsKey('360p')) return m['360p'];

    // 8) أقل جودة متاحة
    if (m.containsKey('240p')) return m['240p'];

    // fallback
    return m.values.isNotEmpty ? m.values.first : null;
  }

  // ========================= واجهات عامة =========================

  /// ✅ اختيار أفضل رابط من JSON مع مراعاة معلومات التنسيق - تم تعديلها
  Future<String?> bestVideoSourceFromJson(
    dynamic jsonOrString, {
    String? videoFormat,
    String? videoLevel,
    bool videoCompatible = true,
  }) async {
    final map = _extractQualityMap(jsonOrString);

    String? chosen = _pickQuality(map, 
      videoFormat: videoFormat,
      videoLevel: videoLevel,
      videoCompatible: videoCompatible,
    );
    if (chosen == null) return null;

    // ✅ تم إزالة التحويل التلقائي إلى 480p - نستخدم الجودة المختارة كما هي
    // إذا كان المستخدم اختار 240p، نستخدم 240p

    unawaited(_maybeWarmup(chosen));
    
    return await getVideoUrl(chosen);
  }

  Future<String?> bestVideoSource(String url) async {
    final u = _normalize(url);
    if (u == null) return null;

    // ✅ تم إزالة التحويل التلقائي إلى 480p - نستخدم الرابط كما هو
    String finalUrl = u;

    if (kIsWeb || _isHls(finalUrl)) return finalUrl;

    try {
      final info = await imagesCache.getFileFromCache(finalUrl);
      if (info != null && await info.file.exists()) {
        return info.file.uri.toString();
      }
    } catch (_) {}

    return finalUrl;
  }

  String? extractThumbnail(dynamic jsonOrString) {
    final m = _extractQualityMap(jsonOrString);
    return m['thumb'];
  }

  // ✅ الحصول على معلومات التنسيق من JSON
  Map<String, dynamic> extractFormatInfo(dynamic jsonOrString) {
    final info = <String, dynamic>{
      'format': 'h264_baseline',
      'level': '3.0',
      'compatible': true,
    };
    
    try {
      if (jsonOrString is Map) {
        info['format'] = jsonOrString['video_format'] ?? info['format'];
        info['level'] = jsonOrString['video_level'] ?? info['level'];
        info['compatible'] = jsonOrString['video_compatible'] ?? info['compatible'];
      } else if (jsonOrString is String) {
        final decoded = jsonDecode(jsonOrString);
        if (decoded is Map) {
          info['format'] = decoded['video_format'] ?? info['format'];
          info['level'] = decoded['video_level'] ?? info['level'];
          info['compatible'] = decoded['video_compatible'] ?? info['compatible'];
        }
      }
    } catch (_) {}
    
    return info;
  }

  // ========================= دوال نظام التخزين الكامل للأوفلاين =========================

  /// ✅ تنزيل وتخزين فيديو كامل للأوفلاين - تم تعديلها
  Future<void> prefetchVideo(String url) async {
    final u = _normalize(url);
    if (u == null) return;

    // ✅ تم إزالة التحويل التلقائي إلى 480p - نستخدم الرابط الأصلي
    String finalUrl = u;

    // 1) تنزيل للكاش المؤقت قصير المدى
    unawaited(_maybeWarmup(finalUrl));
    
    if (kIsWeb) {
      // ✅ للويب: استخدم SharedPreferences
      _memoryCache[finalUrl] = finalUrl;
      await _prefs?.setString('video_$finalUrl', finalUrl);
      print('📥 Web video cached: ${Uri.parse(finalUrl).pathSegments.last}');
      return;
    }

    try {
      await imagesCache.downloadFile(finalUrl);
    } catch (_) {}

    // 2) ✅ تنزيل وتخزين كامل للأوفلاين
    unawaited(OfflineCache.I.storeVideo(finalUrl));
    
    print('📥 Offline video storage started: ${Uri.parse(finalUrl).pathSegments.last}');
  }

  /// ✅ تنزيل وتخزين صورة كاملة للأوفلاين
  Future<void> prefetchImage(String url) async {
    final u = _normalize(url);
    if (u == null) return;

    // 1) تنزيل للكاش المؤقت قصير المدى
    try {
      await imagesCache.downloadFile(u);
    } catch (_) {}

    if (kIsWeb) {
      // ✅ للويب: استخدم SharedPreferences
      _memoryCache[u] = u;
      await _prefs?.setString('image_$u', u);
      print('📥 Web image cached: ${Uri.parse(u).pathSegments.last}');
      return;
    }

    // 2) ✅ تنزيل وتخزين كامل للأوفلاين
    if (_isImage(u)) {
      unawaited(OfflineCache.I.storeImage(u));
      print('📥 Offline image storage started: ${Uri.parse(u).pathSegments.last}');
    }
  }

  /// ✅ الحصول على رابط فيديو قابل للتشغيل مع أولوية التخزين المحلي - تم تعديلها
  Future<String?> getVideoUrl(String url) async {
    final u = _normalize(url);
    if (u == null) return null;

    // ✅ تم إزالة التحويل التلقائي إلى 480p - نستخدم الرابط الأصلي
    String finalUrl = u;
    
    // ✅ للويب: استخدم SharedPreferences
    if (kIsWeb) {
      if (_memoryCache.containsKey(finalUrl)) {
        return _memoryCache[finalUrl];
      }
      final cached = await _prefs?.getString('video_$finalUrl');
      if (cached != null) {
        _memoryCache[finalUrl] = cached;
        return cached;
      }
      return finalUrl;
    }
    
    // ✅ للموبايل: التحقق من التخزين الكامل للأوفلاين
    try {
      final localUrl = await OfflineCache.I.getLocalVideoUrl(finalUrl);
      if (localUrl != finalUrl && localUrl.startsWith('file://')) {
        print('📁 Using offline video: ${Uri.parse(finalUrl).pathSegments.last}');
        return localUrl;
      }
    } catch (_) {}

    // ✅ ثانياً: الكاش المؤقت قصير المدى
    try {
      final info = await imagesCache.getFileFromCache(finalUrl);
      if (info != null && await info.file.exists()) {
        return info.file.uri.toString();
      }
    } catch (_) {}

    // ✅ أخيراً: الرابط الأصلي
    return finalUrl;
  }

  /// ✅ توافق مع getPlayableUrl
  Future<String?> getPlayableUrl(String url) async {
    return await getVideoUrl(url);
  }

  /// ✅ دالة مساعدة - الحصول على أفضل جودة من URL معين
  Future<String?> resolveVideoUrl(String url) async {
    return await getVideoUrl(url);
  }

  /// ✅ الحصول على رابط صورة مع أولوية التخزين المحلي
  Future<String?> getImageUrl(String url) async {
    final u = _normalize(url);
    if (u == null) return null;
    
    // ✅ للويب: استخدم SharedPreferences
    if (kIsWeb) {
      if (_memoryCache.containsKey(u)) {
        return _memoryCache[u];
      }
      final cached = await _prefs?.getString('image_$u');
      if (cached != null) {
        _memoryCache[u] = cached;
        return cached;
      }
      return u;
    }
    
    // ✅ للموبايل: التحقق من التخزين الكامل للأوفلاين
    try {
      final localUrl = await OfflineCache.I.getLocalImageUrl(u);
      if (localUrl != u && localUrl.startsWith('file://')) {
        return localUrl;
      }
    } catch (_) {}

    // ✅ ثانياً: الكاش المؤقت قصير المدى
    try {
      final info = await imagesCache.getFileFromCache(u);
      if (info != null && await info.file.exists()) {
        return info.file.uri.toString();
      }
    } catch (_) {}

    // ✅ أخيراً: الرابط الأصلي
    return u;
  }

  /// ✅ التحقق إذا كان الفيديو مخزناً محلياً - تم تعديلها
  Future<bool> isVideoCached(String url) async {
    final u = _normalize(url);
    if (u == null) return false;

    // ✅ تم إزالة التحويل التلقائي إلى 480p - نستخدم الرابط الأصلي
    String finalUrl = u;
    
    // ✅ للويب
    if (kIsWeb) {
      return _memoryCache.containsKey(finalUrl) || 
             (await _prefs?.getString('video_$finalUrl') != null);
    }
    
    // ✅ للموبايل: التحقق من التخزين الكامل للأوفلاين
    try {
      if (await OfflineCache.I.isVideoCached(finalUrl)) {
        return true;
      }
    } catch (_) {}
    
    // ✅ التحقق من الكاش المؤقت قصير المدى
    try {
      final info = await imagesCache.getFileFromCache(finalUrl);
      return info != null && await info.file.exists();
    } catch (_) {
      return false;
    }
  }

  /// ✅ التحقق إذا كانت الصورة مخزنة محلياً
  Future<bool> isImageCached(String url) async {
    final u = _normalize(url);
    if (u == null) return false;
    
    // ✅ للويب
    if (kIsWeb) {
      return _memoryCache.containsKey(u) || 
             (await _prefs?.getString('image_$u') != null);
    }
    
    // ✅ للموبايل: التحقق من التخزين الكامل للأوفلاين
    try {
      if (await OfflineCache.I.isImageCached(u)) {
        return true;
      }
    } catch (_) {}
    
    // ✅ التحقق من الكاش المؤقت قصير المدى
    try {
      final info = await imagesCache.getFileFromCache(u);
      return info != null && await info.file.exists();
    } catch (_) {
      return false;
    }
  }

  // ========================= Prefetch متعددة =========================

  Future<void> prefetchAll({String? imageUrl, String? videoUrl}) async {
    final jobs = <Future>[];
    if (imageUrl != null) jobs.add(prefetchImage(imageUrl));
    if (videoUrl != null) jobs.add(prefetchVideo(videoUrl));
    await Future.wait(jobs);
  }

  // ========================= أدوات إدارة الكاش =========================

  Future<void> emptyCache() async {
    try {
      await imagesCache.emptyCache();
    } catch (_) {}
    
    // ✅ مسح ذاكرة الويب المؤقتة
    if (kIsWeb) {
      _memoryCache.clear();
      await _prefs?.clear();
    }
  }

  /// ✅ الحصول على حجم التخزين الكلي للميديا
  Future<int> getTotalMediaCacheSize() async {
    if (kIsWeb) {
      // ✅ للويب: حجم تقريبي
      return _memoryCache.length * 1024 * 1024; // تقريبي 1MB لكل عنصر
    }
    return await OfflineCache.I.getTotalMediaCacheSize();
  }

  /// ✅ مسح كل الميديا المخزنة (مؤقت وكامل)
  Future<void> clearAllMedia() async {
    try {
      await imagesCache.emptyCache();
      if (kIsWeb) {
        _memoryCache.clear();
        await _prefs?.clear();
      } else {
        await OfflineCache.I.clearAllMedia();
      }
      print('✅ All media cache cleared');
    } catch (e) {
      print('❌ Error clearing media cache: $e');
    }
  }

  /// ✅ إحصائيات التخزين
  Future<Map<String, dynamic>> getStorageStats() async {
    final totalSize = await getTotalMediaCacheSize();
    final sizeMB = totalSize / (1024 * 1024);
    
    return {
      'total_offline_size_bytes': totalSize,
      'total_offline_size_mb': sizeMB.toStringAsFixed(2),
      'offline_enabled': !kIsWeb, // ✅ الويب لا يدعم التخزين الكامل
      'platform': kIsWeb ? 'web' : (Platform.isAndroid ? 'android' : 'ios'),
      'system': kIsWeb ? 'web_storage' : 'full_offline_storage',
      'preferred_quality': _preferred, // ✅ الجودة المفضلة
    };
  }

  // ========================= ✅ دالة التهيئة =========================
  
  /// ✅ دالة التهيئة المطلوبة من main.dart
  Future<void> init() async {
    print('🚀 Initializing MediaCache...');
    
    try {
      if (kIsWeb) {
        // ✅ للويب: استخدم SharedPreferences
        _prefs = await SharedPreferences.getInstance();
        
        // ✅ استعادة الجودة المفضلة من SharedPreferences
        final savedQuality = _prefs!.getString('preferred_quality');
        if (savedQuality != null && ['auto', '240p', '360p', '480p', '720p'].contains(savedQuality)) {
          _preferred = savedQuality;
        }
        
        print('✅ SharedPreferences initialized for web');
      } else {
        // ✅ للموبايل: تأكد من وجود المجلدات
        try {
          final dir = await getApplicationDocumentsDirectory();
          print('✅ App documents directory: ${dir.path}');
        } catch (e) {
          print('⚠️ Could not get documents directory: $e');
        }
        
        // ✅ تهيئة OfflineCache
        await OfflineCache.I.init();
        
        // ✅ استعادة الجودة المفضلة من OfflineCache
        final savedQuality = await OfflineCache.I.getPreferredQuality();
        if (savedQuality != null && ['auto', '240p', '360p', '480p', '720p'].contains(savedQuality)) {
          _preferred = savedQuality;
        }
      }
      
      // ✅ ضبط الجودة الافتراضية على 'auto' بدلاً من '480p'
      if (_preferred == '480p') {
        _preferred = 'auto';
      }
      
      print('✅ MediaCache initialized successfully with preferred quality: $_preferred');
    } catch (e) {
      print('❌ Error initializing MediaCache: $e');
    }
  }
}