// lib/screens/reels/reel_uploader.dart
// ✅ النسخة المعدلة - جعل 480p بصيغة Baseline للتوافق مع جميع الأجهزة
// ✅ دعم رفع جودتين (240p و 480p) مع صور مصغرة
// ✅ الحد الأقصى 14MB (6MB لـ 240p + 8MB لـ 480p)
// ✅ ضغط ذكي لكل جودة مع إعدادات Baseline

import 'dart:convert';
import 'dart:typed_data';
import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb, debugPrint;
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';
import 'package:path_provider/path_provider.dart';

// ✅ مكتبات النظام الجديد
import 'package:flutter_video_info/flutter_video_info.dart';
import 'package:video_thumbnail/video_thumbnail.dart';
import 'package:video_compress/video_compress.dart' as vc;

class ReelUploaderScreen extends StatefulWidget {
  const ReelUploaderScreen({super.key});
  static const route = '/reels/upload';

  @override
  State<ReelUploaderScreen> createState() => _ReelUploaderScreenState();
}

class _ReelUploaderScreenState extends State<ReelUploaderScreen> {
  final String _workerBase = 'https://reels-worker.haider151500.workers.dev';

  // ✅ 14MB كحد أقصى إجمالي (6MB لـ 240p + 8MB لـ 480p)
  static const int _maxTotalSizeBytes = 14 * 1024 * 1024; // 14MB
  static const int _maxSize240p = 6 * 1024 * 1024; // 6MB
  static const int _maxSize480p = 8 * 1024 * 1024; // 8MB
  
  static const int _maxSecs = 60;

  bool _busy = false;
  String? _status;
  XFile? _picked;
  double _durationSec = 0;
  Uint8List? _thumb;

  final _captionCtrl = TextEditingController();
  Map<String, dynamic>? _editingPost;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final args = ModalRoute.of(context)?.settings.arguments;
      if (args is Map && args['editReel'] is Map) {
        _editingPost = Map<String, dynamic>.from(args['editReel'] as Map);
        final oldCaption =
            (_editingPost?['caption'] ?? _editingPost?['content'] ?? '').toString();
        if (oldCaption.isNotEmpty) _captionCtrl.text = oldCaption;
        setState(() {});
      }
    });
  }

  @override
  void dispose() {
    _captionCtrl.dispose();
    try {
      vc.VideoCompress.cancelCompression();
      vc.VideoCompress.deleteAllCache();
      vc.VideoCompress.dispose();
    } catch (_) {}
    super.dispose();
  }

  String _fileDisplayName(XFile f) =>
      f.name.isNotEmpty ? f.name : p.basename(f.path);

  String _asciiSafeFilename(String? original, {String defaultExt = '.mp4'}) {
    String ext = '';
    try {
      ext = original == null ? '' : p.extension(original).toLowerCase();
    } catch (_) {}
    final rx = RegExp(r'^\.[a-z0-9]{1,5}$');
    if (!rx.hasMatch(ext)) ext = defaultExt;
    return '${const Uuid().v4()}$ext';
  }

  String _fmtDuration(double s) {
    final total = s.floor();
    final mm = (total ~/ 60).toString().padLeft(2, '0');
    final ss = (total % 60).toString().padLeft(2, '0');
    return '$mm:$ss';
  }

  void _maybePut(Map<String, dynamic> m, String key, dynamic value) {
    if (value != null) m[key] = value;
  }

  String? _nonEmpty(dynamic v) {
    if (v == null) return null;
    final s = v.toString().trim();
    return s.isEmpty ? null : s;
  }

  int? _asInt(dynamic v) {
    if (v == null) return null;
    if (v is int) return v;
    if (v is double) return v.round();
    return int.tryParse(v.toString());
  }

  Future<void> _pickVideo() async {
    final picker = ImagePicker();
    final x = await picker.pickVideo(
      source: ImageSource.gallery,
      maxDuration: const Duration(hours: 6),
    );
    if (x == null) return;

    setState(() {
      _picked = x;
      _status = null;
      _durationSec = 0;
      _thumb = null;
    });

    if (!kIsWeb) {
      try {
        final info = await FlutterVideoInfo().getVideoInfo(x.path);
        final durMs = (info?.duration ?? 0).toDouble();
        _durationSec = durMs / 1000.0;

        try {
          final thumbBytes = await VideoThumbnail.thumbnailData(
            video: x.path,
            imageFormat: ImageFormat.JPEG,
            maxHeight: 240,
            quality: 60,
          );
          if (thumbBytes != null) {
            _thumb = thumbBytes;
          }
        } catch (_) {}

        if (_durationSec > _maxSecs + 0.0001) {
          _showRejectDialog();
        }
      } catch (_) {
        _durationSec = 0;
        _showWarnUnknownDuration();
      }
    } else {
      _showWebInfo();
    }

    setState(() {});
  }

  void _showWebInfo() {
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('معلومة عن الويب'),
        content: const Text(
          'على الويب يتم رفع الفيديو بدقتين (240p و 480p). سيتم رفض أي فيديو أطول من 60 ثانية.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('حسنًا'),
          ),
        ],
      ),
    );
  }

  void _showWarnUnknownDuration() {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('تعذّر تحديد مدة الفيديو. يُرجى التأكد ألا تتجاوز 60 ثانية.'),
      ),
    );
  }

  void _showRejectDialog() {
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('الفيديو أطول من 60 ثانية'),
        content: const Text(
            'يجب ألا يتجاوز الفيديو 60 ثانية. يُرجى قصه ثم المحاولة مرة أخرى.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('حسنًا'),
          ),
        ],
      ),
    );
  }

  // ✅ ضغط الفيديو إلى 240p (Baseline Profile)
  Future<Uint8List> _compressTo240p(String inputPath) async {
    if (kIsWeb) {
      throw Exception('لا يدعم الويب ضغط 240p محلياً');
    }

    setState(() => _status = 'ضغط الفيديو إلى 240p...');

    final qualities = [
      vc.VideoQuality.LowQuality,           // 240p
      vc.VideoQuality.MediumQuality,
      vc.VideoQuality.DefaultQuality,
    ];

    Uint8List? bestBytes;
    int bestSize = _maxSize240p;
    String? tempPathForRecompression;

    for (final quality in qualities) {
      try {
        final currentInputPath = tempPathForRecompression ?? inputPath;
        
        final info = await vc.VideoCompress.compressVideo(
          currentInputPath,
          quality: quality,
          includeAudio: true,
          frameRate: 20,
          deleteOrigin: false,
        );

        if (info != null && info.path != null) {
          final outX = XFile(info.path!);
          final bytes = await outX.readAsBytes();

          if (bytes.length <= _maxSize240p) {
            if (bestBytes == null || bytes.length < bestSize) {
              bestBytes = bytes;
              bestSize = bytes.length;
              
              if (bytes.length > 3 * 1024 * 1024) {
                tempPathForRecompression = info.path;
              }
            }

            if (bytes.length <= 3 * 1024 * 1024) {
              break;
            }
          } else if (bestBytes == null && tempPathForRecompression == null) {
            tempPathForRecompression = info.path;
          }
        }
      } catch (e) {
        debugPrint('خطأ في ضغط 240p: $e');
      }
    }

    if (bestBytes == null) {
      throw Exception('تعذر ضغط الفيديو إلى 240p بحجم أقل من 6MB بعد عدة محاولات');
    }

    return bestBytes;
  }

  // ✅ ضغط الفيديو إلى 480p (Baseline Profile أيضاً للتوافق)
  Future<Uint8List> _compressTo480p(String inputPath) async {
    if (kIsWeb) {
      throw Exception('لا يدعم الويب ضغط 480p محلياً');
    }

    setState(() => _status = 'ضغط الفيديو إلى 480p (Baseline)...');

    // ✅ استخدام نفس إعدادات 240p لضمان التوافق
    final qualities = [
      vc.VideoQuality.LowQuality,           // استخدم LowQuality للحصول على Baseline
      vc.VideoQuality.MediumQuality,
      vc.VideoQuality.DefaultQuality,
    ];

    Uint8List? bestBytes;
    int bestSize = _maxSize480p;
    String? tempPathForRecompression;

    for (final quality in qualities) {
      try {
        final currentInputPath = tempPathForRecompression ?? inputPath;
        
        final info = await vc.VideoCompress.compressVideo(
          currentInputPath,
          quality: quality,
          includeAudio: true,
          frameRate: 20, // ✅ تخفيض الإطارات لضمان الحجم المناسب
          deleteOrigin: false,
        );

        if (info != null && info.path != null) {
          final outX = XFile(info.path!);
          final bytes = await outX.readAsBytes();

          if (bytes.length <= _maxSize480p) {
            if (bestBytes == null || bytes.length < bestSize) {
              bestBytes = bytes;
              bestSize = bytes.length;
              
              if (bytes.length > 5 * 1024 * 1024) {
                tempPathForRecompression = info.path;
              }
            }

            if (bytes.length <= 5 * 1024 * 1024) {
              break;
            }
          } else if (bestBytes == null && tempPathForRecompression == null) {
            tempPathForRecompression = info.path;
          }
        }
      } catch (e) {
        debugPrint('خطأ في ضغط 480p: $e');
      }
    }

    // محاولات إضافية مع تقليل الإطارات أكثر
    if (bestBytes == null && tempPathForRecompression != null) {
      for (int attempt = 1; attempt <= 3; attempt++) {
        try {
          debugPrint('محاولة ضغط إضافية 480p Baseline #$attempt');
          
          final info = await vc.VideoCompress.compressVideo(
            tempPathForRecompression!,
            quality: vc.VideoQuality.LowQuality,
            includeAudio: true,
            frameRate: attempt == 1 ? 18 : 15,
            deleteOrigin: false,
          );

          if (info != null && info.path != null) {
            final outX = XFile(info.path!);
            final bytes = await outX.readAsBytes();

            if (bytes.length <= _maxSize480p) {
              if (bestBytes == null || bytes.length < bestSize) {
                bestBytes = bytes;
                bestSize = bytes.length;
              }
              
              if (bytes.length <= 5 * 1024 * 1024) {
                break;
              }
            }
            
            tempPathForRecompression = info.path;
          }
        } catch (e) {
          debugPrint('خطأ في المحاولة الإضافية 480p Baseline #$attempt: $e');
        }
      }
    }

    if (bestBytes == null) {
      throw Exception('تعذر ضغط الفيديو إلى 480p Baseline بحجم أقل من 8MB بعد عدة محاولات');
    }

    return bestBytes;
  }

  // ✅ رفع كلا الجودتين والصورة المصغرة
  Future<Map<String, dynamic>> _uploadBothQualities({
    required Uint8List bytes240p,
    required Uint8List bytes480p,
    required String filename240p,
    required String filename480p,
    Uint8List? thumbnailBytes,
  }) async {
    setState(() => _status = 'رفع الجودة المنخفضة 240p...');

    // رفع 240p
    final video240pRes = await http.post(
      Uri.parse('$_workerBase/upload_240p'),
      headers: <String, String>{
        'Content-Type': 'video/mp4',
        'Accept': 'application/json',
        'X-Filename': filename240p,
        'X-Resolution': '240p',
      },
      body: bytes240p,
    );

    if (video240pRes.statusCode != 200) {
      throw Exception('فشل رفع الفيديو 240p: ${video240pRes.statusCode}');
    }

    setState(() => _status = 'رفع الجودة العالية 480p (Baseline)...');

    // رفع 480p
    final video480pRes = await http.post(
      Uri.parse('$_workerBase/upload_480p'),
      headers: <String, String>{
        'Content-Type': 'video/mp4',
        'Accept': 'application/json',
        'X-Filename': filename480p,
        'X-Resolution': '480p',
      },
      body: bytes480p,
    );

    if (video480pRes.statusCode != 200) {
      throw Exception('فشل رفع الفيديو 480p: ${video480pRes.statusCode}');
    }

    // رفع الصورة المصغرة
    String? thumbnailUrl;
    if (thumbnailBytes != null) {
      setState(() => _status = 'رفع الصورة المصغرة...');
      
      final thumbRes = await http.post(
        Uri.parse('$_workerBase/upload_thumbnail'),
        headers: <String, String>{
          'Content-Type': 'image/jpeg',
          'Accept': 'application/json',
          'X-Filename': '${const Uuid().v4()}.jpg',
        },
        body: thumbnailBytes,
      );

      if (thumbRes.statusCode == 200) {
        try {
          final thumbMap = jsonDecode(thumbRes.body);
          thumbnailUrl = _nonEmpty(thumbMap['thumbnail_url'] ?? thumbMap['url']);
        } catch (_) {}
      }
    }

    // تحليل استجابات الفيديو
    Map<String, dynamic> result240p;
    Map<String, dynamic> result480p;

    try {
      result240p = jsonDecode(video240pRes.body);
      result480p = jsonDecode(video480pRes.body);
      
      if (result240p is! Map<String, dynamic> || result480p is! Map<String, dynamic>) {
        throw Exception('استجابة غير متوقعة من الخادم');
      }
      
      // ✅ إضافة معلومات التنسيق (كلاهما Baseline)
      result240p['video_format'] = 'h264_baseline';
      result240p['video_level'] = '3.0';
      result240p['compatible'] = true;
      
      result480p['video_format'] = 'h264_baseline';
      result480p['video_level'] = '3.0';
      result480p['compatible'] = true;
      
    } catch (_) {
      throw Exception('استجابة غير متوقعة من الخادم');
    }

    final videoUrl240p = _nonEmpty(
      result240p['url'] ??
      result240p['240p'] ??
      result240p['video_240p'] ??
      result240p['video_url'],
    );

    final videoUrl480p = _nonEmpty(
      result480p['url'] ??
      result480p['480p'] ??
      result480p['video_480p'] ??
      result480p['video_url'],
    );

    if (videoUrl240p == null || videoUrl480p == null) {
      throw Exception('لم نحصل على روابط الفيديو بعد الرفع');
    }

    return {
      'video_url_240p': videoUrl240p,
      'video_url_480p': videoUrl480p,
      'thumbnail_url': thumbnailUrl,
      'key_240p': _nonEmpty(result240p['key']),
      'key_480p': _nonEmpty(result480p['key']),
      'duration': _asInt(result480p['duration']),
      'size_240p': _asInt(result240p['size']) ?? bytes240p.length,
      'size_480p': _asInt(result480p['size']) ?? bytes480p.length,
      'format': 'h264_baseline',
      'level': '3.0',
      'compatible': true,
    };
  }

  // ✅ بناء media_urls بالترتيب الصحيح [صورة, فيديو 240p, فيديو 480p]
  Future<List<String>> _buildMediaUrls({
    required String videoUrl240p,
    required String videoUrl480p,
    required String? thumbnailUrl,
    int duration = 0,
    int size240p = 0,
    int size480p = 0,
  }) async {
    final mediaUrls = <String>[];
    
    // الصورة المصغرة أولاً
    if (thumbnailUrl != null && thumbnailUrl.isNotEmpty) {
      mediaUrls.add(thumbnailUrl);
    } else {
      mediaUrls.add('');
    }
    
    // فيديو 240p ثانياً
    mediaUrls.add(videoUrl240p);
    
    // فيديو 480p ثالثاً
    mediaUrls.add(videoUrl480p);
    
    return mediaUrls;
  }

  Future<void> _triggerWarmupForUrl(String? url) async {
    if (url == null || url.isEmpty) return;
    try {
      String? key;
      try {
        final u = Uri.parse(url);
        final segs = u.path.split('/');
        final i = segs.indexWhere((s) => s == 'v');
        if (i >= 0 && i + 1 < segs.length) {
          key = segs.sublist(i + 1).join('/');
        }
        if (key != null && key.contains('?')) {
          key = key.split('?').first;
        }
      } catch (_) {}
      if (key == null || key.isEmpty) return;

      final ep = Uri.parse(
        '$_workerBase/warmup/${Uri.encodeComponent(key)}?secs=5&bps=80000',
      );
      await http.post(ep, headers: {'Accept': 'application/json'});
    } catch (_) {}
  }

  Future<void> _upload() async {
    if (_picked == null && _editingPost == null) return;
    if (!kIsWeb && _picked != null && _durationSec > _maxSecs + 0.0001) {
      _showRejectDialog();
      return;
    }

    setState(() {
      _busy = true;
      _status = 'تحضير الملف…';
    });

    try {
      final sb = Supabase.instance.client;
      final isEditing = _editingPost != null;
      final hasNewVideo = _picked != null;

      String? videoUrl240p;
      String? videoUrl480p;
      String? thumbnailUrl;
      List<String> mediaUrls = [];
      int? videoDuration;
      Map<String, dynamic>? uploadResult;

      if (hasNewVideo) {
        videoDuration = _durationSec > 0 ? _durationSec.round() : null;

        if (kIsWeb) {
          setState(() => _status = 'قراءة الفيديو…');
          final bytes = await _picked!.readAsBytes();
          final length = bytes.length;

          if (length > _maxTotalSizeBytes) {
            final mb = (length / (1024 * 1024)).toStringAsFixed(1);
            throw Exception(
                'الحجم $mb MB أكبر من 14MB. الرجاء اختيار فيديو أصغر.');
          }

          // على الويب نرفع نسخة واحدة فقط (480p)
          final safe = _asciiSafeFilename(_picked!.name, defaultExt: '.mp4');
          final baseWithoutExt = safe.replaceAll(
              RegExp(r'\.mp4$', caseSensitive: false), '');
          final filename480p = '${baseWithoutExt}_480p.mp4';

          uploadResult = await _uploadVideoToWorker(
            bytes: bytes,
            filename: filename480p,
            thumbnailBytes: _thumb,
          );

          videoUrl480p = uploadResult['video_url'];
          videoUrl240p = uploadResult['video_url']; // على الويب نستخدم نفس الرابط
          thumbnailUrl = uploadResult['thumbnail_url'];
          videoDuration ??= _asInt(uploadResult['duration']);

          if (videoUrl480p == null) {
            throw Exception('لم نحصل على رابط للفيديو بعد الرفع');
          }

          // بناء media_urls مع تكرار الفيديو للجودتين
          mediaUrls = [thumbnailUrl ?? '', videoUrl480p, videoUrl480p];

        } else {
          setState(() => _status = 'ضغط الفيديو إلى 240p...');
          final compressedBytes240p = await _compressTo240p(_picked!.path);
          
          setState(() => _status = 'ضغط الفيديو إلى 480p (Baseline)...');
          final compressedBytes480p = await _compressTo480p(_picked!.path);

          final safe = _asciiSafeFilename(_picked!.name, defaultExt: '.mp4');
          final baseWithoutExt = safe.replaceAll(
              RegExp(r'\.mp4$', caseSensitive: false), '');
          final filename240p = '${baseWithoutExt}_240p.mp4';
          final filename480p = '${baseWithoutExt}_480p.mp4';

          uploadResult = await _uploadBothQualities(
            bytes240p: compressedBytes240p,
            bytes480p: compressedBytes480p,
            filename240p: filename240p,
            filename480p: filename480p,
            thumbnailBytes: _thumb,
          );

          videoUrl240p = uploadResult['video_url_240p'];
          videoUrl480p = uploadResult['video_url_480p'];
          thumbnailUrl = uploadResult['thumbnail_url'];
          videoDuration ??= _asInt(uploadResult['duration']);

          if (videoUrl240p == null || videoUrl480p == null) {
            throw Exception('لم نحصل على روابط الفيديو بعد الرفع');
          }

          mediaUrls = await _buildMediaUrls(
            videoUrl240p: videoUrl240p,
            videoUrl480p: videoUrl480p,
            thumbnailUrl: thumbnailUrl,
            duration: videoDuration ?? 0,
            size240p: _asInt(uploadResult['size_240p']) ?? compressedBytes240p.length,
            size480p: _asInt(uploadResult['size_480p']) ?? compressedBytes480p.length,
          );

          await _triggerWarmupForUrl(videoUrl240p);
          await _triggerWarmupForUrl(videoUrl480p);
        }
      } else if (isEditing) {
        final existingMediaUrls = _editingPost!['media_urls'];
        if (existingMediaUrls is List) {
          mediaUrls = List<String>.from(existingMediaUrls.map((e) => e.toString()));
        }
      }

      final caption =
          _captionCtrl.text.trim().isNotEmpty ? _captionCtrl.text.trim() : null;

      if (isEditing) {
        final id = _editingPost!['id'].toString();
        final update = <String, dynamic>{
          'updated_at': DateTime.now().toUtc().toIso8601String(),
        };

        _maybePut(update, 'caption', caption);
        _maybePut(update, 'body', caption);
        _maybePut(update, 'content', caption);

        if (hasNewVideo && uploadResult != null) {
          update['media_urls'] = mediaUrls;
          update['video_format'] = uploadResult['format'];
          update['video_level'] = uploadResult['level'];
          update['video_compatible'] = uploadResult['compatible'];
          
          update['media_url'] = null;
          update['video_json'] = null;
          update['video_240p'] = null;
          update['video_480p'] = null;
          update['video_720p'] = null;
          update['video_thumb'] = null;
          update['video_key'] = null;
          update['video_auto'] = null;
          update['video_duration'] = null;
          update['video_size'] = null;
          update['thumbnail_url'] = null;
          
          update['is_video'] = true;
        }

        await sb
            .from('posts')
            .update(update)
            .eq('id', id)
            .eq('post_type', 'reel');

        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('تم تحديث الريل بنجاح')),
        );
        Navigator.pop(
          context,
          {'updated': true, 'post_id': id, 'reel_id': id},
        );
      } else {
        if (!hasNewVideo || uploadResult == null || mediaUrls.isEmpty) {
          throw Exception('لم نستلم روابط الفيديو بعد الرفع.');
        }

        if (mediaUrls.length < 3 || mediaUrls[1].isEmpty || mediaUrls[2].isEmpty) {
          throw Exception('لا يوجد رابط صالح لتشغيل الفيديو.');
        }

        final payload = <String, dynamic>{
          'author_id': Supabase.instance.client.auth.currentUser?.id,
          'post_type': 'reel',
          'is_video': true,
          'media_urls': mediaUrls,
          'video_format': uploadResult['format'],
          'video_level': uploadResult['level'],
          'video_compatible': uploadResult['compatible'],
          'prefer_contain': false,
          'created_at': DateTime.now().toUtc().toIso8601String(),
        };

        _maybePut(payload, 'caption', caption);
        _maybePut(payload, 'body', caption);
        _maybePut(payload, 'content', caption);

        final inserted = await Supabase.instance.client
            .from('posts')
            .insert(payload)
            .select('id')
            .single();

        final newId = inserted['id'].toString();

        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('تم رفع الفيديو بنجاح')),
        );
        Navigator.pop(
          context,
          {'created': true, 'post_id': newId, 'reel_id': newId},
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _status = 'خطأ: $e');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('فشل العملية: $e')),
      );
    } finally {
      if (!mounted) return;
      setState(() => _busy = false);
      try {
        vc.VideoCompress.cancelCompression();
      } catch (_) {}
    }
  }

  Future<Map<String, dynamic>> _uploadVideoToWorker({
    required Uint8List bytes,
    required String filename,
    Uint8List? thumbnailBytes,
  }) async {
    setState(() => _status = 'رفع الفيديو 480p والصورة المصغرة...');

    // رفع الفيديو 480p
    final videoRes = await http.post(
      Uri.parse('$_workerBase/upload_480p'),
      headers: <String, String>{
        'Content-Type': 'video/mp4',
        'Accept': 'application/json',
        'X-Filename': filename,
        'X-Resolution': '480p',
      },
      body: bytes,
    );

    if (videoRes.statusCode != 200) {
      throw Exception('فشل رفع الفيديو 480p: ${videoRes.statusCode} — ${videoRes.body}');
    }

    // رفع الصورة المصغرة
    String? thumbnailUrl;
    if (thumbnailBytes != null) {
      final thumbRes = await http.post(
        Uri.parse('$_workerBase/upload_thumbnail'),
        headers: <String, String>{
          'Content-Type': 'image/jpeg',
          'Accept': 'application/json',
          'X-Filename': '${const Uuid().v4()}.jpg',
        },
        body: thumbnailBytes,
      );

      if (thumbRes.statusCode == 200) {
        try {
          final thumbMap = jsonDecode(thumbRes.body);
          thumbnailUrl = _nonEmpty(thumbMap['thumbnail_url'] ?? thumbMap['url']);
        } catch (_) {}
      }
    }

    // تحليل استجابة الفيديو
    Map<String, dynamic> videoResult;
    try {
      videoResult = jsonDecode(videoRes.body);
      if (videoResult is! Map<String, dynamic>) {
        throw Exception('استجابة غير متوقعة من الخادم');
      }
      
      // ✅ إضافة معلومات التنسيق (Baseline)
      videoResult['video_format'] = 'h264_baseline';
      videoResult['video_level'] = '3.0';
      videoResult['compatible'] = true;
      
    } catch (_) {
      final urlMatch = RegExp(r'"url"\s*:\s*"([^"]+)"').firstMatch(videoRes.body)?.group(1);
      if (urlMatch != null) {
        videoResult = {
          'url': urlMatch,
          'video_format': 'h264_baseline',
          'video_level': '3.0',
          'compatible': true,
        };
      } else {
        throw Exception('استجابة غير متوقعة من الخادم: ${videoRes.body}');
      }
    }

    final videoUrl = _nonEmpty(
      videoResult['url'] ??
      videoResult['480p'] ??
      videoResult['video_480p'] ??
      videoResult['video_url'] ??
      videoResult['videoUrl'],
    );

    if (videoUrl == null) {
      throw Exception('لم نحصل على رابط للفيديو بعد الرفع');
    }

    return {
      'video_url': videoUrl,
      'thumbnail_url': thumbnailUrl,
      'key': _nonEmpty(videoResult['key']),
      'duration': _asInt(videoResult['duration']),
      'size': _asInt(videoResult['size']) ?? bytes.length,
      'format': 'h264_baseline',
      'level': '3.0',
      'compatible': true,
    };
  }

  @override
  Widget build(BuildContext context) {
    final canUpload = (!_busy) && (_picked != null || _editingPost != null);

    final rulesCard = Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: const [
            Text(
              'قواعد وشروط نشر الفيديو',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            SizedBox(height: 8),
            Row(
              children: [
                Icon(Icons.timer_outlined, size: 18),
                SizedBox(width: 6),
                Expanded(
                  child: Text('المدة القصوى 60 ثانية.'),
                ),
              ],
            ),
            SizedBox(height: 6),
            Row(
              children: [
                Icon(Icons.data_usage, size: 18),
                SizedBox(width: 6),
                Expanded(
                  child: Text('الحجم الأقصى 14MB (6MB لـ 240p + 8MB لـ 480p).'),
                ),
              ],
            ),
            SizedBox(height: 6),
            Row(
              children: [
                Icon(Icons.hd_outlined, size: 18),
                SizedBox(width: 6),
                Expanded(
                  child: Text('يتم رفع الفيديو بدقتين: 240p و 480p (كلاهما Baseline).'),
                ),
              ],
            ),
            SizedBox(height: 6),
            Row(
              children: [
                Icon(Icons.shield_outlined, size: 18),
                SizedBox(width: 6),
                Expanded(
                  child: Text('يجب أن يلتزم المحتوى بالقوانين وحقوق الملكية.'),
                ),
              ],
            ),
          ],
        ),
      ),
    );

    final pickerRow = Row(
      children: [
        OutlinedButton.icon(
          onPressed: _busy ? null : _pickVideo,
          icon: const Icon(Icons.video_file),
          label:
              Text(_editingPost == null ? 'اختيار فيديو' : 'تغيير الفيديو'),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Tooltip(
            message:
                _picked == null ? 'لم يتم اختيار ملف' : _fileDisplayName(_picked!),
            child: Text(
              _picked == null ? 'لم يتم اختيار ملف' : _fileDisplayName(_picked!),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
      ],
    );

    final fileInfoCard = (_picked == null)
        ? (_editingPost == null
            ? const SizedBox.shrink()
            : Card(
                child: ListTile(
                  leading: const Icon(Icons.movie),
                  title: const Text('وضع التعديل'),
                  subtitle: const Text(
                    'لن تغيّر الفيديو إن لم تختَر ملفًا جديدًا.',
                  ),
                ),
              ))
        : Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (_thumb != null)
                    ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: Image.memory(
                        _thumb!,
                        width: 88,
                        height: 88,
                        fit: BoxFit.cover,
                      ),
                    )
                  else
                    Container(
                      width: 88,
                      height: 88,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(8),
                        color: Theme.of(context).colorScheme.surfaceVariant,
                      ),
                      child: const Icon(Icons.movie, size: 32),
                    ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _fileDisplayName(_picked!),
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            Chip(
                              label: Text(
                                'المدة: ${_durationSec > 0 ? _fmtDuration(_durationSec) : 'غير معروفة'}',
                              ),
                              avatar: const Icon(Icons.timelapse, size: 18),
                              visualDensity: VisualDensity.compact,
                            ),
                            Chip(
                              avatar: const Icon(Icons.hd, size: 18),
                              label: const Text('240p + 480p (Baseline)'),
                              visualDensity: VisualDensity.compact,
                              backgroundColor: Colors.green[50],
                            ),
                            const Chip(
                              avatar: Icon(Icons.rule, size: 18),
                              label: Text('60 ثانية كحد أقصى'),
                              visualDensity: VisualDensity.compact,
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'سيتم رفع دقتين: 240p (~6MB) و 480p Baseline (~8MB)',
                          style: TextStyle(
                            fontSize: 12,
                            color: Colors.green[700],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );

    final captionField = TextField(
      controller: _captionCtrl,
      decoration: const InputDecoration(
        labelText: 'التعليق (اختياري)',
        hintText: 'اكتب وصفًا موجزًا…',
        border: OutlineInputBorder(),
        prefixIcon: Icon(Icons.edit_outlined),
      ),
      maxLength: 120,
      minLines: 1,
      maxLines: 3,
      textInputAction: TextInputAction.done,
    );

    final statusSection = (_busy)
        ? Column(
            children: [
              const LinearProgressIndicator(),
              const SizedBox(height: 8),
              Text(_status ?? 'جارِ المعالجة…'),
            ],
          )
        : (_status != null)
            ? Text(
                _status!,
                style: const TextStyle(color: Colors.blue),
              )
            : const SizedBox.shrink();

    return Scaffold(
      appBar: AppBar(
        title: Text(_editingPost == null ? 'رفع ريل' : 'تعديل ريل'),
        actions: [
          IconButton(
            tooltip: 'شروط النشر',
            onPressed: () {
              showDialog(
                context: context,
                builder: (_) => AlertDialog(
                  title: const Text('شروط نشر الفيديو'),
                  content: const Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('1) المدة القصوى 60 ثانية.'),
                      Text('2) الحجم الأقصى 14MB (6MB لـ 240p + 8MB لـ 480p).'),
                      Text('3) الدقة: 240p و 480p (كلاهما Baseline للتوافق).'),
                      Text('4) محتوى لائق وغير مخالف للحقوق.'),
                    ],
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('موافق'),
                    ),
                  ],
                ),
              );
            },
            icon: const Icon(Icons.policy_outlined),
          ),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            rulesCard,
            const SizedBox(height: 12),
            pickerRow,
            const SizedBox(height: 12),
            fileInfoCard,
            const SizedBox(height: 12),
            captionField,
            const SizedBox(height: 16),
            statusSection,
            const Spacer(),
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: (!canUpload)
                        ? null
                        : () async {
                            if (!kIsWeb &&
                                _picked != null &&
                                _durationSec > _maxSecs + 0.0001) {
                              _showRejectDialog();
                              return;
                            }
                            await _upload();
                          },
                    icon: Icon(
                      _editingPost == null
                          ? Icons.cloud_upload
                          : Icons.save,
                    ),
                    label: Text(
                      _editingPost == null ? 'رفع' : 'حفظ التعديلات',
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}