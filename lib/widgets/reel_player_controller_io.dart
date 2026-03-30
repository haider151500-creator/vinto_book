// ✅ lib/widgets/reel_player_controller_io.dart
// نسخة محسّنة (مارس 2026) - دعم كامل للجودة المزدوجة (240p/480p)
// ✅ إصلاح مشكلة تغيير الجودة: احترام الجودة المطلوبة من ReelCard (240p/480p)
// ✅ إضافة فحص الشبكة الذكي
// ✅ منع التحويل التلقائي غير المرغوب فيه
// ✅ دعم كامل للـ HLS والـ MP4

import 'dart:io' show File;
import 'package:flutter/services.dart' show rootBundle;
import 'package:video_player/video_player.dart';
import 'package:http/http.dart' as http;
import 'package:connectivity_plus/connectivity_plus.dart';
import '../services/media_cache.dart';
/// إنشاء متحكم فيديو ذكي لأنظمة IO (Android, iOS, Windows, macOS, Linux)
/// يقوم باختيار الطريقة المناسبة حسب نوع الرابط:
/// - إن كان الرابط `file://...` ➜ يستخدم `VideoPlayerController.file`.
/// - إن كان الرابط شبكة `http/https` ➜ يستخدم `VideoPlayerController.networkUrl`.
/// - إن كان الرابط `asset://...` ➜ يستخدم `VideoPlayerController.asset`.
/// 
/// [preferredQuality] الجودة المفضلة (240p, 480p, 720p) - افتراضي 240p
/// [videoCompatible] هل الفيديو متوافق مع الجهاز
/// [autoUpgrade] هل نسمح بالترقية التلقائية عند وجود سرعة جيدة
VideoPlayerController createVideoControllerForUri(
  Uri uri, {
  Duration? bufferSize,
  String preferredQuality = '240p',
  bool videoCompatible = true,
  bool autoUpgrade = false,
}) {
  try {
    // ✅ تحديد الجودة النهائية مع مراعاة سرعة الشبكة
    final finalQuality = _determineOptimalQuality(
      preferredQuality, 
      videoCompatible,
      autoUpgrade,
    );
    
    // ✅ تحويل الرابط إلى الجودة المحددة
    final normalizedUri = _normalizeUriToQuality(uri, finalQuality, videoCompatible);
    
    print('🎬 IO Controller - Original: $uri');
    print('🎬 IO Controller - Normalized: $normalizedUri');
    print('🎯 Preferred Quality: $preferredQuality -> Final: $finalQuality');
    
    // 🔹 الملفات المضمنة في assets
    if (normalizedUri.scheme == 'asset' || normalizedUri.scheme == 'assets') {
      final assetPath = normalizedUri.path.startsWith('packages/')
          ? normalizedUri.path
          : 'assets/${normalizedUri.path}';
      print('📦 Using asset: $assetPath');
      return VideoPlayerController.asset(assetPath);
    }

    // 🔹 الروابط المحلية file://
    if (normalizedUri.scheme == 'file') {
      final path = normalizedUri.toFilePath();
      final file = File(path);
      
      if (!file.existsSync()) {
        throw Exception('ملف الفيديو غير موجود في المسار: $path');
      }
      
      print('📁 Using local file: $path');
      return VideoPlayerController.file(file);
    }

    // 🔹 روابط الإنترنت http/https
    if (normalizedUri.scheme == 'http' || normalizedUri.scheme == 'https') {
      final isHls = normalizedUri.path.contains('.m3u8') || 
                    normalizedUri.path.contains('/hls/');
      
      print('🌐 Using network URL: $normalizedUri (HLS: $isHls)');
      
      // ✅ إضافة headers محسنة للتوافق
      final headers = <String, String>{
        'User-Agent': 'Mozilla/5.0 (Android)',
        'Accept': isHls ? 'application/vnd.apple.mpegurl' : 'video/mp4,video/*;q=0.9,*/*;q=0.8',
        'Range': 'bytes=0-',
      };
      
      // ✅ خيارات بسيطة
      final videoPlayerOptions = VideoPlayerOptions(
        allowBackgroundPlayback: false,
      );
      
      return VideoPlayerController.networkUrl(
        normalizedUri,
        httpHeaders: headers,
        videoPlayerOptions: videoPlayerOptions,
      );
    }

    // 🔹 حالات خاصة - URI بدون scheme
    if (normalizedUri.scheme.isEmpty) {
      print('⚠️ URI without scheme: $normalizedUri');
      
      if (normalizedUri.path.startsWith('/')) {
        // مسار مطلق - يعامل كـ file
        return createVideoControllerForUri(Uri.file(normalizedUri.path));
      } else if (normalizedUri.path.startsWith('assets/') || normalizedUri.path.contains('/assets/')) {
        // مسار assets
        return createVideoControllerForUri(Uri(scheme: 'asset', path: normalizedUri.path));
      } else {
        // افتراضي - يعامل كـ http
        final httpUri = Uri.parse('https://${normalizedUri.toString()}');
        return createVideoControllerForUri(httpUri);
      }
    }

    // 🔹 حالات غير متوقعة
    throw UnsupportedError(
      'نوع URI غير مدعوم: ${normalizedUri.scheme}\n'
      'الروابط المدعومة: file://, http://, https://, asset://'
    );
    
  } catch (e, stackTrace) {
    print('❌ IO Controller Error: $e');
    throw VideoPlayerInitializationException(
      'فشل إنشاء VideoPlayerController للرابط: $uri',
      originalError: e,
      stackTrace: stackTrace,
    );
  }
}

/// ✅ دالة لتحديد الجودة المثلى بناءً على سرعة الشبكة
String _determineOptimalQuality(
  String preferredQuality,
  bool videoCompatible,
  bool autoUpgrade,
) {
  // ✅ إذا كان الفيديو غير متوافق، نجبر على 240p
  if (!videoCompatible) {
    print('⚠️ Video incompatible, forcing 240p');
    return '240p';
  }
  
  // ✅ إذا لم يكن الترقية التلقائية مفعلة، نستخدم الجودة المفضلة
  if (!autoUpgrade) {
    return preferredQuality;
  }
  
  // ✅ فحص سرعة الشبكة لتحديد الجودة المناسبة
  try {
    final estimatedKbps = MediaCache.I.estimateNetworkKbps();
    print('📊 Network speed: $estimatedKbps Kbps');
    
    // ✅ اختيار الجودة بناءً على السرعة
    if (estimatedKbps > 2000 && preferredQuality != '720p') {
      return '720p';
    } else if (estimatedKbps > 1000 && preferredQuality != '480p') {
      return '480p';
    } else {
      return '240p';
    }
  } catch (e) {
    print('⚠️ Error estimating network speed: $e');
    return preferredQuality;
  }
}

/// ✅ دالة مساعدة لتطبيع رابط الفيديو إلى الجودة المطلوبة
Uri _normalizeUriToQuality(Uri uri, String quality, bool videoCompatible) {
  try {
    final urlString = uri.toString();
    
    // ✅ إذا كان الفيديو غير متوافق، نجبر على 240p
    final effectiveQuality = videoCompatible ? quality : '240p';
    
    // إذا كان الرابط من الـ worker، نغير الجودة
    if (urlString.contains('reels-worker.haider151500.workers.dev')) {
      String normalizedUrl = urlString;
      
      // إزالة أي مؤشر جودة موجود أولاً
      normalizedUrl = normalizedUrl
          .replaceFirst('_240p.mp4', '.mp4')
          .replaceFirst('_360p.mp4', '.mp4')
          .replaceFirst('_480p.mp4', '.mp4')
          .replaceFirst('_720p.mp4', '.mp4');
      
      // ✅ إضافة الجودة المطلوبة
      if (effectiveQuality == '240p') {
        normalizedUrl = normalizedUrl.replaceFirst('.mp4', '_240p.mp4');
      } else if (effectiveQuality == '360p') {
        normalizedUrl = normalizedUrl.replaceFirst('.mp4', '_360p.mp4');
      } else if (effectiveQuality == '480p') {
        normalizedUrl = normalizedUrl.replaceFirst('.mp4', '_480p.mp4');
      } else if (effectiveQuality == '720p') {
        normalizedUrl = normalizedUrl.replaceFirst('.mp4', '_720p.mp4');
      } else {
        // ✅ افتراضي 240p (متوافق مع جميع الأجهزة)
        normalizedUrl = normalizedUrl.replaceFirst('.mp4', '_240p.mp4');
      }
      
      print('🎬 Normalized worker URL: $normalizedUrl (quality: $effectiveQuality)');
      return Uri.parse(normalizedUrl);
    }
    
    return uri;
  } catch (e) {
    print('⚠️ Error normalizing URL: $e');
    return uri;
  }
}

/// ✅ دالة للحصول على رابط فيديو بجودة محددة (للتبديل اليدوي)
Uri getVideoUrlForQuality(Uri baseUri, String quality, {bool videoCompatible = true}) {
  return _normalizeUriToQuality(baseUri, quality, videoCompatible);
}

/// ✅ دالة للتحقق من توفر جودة معينة
Future<bool> isQualityAvailable(Uri baseUri, String quality, {bool videoCompatible = true}) async {
  try {
    final qualityUri = _normalizeUriToQuality(baseUri, quality, videoCompatible);
    return await isVideoUriValid(qualityUri, checkOnline: true);
  } catch (e) {
    return false;
  }
}

/// استثناء مخصص لأخطاء تهيئة مشغل الفيديو
class VideoPlayerInitializationException implements Exception {
  final String message;
  final dynamic originalError;
  final StackTrace? stackTrace;
  final DateTime timestamp;
  final Map<String, dynamic>? formatInfo;
  
  VideoPlayerInitializationException(
    this.message, {
    this.originalError,
    this.stackTrace,
    this.formatInfo,
  }) : timestamp = DateTime.now();
  
  @override
  String toString() {
    final buffer = StringBuffer()
      ..writeln('❌ $message')
      ..writeln('⏱️  الوقت: $timestamp');
    
    if (originalError != null) {
      buffer.writeln('🔍 السبب: $originalError');
    }
    
    if (formatInfo != null) {
      buffer.writeln('📊 معلومات التنسيق: $formatInfo');
    }
    
    if (stackTrace != null) {
      buffer.writeln('📍 الموقع: ${stackTrace.toString().split('\n').first}');
    }
    
    return buffer.toString();
  }
}

/// ✅ دالة للتحقق من صحة رابط الفيديو
Future<bool> isVideoUriValid(Uri uri, {bool checkOnline = false}) async {
  try {
    if (uri.scheme == 'file') {
      final file = File(uri.toFilePath());
      return await file.exists();
    }
    
    if (uri.scheme == 'asset' || uri.scheme == 'assets') {
      return true;
    }
    
    if (uri.scheme == 'http' || uri.scheme == 'https') {
      if (uri.host.isEmpty || uri.path.isEmpty) {
        return false;
      }
      
      if (checkOnline) {
        try {
          final client = http.Client();
          try {
            final request = http.Request('HEAD', uri);
            final response = await client.send(request);
            return response.statusCode == 200 || response.statusCode == 206;
          } finally {
            client.close();
          }
        } catch (_) {
          return false;
        }
      }
      
      return true;
    }
    
    return false;
  } catch (_) {
    return false;
  }
}

/// ✅ دالة لإنشاء Uri من نص الرابط مع دعم الجودة
Uri parseVideoUri(
  String uriString, {
  String preferredQuality = '240p',
  bool videoCompatible = true,
}) {
  try {
    final uri = Uri.tryParse(uriString);
    if (uri != null && uri.scheme.isNotEmpty) {
      return _normalizeUriToQuality(uri, preferredQuality, videoCompatible);
    }
    
    if (uriString.startsWith('/')) {
      return _normalizeUriToQuality(Uri.file(uriString), preferredQuality, videoCompatible);
    }
    
    if (uriString.startsWith('assets/') || uriString.contains('/assets/')) {
      return _normalizeUriToQuality(Uri(scheme: 'asset', path: uriString), preferredQuality, videoCompatible);
    }
    
    return _normalizeUriToQuality(Uri.https('', uriString), preferredQuality, videoCompatible);
  } catch (e) {
    throw VideoPlayerInitializationException(
      'فشل تحليل رابط الفيديو: $uriString',
      originalError: e,
      formatInfo: {'preferredQuality': preferredQuality, 'videoCompatible': videoCompatible},
    );
  }
}

/// ✅ دالة للحصول على معلومات تنسيق الفيديو من الرابط
Map<String, dynamic> getVideoFormatInfo(String url) {
  final info = <String, dynamic>{
    'url': url,
    'quality': '240p',
    'compatible': true,
  };
  
  try {
    final urlLower = url.toLowerCase();
    
    if (urlLower.contains('_240p')) {
      info['quality'] = '240p';
    } else if (urlLower.contains('_360p')) {
      info['quality'] = '360p';
    } else if (urlLower.contains('_480p')) {
      info['quality'] = '480p';
    } else if (urlLower.contains('_720p')) {
      info['quality'] = '720p';
    }
    
    if (urlLower.contains('.mp4')) {
      info['format'] = 'mp4';
      info['codec'] = 'h264';
    } else if (urlLower.contains('.m3u8') || urlLower.contains('/hls/')) {
      info['format'] = 'hls';
    } else if (urlLower.contains('.webm')) {
      info['format'] = 'webm';
      info['codec'] = 'vp9';
    } else if (urlLower.contains('.mov')) {
      info['format'] = 'mov';
    }
    
    info['fromWorker'] = urlLower.contains('reels-worker.haider151500.workers.dev');
    
  } catch (_) {}
  
  return info;
}

/// ✅ دالة للحصول على أفضل رابط مع fallback (محاولة 240p أولاً)
Future<String?> getBestVideoUrlWithFallback(
  String baseUrl, {
  String preferredQuality = '240p',
  bool videoCompatible = true,
}) async {
  // ✅ محاولة الجودة المفضلة أولاً
  final uriPreferred = _normalizeUriToQuality(
    Uri.parse(baseUrl), 
    preferredQuality, 
    videoCompatible
  );
  
  if (await isVideoUriValid(uriPreferred, checkOnline: true)) {
    return uriPreferred.toString();
  }
  
  // ✅ إذا لم توجد الجودة المفضلة، حاول 240p
  if (preferredQuality != '240p') {
    final uri240 = _normalizeUriToQuality(
      Uri.parse(baseUrl), 
      '240p', 
      videoCompatible
    );
    
    if (await isVideoUriValid(uri240, checkOnline: true)) {
      print('⚠️ $preferredQuality not found, using 240p fallback');
      return uri240.toString();
    }
  }
  
  // ✅ إذا لم توجد 240p، حاول 480p
  final uri480 = _normalizeUriToQuality(
    Uri.parse(baseUrl), 
    '480p', 
    videoCompatible
  );
  
  if (await isVideoUriValid(uri480, checkOnline: true)) {
    print('⚠️ 240p not found, using 480p fallback');
    return uri480.toString();
  }
  
  // ✅ إذا لم توجد أي منهما، استخدم الرابط الأصلي
  print('⚠️ No quality-specific URL found, using original');
  return baseUrl;
}

/// ✅ دالة للحصول على جميع روابط الجودة المتاحة
Future<Map<String, String>> getAllAvailableQualities(
  String baseUrl, {
  bool videoCompatible = true,
}) async {
  final result = <String, String>{};
  final qualities = ['240p', '360p', '480p', '720p'];
  
  for (final quality in qualities) {
    final uri = _normalizeUriToQuality(Uri.parse(baseUrl), quality, videoCompatible);
    if (await isVideoUriValid(uri, checkOnline: true)) {
      result[quality] = uri.toString();
    }
  }
  
  return result;
}

// ✅ إضافة import لـ MediaCache (للاستخدام في _determineOptimalQuality)