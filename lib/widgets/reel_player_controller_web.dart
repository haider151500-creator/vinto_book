// ✅ lib/widgets/reel_player_controller_web.dart
// النسخة النهائية — مارس 2026 (v2.0)
// ✅ إصلاح مشكلة الجودة: احترام الجودة المطلوبة من ReelCard (240p/480p)
// ✅ إضافة فحص الشبكة الذكي للويب
// ✅ دعم التبديل بين الجودات بسلاسة
// ✅ تحسين معالجة HLS و MP4

import 'package:video_player/video_player.dart';
import 'package:http/http.dart' as http;
import 'package:connectivity_plus/connectivity_plus.dart';
import '../services/media_cache.dart';

/// إنشاء متحكم فيديو ذكي للويب مع دعم الجودة المزدوجة (240p/480p)
/// [rawUrl] الرابط الأصلي للفيديو
/// [preferredQuality] الجودة المفضلة (240p, 480p, 720p) - افتراضي 240p
/// [videoCompatible] هل الفيديو متوافق مع الجهاز
/// [autoUpgrade] هل نسمح بالترقية التلقائية عند وجود سرعة جيدة
Future<VideoPlayerController> createVideoControllerSmart(
  String rawUrl, {
  String preferredQuality = '240p',
  bool videoCompatible = true,
  String? videoFormat,
  String? videoLevel,
  bool autoUpgrade = false,
}) async {
  
  print('🎬 Web Controller - Creating for: $rawUrl');
  print('📊 Format: $videoFormat, Level: $videoLevel, Compatible: $videoCompatible');
  print('🎯 Preferred Quality: $preferredQuality');
  print('⚡ Auto Upgrade: $autoUpgrade');
  
  try {
    // ✅ تحديد الجودة النهائية مع مراعاة سرعة الشبكة
    final finalQuality = await _determineOptimalQuality(
      preferredQuality, 
      videoCompatible,
      autoUpgrade,
    );
    
    // ✅ محاولة أولى: الجودة المحددة
    String? videoUrl = await _tryGetVideoUrl(rawUrl, finalQuality);
    
    // ✅ إذا فشلت الجودة المحددة، جرب 240p كبديل
    if (videoUrl == null && finalQuality != '240p') {
      print('⚠️ $finalQuality not found, trying 240p fallback...');
      videoUrl = await _tryGetVideoUrl(rawUrl, '240p');
    }
    
    // ✅ إذا فشلت 240p، جرب 360p
    if (videoUrl == null) {
      print('⚠️ 240p not found, trying 360p fallback...');
      videoUrl = await _tryGetVideoUrl(rawUrl, '360p');
    }
    
    // ✅ إذا فشلت 480p، جرب 720p
    if (videoUrl == null && finalQuality == '480p') {
      print('⚠️ 480p not found, trying 720p fallback...');
      videoUrl = await _tryGetVideoUrl(rawUrl, '720p');
    }
    
    // ✅ إذا فشلت كل المحاولات، استخدم الرابط الأصلي كما هو
    if (videoUrl == null) {
      print('⚠️ No quality-specific URL found, using original');
      videoUrl = rawUrl;
    }

    final uri = Uri.parse(videoUrl);
    final url = uri.toString();

    print('🎬 Final video URL: $url (Quality: $finalQuality)');

    // ✅ كشف نوع الرابط
    final isHls = url.contains('.m3u8') || 
                  url.contains('/manifest/video.m3u8') ||
                  url.contains('/hls/');

    // ✅ إضافة headers محسنة للويب
    final headers = <String, String>{
      'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36',
      'Accept': 'video/mp4,video/*;q=0.9,*/*;q=0.8',
      'Accept-Language': 'ar,en-US;q=0.9,en;q=0.8',
      'Range': 'bytes=0-',
    };

    // ✅ معالجة HLS
    if (isHls) {
      try {
        return VideoPlayerController.networkUrl(
          uri,
          httpHeaders: headers,
        );
      } catch (hlsError) {
        print('⚠️ HLS failed, trying MP4 fallback: $hlsError');
        final mp4Url = _tryGetMp4Fallback(url);
        if (mp4Url != null) {
          return VideoPlayerController.networkUrl(
            Uri.parse(mp4Url),
            httpHeaders: headers,
          );
        }
        rethrow;
      }
    }

    // ✅ معالجة MP4
    try {
      return VideoPlayerController.networkUrl(
        uri,
        httpHeaders: headers,
      );
    } catch (mp4Error) {
      print('⚠️ MP4 failed: $mp4Error');
      // محاولة بدون headers
      return VideoPlayerController.networkUrl(uri);
    }
    
  } catch (e) {
    print('❌ Web Controller - Final error: $e');
    throw Exception('فشل إنشاء VideoPlayerController للويب: $e');
  }
}

/// ✅ دالة لتحديد الجودة المثلى بناءً على سرعة الشبكة
Future<String> _determineOptimalQuality(
  String preferredQuality,
  bool videoCompatible,
  bool autoUpgrade,
) async {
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

/// ✅ دالة مساعدة لمحاولة الحصول على رابط فيديو بجودة معينة
Future<String?> _tryGetVideoUrl(String rawUrl, String quality) async {
  try {
    // تطبيع الرابط إلى الجودة المطلوبة
    final normalizedUrl = _normalizeUrlToQuality(rawUrl, quality);
    print('🔄 Trying $quality: $normalizedUrl');
    
    // استخدام MediaCache للحصول على أفضل رابط
    String? videoUrl = await MediaCache.I.bestVideoSource(normalizedUrl);
    if (videoUrl == null || videoUrl.trim().isEmpty) {
      return null;
    }

    // ✅ للويب، نحاول التحقق من وجود الفيديو (اختياري)
    try {
      final uri = Uri.parse(videoUrl);
      final client = http.Client();
      try {
        final request = http.Request('HEAD', uri);
        final response = await client.send(request);
        if (response.statusCode == 200 || response.statusCode == 206) {
          print('✅ $quality exists: $videoUrl');
          return videoUrl;
        } else {
          print('❌ $quality returned ${response.statusCode}');
          return null;
        }
      } finally {
        client.close();
      }
    } catch (e) {
      // إذا فشل التحقق (مشكلة CORS مثلاً)، نفترض أن الرابط صحيح
      print('⚠️ Could not verify $quality, assuming it exists (CORS or network issue)');
      return videoUrl;
    }
  } catch (e) {
    print('⚠️ Error trying $quality: $e');
    return null;
  }
}

/// ✅ دالة مساعدة لتطبيع رابط الفيديو إلى الجودة المطلوبة
String _normalizeUrlToQuality(String url, String quality) {
  try {
    // ✅ إذا كان الرابط من الـ worker
    if (url.contains('reels-worker.haider151500.workers.dev')) {
      String normalizedUrl = url;
      
      // إزالة أي مؤشر جودة موجود أولاً
      normalizedUrl = normalizedUrl
          .replaceFirst('_240p.mp4', '.mp4')
          .replaceFirst('_360p.mp4', '.mp4')
          .replaceFirst('_480p.mp4', '.mp4')
          .replaceFirst('_720p.mp4', '.mp4')
          .replaceFirst('_1080p.mp4', '.mp4');
      
      // ✅ إضافة الجودة المطلوبة
      if (quality == '240p') {
        normalizedUrl = normalizedUrl.replaceFirst('.mp4', '_240p.mp4');
      } else if (quality == '360p') {
        normalizedUrl = normalizedUrl.replaceFirst('.mp4', '_360p.mp4');
      } else if (quality == '480p') {
        normalizedUrl = normalizedUrl.replaceFirst('.mp4', '_480p.mp4');
      } else if (quality == '720p') {
        normalizedUrl = normalizedUrl.replaceFirst('.mp4', '_720p.mp4');
      } else {
        // افتراضي 240p
        normalizedUrl = normalizedUrl.replaceFirst('.mp4', '_240p.mp4');
      }
      
      print('🎬 Normalized URL: $normalizedUrl (quality: $quality)');
      return normalizedUrl;
    }
    
    // ✅ إذا كان الرابط من Cloudflare Stream أو غيره
    if (url.contains('videodelivery.net') || url.contains('cloudflarestream.com')) {
      // يمكن إضافة معالجة خاصة هنا إذا لزم الأمر
      return url;
    }
    
    return url;
  } catch (e) {
    print('⚠️ Error normalizing URL: $e');
    return url;
  }
}

/// ✅ محاولة الحصول على رابط MP4 كبديل إذا فشل HLS
String? _tryGetMp4Fallback(String hlsUrl) {
  try {
    if (hlsUrl.contains('.m3u8')) {
      return hlsUrl.replaceFirst('.m3u8', '.mp4');
    }
    if (hlsUrl.contains('/manifest/video.m3u8')) {
      return hlsUrl.replaceFirst('/manifest/video.m3u8', '.mp4');
    }
    if (hlsUrl.contains('/hls/')) {
      return hlsUrl.replaceFirst('/hls/', '/mp4/').replaceFirst('.m3u8', '.mp4');
    }
  } catch (_) {}
  return null;
}

/// ✅ دالة للحصول على رابط فيديو بجودة محددة (للتبديل اليدوي)
Future<String?> getVideoUrlForQuality(String rawUrl, String quality) async {
  try {
    final normalizedUrl = _normalizeUrlToQuality(rawUrl, quality);
    return await MediaCache.I.bestVideoSource(normalizedUrl);
  } catch (e) {
    print('⚠️ Error getting video URL for quality $quality: $e');
    return null;
  }
}

/// ✅ دالة للتحقق من توفر جودة معينة
Future<bool> isQualityAvailable(String rawUrl, String quality) async {
  try {
    final videoUrl = await _tryGetVideoUrl(rawUrl, quality);
    return videoUrl != null;
  } catch (e) {
    return false;
  }
}

/// ✅ دالة للحصول على جميع روابط الجودة المتاحة
Future<Map<String, String>> getAllAvailableQualities(String rawUrl) async {
  final result = <String, String>{};
  final qualities = ['240p', '360p', '480p', '720p'];
  
  for (final quality in qualities) {
    final videoUrl = await _tryGetVideoUrl(rawUrl, quality);
    if (videoUrl != null) {
      result[quality] = videoUrl;
    }
  }
  
  return result;
}

/// ✅ دالة لإنشاء متحكم مع محاولات متعددة
Future<VideoPlayerController> createVideoControllerWithRetry(
  String rawUrl, {
  int maxRetries = 2,
  String preferredQuality = '240p',
  bool videoCompatible = true,
  bool autoUpgrade = false,
}) async {
  int attempts = 0;
  List<String> errors = [];
  
  while (attempts <= maxRetries) {
    try {
      attempts++;
      print('🎬 Web Controller - Attempt $attempts/$maxRetries');
      
      return await createVideoControllerSmart(
        rawUrl,
        preferredQuality: preferredQuality,
        videoCompatible: videoCompatible,
        autoUpgrade: autoUpgrade,
      );
      
    } catch (e) {
      errors.add('Attempt $attempts: $e');
      print('❌ Attempt $attempts failed: $e');
      
      if (attempts <= maxRetries) {
        await Future.delayed(Duration(seconds: attempts));
      }
    }
  }
  
  throw Exception('فشل إنشاء VideoPlayerController بعد $maxRetries محاولات\n' + errors.join('\n'));
}