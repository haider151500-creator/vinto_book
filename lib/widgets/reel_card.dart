// lib/widgets/reel_card.dart
// ✅ النسخة النهائية - مع دعم كامل لتغيير الجودة
// ✅ إضافة فحص الشبكة الذكي
// ✅ إضافة زر تغيير الجودة (240p/480p)
// ✅ إصلاح مشكلة تغيير الدقة بدون إعادة تحميل الصفحة

import 'dart:convert';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:share_plus/share_plus.dart';
import 'package:http/http.dart' as http;
import 'dart:io' show Platform, File;
import 'package:path_provider/path_provider.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:url_launcher/url_launcher.dart';
import 'package:gal/gal.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:video_player/video_player.dart';
import 'package:chewie/chewie.dart';
import 'package:connectivity_plus/connectivity_plus.dart';

import 'reel_player.dart';
import '../services/media_cache.dart';
import '../managers/video_manager.dart';

class ReelCard extends StatefulWidget {
  final Map<String, dynamic> post;
  final bool inline;
  final bool autoPlay;
  final bool pageVisible;
  final bool showActions;
  final bool dense;
  final bool isVisible;
  final void Function()? onRequireReload;
  final void Function(String reelId)? onOpenReel;
  final VoidCallback? onOpenReelCarousel;
  
  final void Function(VideoPlayerController?)? onVideoControllerCreated;
  final void Function(ChewieController?)? onChewieControllerCreated;

  const ReelCard({
    super.key,
    required this.post,
    this.inline = true,
    this.autoPlay = true,
    this.pageVisible = true,
    this.showActions = true,
    this.dense = false,
    this.isVisible = false,
    this.onRequireReload,
    this.onOpenReel,
    this.onOpenReelCarousel,
    this.onVideoControllerCreated,
    this.onChewieControllerCreated,
  });

  @override
  State<ReelCard> createState() => _ReelCardState();
}

class _ReelCardState extends State<ReelCard> with WidgetsBindingObserver {
  final _sb = Supabase.instance.client;
  
  // ==================== الثوابت ====================
  static const int _viewDelaySeconds = 2;
  static const int _debounceDelayMs = 150;
  
  // ==================== المتغيرات الأساسية ====================
  bool _isPlaying = false;
  bool _hasCountedView = false;
  bool _isDownloading = false;
  bool _isFollowing = false;
  bool _isLoadingFollow = false;
  bool _hasError = false;
  String? _errorMessage;
  
  Timer? _viewTimer;
  Timer? _debounceTimer;
  StreamSubscription? _reelStatsSubscription;
  
  bool _previousVisible = false;
  
  // ==================== بيانات الـ Reel ====================
  late String _id;
  String? _authorId;
  String _authorName = 'مستخدم';
  String? _authorAvatar;
  String _caption = '';
  List<String> _mediaUrls = [];
  String? _thumbnailUrl;
  String? _videoUrl240p;
  String? _videoUrl480p;  // ✅ إضافة رابط 480p
  String? _selectedVideoUrl;
  String _currentQuality = '240p';  // ✅ الجودة الحالية
  
  // ✅ معلومات التنسيق
  String? _videoFormat;
  String? _videoLevel;
  bool _videoCompatible = true;
  
  // ✅ إحصائيات التفاعل
  int _likesCount = 0;
  int _commentsCount = 0;
  int _viewsCount = 0;
  int _sharesCount = 0;
  bool _isLiked = false;
  
  Key _videoPlayerKey = UniqueKey();
  
  // ✅ منع التحديثات المتكررة
  bool _isDisposed = false;
  bool _isBuilding = false;
  
  // ✅ متغيرات فحص الشبكة
  bool _hasInternet = true;
  double _estimatedKbps = 750;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    
    _hydrateFromProps();
    _fetchReelStats();
    _subscribeToReelUpdates();
    _checkFriendshipStatus();
    
    // ✅ اختيار 240p مباشرة
    _select240pQuality();
    
    // ✅ فحص الشبكة في الخلفية
    _checkNetworkConnection();
    
    // ✅ تأخير _tryActivate لتجنب مشاكل التهيئة
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_isDisposed && mounted) {
        _tryActivate();
        _delayedViewRegistration();
      }
    });
  }
  
  // ✅ دالة فحص الشبكة
  Future<void> _checkNetworkConnection() async {
    try {
      final connectivityResult = await Connectivity().checkConnectivity();
      setState(() {
        _hasInternet = connectivityResult != ConnectivityResult.none;
      });
      
      if (_hasInternet) {
        _estimatedKbps = MediaCache.I.estimateNetworkKbps();
        _log('📊 Network speed: $_estimatedKbps Kbps');
      }
    } catch (e) {
      _log('⚠️ Network check failed: $e');
    }
  }

  @override
  void didUpdateWidget(covariant ReelCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    
    if (oldWidget.post != widget.post) {
      _hydrateFromProps();
      _fetchReelStats();
      _checkFriendshipStatus();
      _select240pQuality();
    }
    
    // ✅ تحديث حالة التشغيل فقط إذا تغيرت الرؤية
    if ((oldWidget.isVisible != widget.isVisible || 
        oldWidget.pageVisible != widget.pageVisible) && mounted && !_isDisposed) {
      _tryActivate();
    }
  }

  @override
  void dispose() {
    _isDisposed = true;
    _debounceTimer?.cancel();
    _viewTimer?.cancel();
    _reelStatsSubscription?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    
    // ✅ إلغاء التسجيل من VideoManager
    VideoManager().unregisterVideo(_id);
    
    widget.onVideoControllerCreated?.call(null);
    widget.onChewieControllerCreated?.call(null);
    
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_isDisposed) return;
    
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      if (mounted && !_isDisposed) {
        setState(() => _isPlaying = false);
      }
      _viewTimer?.cancel();
    } else if (state == AppLifecycleState.resumed) {
      _tryActivate();
      _checkNetworkConnection(); // ✅ إعادة فحص الشبكة عند العودة
    }
  }

  void _log(String message) {
    print('🎬 ReelCard $_id: $message');
  }

  void _setError(String message) {
    if (_isDisposed) return;
    _hasError = true;
    _errorMessage = message;
    _log('❌ خطأ: $message');
  }

  // ✅ اختيار 240p و 480p
  void _select240pQuality() {
    // البحث عن روابط 240p و 480p
    for (final url in _mediaUrls) {
      if (url.contains('_240p.mp4')) {
        _videoUrl240p = url;
      } else if (url.contains('_480p.mp4')) {
        _videoUrl480p = url;
      }
    }
    
    if (_videoUrl240p != null) {
      _selectedVideoUrl = _preferHls(_videoUrl240p!);
      _currentQuality = '240p';
      _log('✅ استخدام 240p (متوافق مع جميع الأجهزة)');
    } else if (_videoUrl480p != null) {
      _selectedVideoUrl = _preferHls(_videoUrl480p!);
      _currentQuality = '480p';
      _log('✅ استخدام 480p (جودة عالية)');
    } else {
      _setError('لا توجد روابط فيديو متاحة');
      return;
    }
    
    if (mounted && !_isDisposed) {
      setState(() {
        _hasError = false;
        _errorMessage = null;
        _videoPlayerKey = UniqueKey();
      });
    }
  }
  
  // ✅ دالة تغيير الجودة
  void _changeQuality(String quality) {
    String? url;
    
    if (quality == '240p' && _videoUrl240p != null) {
      url = _videoUrl240p;
      _log('🔄 تغيير الجودة إلى 240p');
    } else if (quality == '480p' && _videoUrl480p != null) {
      url = _videoUrl480p;
      _log('🔄 تغيير الجودة إلى 480p');
    } else {
      _log('⚠️ الجودة المطلوبة غير متاحة: $quality');
      return;
    }
    
    // ✅ حفظ حالة التشغيل
    final wasPlaying = _isPlaying;
    
    setState(() {
      _currentQuality = quality;
      _selectedVideoUrl = _preferHls(url!);
      _videoPlayerKey = UniqueKey();  // ✅ إجبار إعادة بناء ReelPlayer
    });
    
    // ✅ إعادة التشغيل بعد التغيير
    if (wasPlaying) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_isDisposed) {
          setState(() => _isPlaying = true);
        }
      });
    }
  }
  
  // ✅ عرض قائمة اختيار الجودة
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

  // ✅ تحميل البيانات الأساسية
  void _hydrateFromProps() {
    final m = widget.post;
    
    _id = (m['id'] ?? m['post_id'] ?? '').toString();
    _authorId = (m['author_id'] ?? m['user_id'] ?? '').toString();
    _authorName = (m['author_name'] ?? m['full_name'] ?? m['name'] ?? m['username'] ?? 'مستخدم').toString().trim();
    _authorAvatar = (m['author_avatar_url'] ?? m['avatar_url'] ?? m['avatar'] ?? '').toString();
    _caption = (m['caption'] ?? m['content'] ?? m['body'] ?? '').toString();
    
    _videoFormat = m['video_format']?.toString() ?? 'h264_baseline';
    _videoLevel = m['video_level']?.toString() ?? '3.0';
    _videoCompatible = m['video_compatible'] ?? true;
    
    _mediaUrls = _extractMediaUrls(m);
    _mediaUrls = _mediaUrls.map((url) => url.trim().replaceAll('\n', '')).toList();
    
    _thumbnailUrl = _mediaUrls.isNotEmpty && _mediaUrls[0].contains('.jpg') 
        ? _mediaUrls[0] 
        : null;
    
    // ✅ استخراج روابط الجودة من media_urls
    for (final url in _mediaUrls) {
      if (url.contains('_240p.mp4')) {
        _videoUrl240p = url;
      } else if (url.contains('_480p.mp4')) {
        _videoUrl480p = url;
      }
    }
    
    // ✅ إذا وجدنا رابط 240p نستخدمه افتراضياً
    if (_videoUrl240p != null) {
      _selectedVideoUrl = _preferHls(_videoUrl240p!);
      _currentQuality = '240p';
    } else if (_videoUrl480p != null) {
      _selectedVideoUrl = _preferHls(_videoUrl480p!);
      _currentQuality = '480p';
    }
  }

  List<String> _extractMediaUrls(Map<String, dynamic> m) {
    final urls = <String>{};
    
    void addUrl(dynamic value) {
      if (value == null) return;
      
      if (value is List) {
        for (final item in value) {
          if (item != null) {
            final str = item.toString().trim();
            if (str.isNotEmpty && str.startsWith('http')) urls.add(str);
          }
        }
      } else if (value is String) {
        if (value.trim().startsWith('[') && value.contains('http')) {
          try {
            final cleanJson = value.replaceAll('\n', '').replaceAll('\r', '').replaceAll(' ', '');
            final decoded = jsonDecode(cleanJson);
            if (decoded is List) {
              for (final item in decoded) {
                final str = item.toString().trim();
                if (str.isNotEmpty && str.startsWith('http')) urls.add(str);
              }
            }
          } catch (e) {
            _extractUrlsSimple(value, urls);
          }
        } else {
          final str = value.trim();
          if (str.isNotEmpty && str.startsWith('http')) urls.add(str);
        }
      }
    }
    
    if (m.containsKey('media_urls')) addUrl(m['media_urls']);
    
    const mediaFields = [
      'video_url', 'image_url', 'thumbnail_url', 'media_url', 
      'url', 'images', 'image_urls', 'video', 'cover_url', 
      'poster_url', 'video_thumb'
    ];
    
    for (final field in mediaFields) {
      if (m.containsKey(field)) addUrl(m[field]);
    }
    
    return urls.toList();
  }

  void _extractUrlsSimple(String text, Set<String> urls) {
    try {
      final parts = text.split('"');
      for (final part in parts) {
        if (part.startsWith('http') && (part.contains('.jpg') || part.contains('.mp4'))) {
          final cleanUrl = part.trim();
          if (cleanUrl.isNotEmpty) urls.add(cleanUrl);
        }
      }
    } catch (e) {
      _log('⚠️ خطأ في استخراج الروابط: $e');
    }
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

  // ✅ إحصائيات التفاعل
  Future<void> _fetchReelStats() async {
    if (_id.isEmpty || _isDisposed) return;
    
    try {
      final likesResult = await _sb.from('likes').select('id').eq('post_id', _id);
      final commentsResult = await _sb.from('comments').select('id').eq('post_id', _id);
      final viewsResult = await _sb.from('views').select('id').eq('post_id', _id);
      final sharesResult = await _sb.from('shares').select('id').eq('post_id', _id);
      
      final uid = _sb.auth.currentUser?.id;
      bool userLiked = false;
      
      if (uid != null) {
        final myLike = await _sb
            .from('likes')
            .select('id')
            .eq('post_id', _id)
            .eq('user_id', uid)
            .maybeSingle();
        userLiked = myLike != null;
      }
      
      if (mounted && !_isDisposed) {
        setState(() {
          _likesCount = likesResult.length;
          _commentsCount = commentsResult.length;
          _viewsCount = viewsResult.length;
          _sharesCount = sharesResult.length;
          _isLiked = userLiked;
        });
      }
    } catch (e) {
      _log('❌ خطأ في جلب الإحصائيات: $e');
    }
  }

  void _subscribeToReelUpdates() {
    if (_isDisposed) return;
    _reelStatsSubscription?.cancel();
    
    final likesChannel = _sb.channel('likes-$_id');
    likesChannel.onPostgresChanges(
      event: PostgresChangeEvent.all,
      schema: 'public',
      table: 'likes',
      filter: PostgresChangeFilter(
        type: PostgresChangeFilterType.eq,
        column: 'post_id',
        value: _id,
      ),
      callback: (_) => _fetchReelStats(),
    ).subscribe();
    
    final commentsChannel = _sb.channel('comments-$_id');
    commentsChannel.onPostgresChanges(
      event: PostgresChangeEvent.all,
      schema: 'public',
      table: 'comments',
      filter: PostgresChangeFilter(
        type: PostgresChangeFilterType.eq,
        column: 'post_id',
        value: _id,
      ),
      callback: (_) => _fetchReelStats(),
    ).subscribe();
  }

  // ✅ حالة الصداقة
  Future<void> _checkFriendshipStatus() async {
    if (_authorId == null || _authorId!.isEmpty || _isDisposed) return;
    
    final me = _sb.auth.currentUser?.id;
    if (me == null || me == _authorId) {
      if (mounted && !_isDisposed) setState(() => _isFollowing = true);
      return;
    }
    
    try {
      final rows = await _sb
          .from('friends')
          .select('user_a,user_b')
          .or('(user_a.eq.$me.and(user_b.eq.$_authorId)),(user_b.eq.$me.and(user_a.eq.$_authorId))')
          .limit(1);
      
      if (mounted && !_isDisposed) setState(() => _isFollowing = (rows as List).isNotEmpty);
    } catch (_) {
      if (mounted && !_isDisposed) setState(() => _isFollowing = false);
    }
  }

  Future<void> _sendFriendRequest() async {
    if (_authorId == null || _authorId!.isEmpty) return;
    
    final me = _sb.auth.currentUser?.id;
    if (me == null) {
      _showSnack('🔐 يلزم تسجيل الدخول');
      return;
    }
    
    if (me == _authorId) {
      _showSnack('👤 هذا أنت');
      return;
    }
    
    setState(() => _isLoadingFollow = true);
    
    try {
      final existing = await _sb
          .from('friend_requests')
          .select('id, status')
          .or('(sender_id.eq.$me.and(receiver_id.eq.$_authorId)),(sender_id.eq.$_authorId.and(receiver_id.eq.$me))')
          .limit(1);
      
      if (existing is List && existing.isNotEmpty) {
        final status = existing.first['status'];
        if (status == 'pending') {
          _showSnack('⏳ طلب صداقة معلق');
        } else if (status == 'accepted') {
          _showSnack('✅ أنتم أصدقاء');
          setState(() => _isFollowing = true);
        } else if (status == 'rejected') {
          _showSnack('❌ تم رفض الطلب السابق');
        }
        return;
      }
      
      await _sb.from('friend_requests').insert({
        'sender_id': me,
        'receiver_id': _authorId,
        'status': 'pending',
        'created_at': DateTime.now().toUtc().toIso8601String(),
      });
      
      _showSnack('✅ تم إرسال طلب الصداقة');
      
    } catch (e) {
      _log('❌ خطأ في إرسال طلب الصداقة: $e');
      _showSnack('❌ تعذّر إرسال الطلب');
    } finally {
      if (mounted && !_isDisposed) setState(() => _isLoadingFollow = false);
    }
  }

  // ✅ التحكم في التشغيل - مبسط ومحسن
  void _tryActivate() {
    if (_hasError || _isDisposed) return;
    
    final shouldPlay = widget.inline && widget.pageVisible && (widget.isVisible || widget.autoPlay);
    
    if (_isPlaying != shouldPlay) {
      if (mounted && !_isDisposed) {
        setState(() {
          _isPlaying = shouldPlay;
        });
      }
      
      if (shouldPlay) {
        VideoManager().registerVideo(
          videoId: _id,
          pause: () {
            if (mounted && !_isDisposed) {
              setState(() => _isPlaying = false);
            }
          },
          play: () {
            if (mounted && !_isDisposed) {
              setState(() => _isPlaying = true);
            }
          },
          quality: _currentQuality,
          isCompatible: _videoCompatible,
          priority: widget.isVisible ? 10 : 5,
          debugTag: 'reel_card',
        );
        VideoManager().activateVideo(_id);
        _log('🎬 بدء التشغيل');
      } else {
        _log('🎬 إيقاف التشغيل');
      }
    }
  }

  void _togglePlayPause() {
    if (_hasError || _isDisposed) return;
    setState(() => _isPlaying = !_isPlaying);
    if (_isPlaying && !_hasCountedView) {
      _delayedViewRegistration();
    }
  }

  void _delayedViewRegistration() {
    if (_hasCountedView || _id.isEmpty || _isDisposed) return;
    
    _viewTimer?.cancel();
    _viewTimer = Timer(Duration(seconds: _viewDelaySeconds), () {
      if (mounted && !_isDisposed && _isPlaying && !_hasCountedView) {
        _registerView();
      }
    });
  }

  Future<void> _registerView() async {
    if (_id.isEmpty || _hasCountedView || _isDisposed) return;
    
    _hasCountedView = true;
    
    try {
      final uid = _sb.auth.currentUser?.id;
      
      if (uid != null) {
        await _sb.from('views').upsert(
          {'post_id': _id, 'user_id': uid},
          onConflict: 'post_id,user_id',
        );
      } else {
        await _sb.from('views').insert({'post_id': _id});
      }
      
      _fetchReelStats();
      
    } catch (e) {
      _log('❌ خطأ في تسجيل المشاهدة: $e');
    }
  }

  // ✅ دوال التفاعل
  Future<void> _toggleLike() async {
    if (_id.isEmpty) return;
    
    final uid = _sb.auth.currentUser?.id;
    if (uid == null) {
      _showSnack('🔐 يلزم تسجيل الدخول');
      return;
    }
    
    setState(() {
      _isLiked = !_isLiked;
      _likesCount += _isLiked ? 1 : -1;
    });

    try {
      if (_isLiked) {
        await _sb.from('likes').upsert(
          {'post_id': _id, 'user_id': uid},
          onConflict: 'post_id,user_id',
        );
      } else {
        await _sb.from('likes').delete().match({'post_id': _id, 'user_id': uid});
      }
      _fetchReelStats();
    } catch (e) {
      setState(() {
        _isLiked = !_isLiked;
        _likesCount += _isLiked ? 1 : -1;
      });
      _showSnack('❌ تعذّر تعديل الإعجاب');
    }
  }

  Future<void> _shareReel() async {
    if (_id.isEmpty) return;
    
    final shareText = _caption.isNotEmpty ? _caption : '🎬 ريـل مثير للاهتمام';
    final shareUrl = 'https://vinto.app/reel/$_id';
    
    try {
      await Share.share('$shareText\n\n$shareUrl');
      setState(() => _sharesCount += 1);
      
      final uid = _sb.auth.currentUser?.id;
      if (uid != null) {
        await _sb.from('shares').upsert(
          {'post_id': _id, 'user_id': uid},
          onConflict: 'post_id,user_id',
        );
      } else {
        await _sb.from('shares').insert({'post_id': _id});
      }
      _fetchReelStats();
    } catch (e) {
      _log('❌ خطأ في المشاركة: $e');
    }
  }

  Future<void> _openComments() async {
    if (_id.isEmpty) return;
    
    try {
      await _fetchReelStats();
      const routes = ['/posts/comments', '/comments', '/post/comments'];
      for (final r in routes) {
        try {
          await Navigator.of(context).pushNamed(r, arguments: _id);
          _fetchReelStats();
          return;
        } catch (_) {}
      }
      _showSnack('⚠️ مسار التعليقات غير مُسجّل');
    } catch (e) {
      _showSnack('❌ تعذّر فتح التعليقات');
    }
  }

  // ✅ تنزيل الفيديو
  Future<void> _downloadVideo() async {
    final downloadUrl = _selectedVideoUrl;
    
    if (downloadUrl == null || downloadUrl.isEmpty) {
      _showSnack('❌ لا يوجد فيديو للتنزيل');
      return;
    }

    if (kIsWeb) {
      _showSnack('🌐 جاري فتح الرابط...');
      try {
        final Uri uri = Uri.parse(downloadUrl);
        if (await canLaunchUrl(uri)) {
          await launchUrl(uri, mode: LaunchMode.externalApplication);
          _showSnack('✅ تم فتح الرابط');
        } else {
          _showSnack('❌ لا يمكن فتح الرابط');
        }
      } catch (e) {
        _showSnack('❌ تعذر فتح الرابط');
      }
      return;
    }

    try {
      if (!await _requestPermissions()) return;

      setState(() => _isDownloading = true);
      _showSnack('⏬ جاري التحميل...');

      final response = await http.get(Uri.parse(downloadUrl));
      if (response.statusCode != 200) {
        throw Exception('فشل التحميل');
      }

      final dir = await getTemporaryDirectory();
      final fileName = 'reel_${DateTime.now().millisecondsSinceEpoch}.mp4';
      final file = File('${dir.path}/$fileName');
      await file.writeAsBytes(response.bodyBytes);

      _showSnack('💾 جاري الحفظ...');
      await Gal.putVideo(file.path);
      
      try { await file.delete(); } catch (_) {}

      if (mounted && !_isDisposed) _showSnack('✅ تم حفظ الفيديو');
    } catch (e) {
      _log('❌ خطأ في التنزيل: $e');
      if (mounted && !_isDisposed) _showSnack('❌ حدث خطأ');
    } finally {
      if (mounted && !_isDisposed) setState(() => _isDownloading = false);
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
        _showSnack('⚠️ الرجاء السماح بالوصول إلى المعرض');
        return false;
      }
      return true;
    } catch (e) {
      _log('❌ خطأ في طلب الصلاحيات: $e');
      return false;
    }
  }

  // ✅ دوال التنقل
  void _openUserProfile() {
    if (_authorId != null && _authorId!.isNotEmpty) {
      try {
        Navigator.of(context).pushNamed('/profile', arguments: _authorId);
      } catch (_) {
        try {
          Navigator.of(context).pushNamed('/profiles', arguments: _authorId);
        } catch (_) {
          _showSnack('⚠️ مسار الملف الشخصي غير مُسجّل');
        }
      }
    }
  }

  void _openViewsPage() {
    if (_id.isEmpty) return;
    
    const routes = ['/posts/views', '/post/views', '/views', '/reels/views'];
    for (final r in routes) {
      try {
        Navigator.of(context).pushNamed(r, arguments: _id);
        return;
      } catch (_) {}
    }
    _showSnack('⚠️ مسار المشاهدات غير مُسجّل');
  }

  String _formatCount(int count) {
    if (count >= 1000000) return '${(count / 1000000).toStringAsFixed(1)}M';
    if (count >= 1000) return '${(count / 1000).toStringAsFixed(1)}K';
    return count.toString();
  }

  void _showSnack(String msg) {
    if (!mounted || _isDisposed) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        duration: const Duration(seconds: 2),
        behavior: SnackBarBehavior.floating,
        margin: const EdgeInsets.all(16),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
    );
  }

  // ✅ بناء الواجهة
  @override
  Widget build(BuildContext context) {
    if (_isDisposed) return const SizedBox.shrink();
    _isBuilding = true;
    
    final child = Container(
      color: Colors.black,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // الفيديو الرئيسي
          GestureDetector(
            onTap: _togglePlayPause,
            child: _hasError
                ? _buildErrorOverlay()
                : (_selectedVideoUrl != null && _selectedVideoUrl!.isNotEmpty
                    ? ReelPlayer(
                        key: _videoPlayerKey,
                        reelId: _id,
                        videoUrl: _selectedVideoUrl!,
                        thumbnailUrl: _thumbnailUrl,
                        autoplay: _isPlaying,
                        visible: widget.pageVisible && _isPlaying,
                        loop: true,
                        onError: (e, url) {
                          if (!mounted || _isDisposed) return;
                          _log('❌ خطأ: $e');
                          _setError('فشل تشغيل الفيديو: ${e.toString()}');
                          _showSnack('❌ تعذّر تشغيل الفيديو');
                        },
                        videoFormat: _videoFormat,
                        videoLevel: _videoLevel,
                        videoCompatible: _videoCompatible,
                        onVideoControllerCreated: (controller) {
                          widget.onVideoControllerCreated?.call(controller);
                        },
                        onChewieControllerCreated: widget.onChewieControllerCreated,
                        onQualityChanged: (quality, newUrl, position) {
                          _log('🎬 Quality changed to: $quality');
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
                      )
                    : _buildThumbnailFallback()),
          ),

          // طبقة شفافة عند الإيقاف
          if (!_isPlaying && !_hasError && _selectedVideoUrl != null)
            Container(color: Colors.black.withOpacity(0.3)),

          // ✅ مؤشر الجودة (قابل للنقر لتغيير الجودة)
          if (_selectedVideoUrl != null && !_hasError)
            Positioned(
              top: 16,
              left: 16,
              child: GestureDetector(
                onTap: _showQualitySelector,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: Colors.black.withOpacity(0.6),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: _currentQuality == '480p' ? Colors.green : Colors.orange,
                      width: 1,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        _currentQuality == '480p' ? Icons.hd : Icons.sd,
                        size: 14,
                        color: _currentQuality == '480p' ? Colors.green : Colors.orange,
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
                      const SizedBox(width: 4),
                      const Icon(Icons.arrow_drop_down, size: 16, color: Colors.white),
                    ],
                  ),
                ),
              ),
            ),

          // تدرج شفاف أسفل
          Positioned(
            bottom: 0,
            left: 0,
            right: 0,
            child: Container(
              height: 180,
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.bottomCenter,
                  end: Alignment.topCenter,
                  colors: [Colors.black87, Colors.transparent],
                ),
              ),
            ),
          ),

          // أزرار التفاعل يسار
          if (widget.showActions && !_hasError)
            Positioned(
              left: 12,
              bottom: 60,
              child: _buildLeftSideActions(),
            ),

          // معلومات المستخدم يمين
          if (!_hasError)
            Positioned(
              bottom: 60,
              right: 12,
              child: _buildUserInfoAndCaption(),
            ),
        ],
      ),
    );
    
    _isBuilding = false;
    return child;
  }

  Widget _buildErrorOverlay() {
    return Container(
      color: Colors.black,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(24.0),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(Icons.error_outline, size: 48, color: Colors.redAccent),
              const SizedBox(height: 16),
              const Text(
                'تعذّر تشغيل الفيديو',
                style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              Text(
                _errorMessage ?? 'حدث خطأ غير متوقع',
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white70, fontSize: 14),
              ),
              const SizedBox(height: 24),
              ElevatedButton(
                onPressed: () {
                  setState(() {
                    _hasError = false;
                    _errorMessage = null;
                  });
                  _select240pQuality();
                  _tryActivate();
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.blue,
                  foregroundColor: Colors.white,
                ),
                child: const Text('إعادة المحاولة'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildThumbnailFallback() {
    if (_thumbnailUrl != null && _thumbnailUrl!.isNotEmpty) {
      return CachedNetworkImage(
        imageUrl: _thumbnailUrl!,
        fit: BoxFit.cover,
        placeholder: (context, url) => Container(color: Colors.grey[900]),
        errorWidget: (context, url, error) => _buildErrorPlaceholder(),
      );
    }
    return _buildErrorPlaceholder();
  }

  Widget _buildErrorPlaceholder() {
    return Container(
      color: Colors.grey[900],
      child: const Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.videocam_off, size: 48, color: Colors.grey),
            SizedBox(height: 8),
            Text('لا يتوفر فيديو', style: TextStyle(color: Colors.grey)),
          ],
        ),
      ),
    );
  }

  // ✅ معلومات المستخدم (يمين)
  Widget _buildUserInfoAndCaption() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      mainAxisSize: MainAxisSize.min,
      children: [
        GestureDetector(
          onTap: _openUserProfile,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white, width: 2),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withOpacity(0.3),
                      blurRadius: 4,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
                child: ClipOval(
                  child: _authorAvatar != null && _authorAvatar!.startsWith('http')
                      ? CachedNetworkImage(
                          imageUrl: _authorAvatar!,
                          fit: BoxFit.cover,
                          placeholder: (_, __) => Container(
                            color: Colors.grey[700],
                            child: const Center(child: Icon(Icons.person, color: Colors.white, size: 24)),
                          ),
                          errorWidget: (_, __, ___) => Container(
                            color: Colors.grey[700],
                            child: const Center(child: Icon(Icons.person, color: Colors.white, size: 24)),
                          ),
                        )
                      : Container(
                          color: Colors.grey[700],
                          child: const Center(child: Icon(Icons.person, color: Colors.white, size: 24)),
                        ),
                ),
              ),
              const SizedBox(width: 12),
              Text(
                _authorName,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                  shadows: [Shadow(blurRadius: 4, color: Colors.black87)],
                ),
              ),
              const SizedBox(width: 12),
              _buildFollowButton(),
            ],
          ),
        ),
        const SizedBox(height: 12),
        if (_caption.isNotEmpty && _caption != 'null')
          Container(
            constraints: const BoxConstraints(maxWidth: 280),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: Colors.black.withOpacity(0.3),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              _caption,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.right,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 14,
                height: 1.4,
                shadows: [Shadow(blurRadius: 4, color: Colors.black87)],
              ),
            ),
          ),
      ],
    );
  }

  // ✅ زر المتابعة
  Widget _buildFollowButton() {
    final me = _sb.auth.currentUser?.id;
    
    if (me == _authorId) return const SizedBox.shrink();
    
    return GestureDetector(
      onTap: _sendFriendRequest,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: BoxDecoration(
          color: _isFollowing ? Colors.grey : Colors.blue,
          borderRadius: BorderRadius.circular(20),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(0.3),
              blurRadius: 4,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: _isLoadingFollow
            ? const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
              )
            : Text(
                _isFollowing ? 'أصدقاء' : 'متابعة',
                style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.bold),
              ),
      ),
    );
  }

  // ✅ أزرار التفاعل (يسار)
  Widget _buildLeftSideActions() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _buildVerticalActionButton(
          icon: _isLiked ? Icons.favorite : Icons.favorite_border,
          iconColor: _isLiked ? Colors.red : Colors.white,
          count: _likesCount,
          onPressed: _toggleLike,
        ),
        const SizedBox(height: 16),
        _buildVerticalActionButton(
          icon: Icons.mode_comment_outlined,
          iconColor: Colors.white,
          count: _commentsCount,
          onPressed: _openComments,
        ),
        const SizedBox(height: 16),
        _buildVerticalActionButton(
          icon: Icons.send,
          iconColor: Colors.white,
          count: _sharesCount,
          onPressed: _shareReel,
        ),
        const SizedBox(height: 16),
        _buildVerticalActionButton(
          icon: _isDownloading ? Icons.downloading : (kIsWeb ? Icons.open_in_browser : Icons.download),
          iconColor: Colors.white,
          count: null,
          onPressed: _isDownloading ? null : _downloadVideo,
          showCount: false,
        ),
        const SizedBox(height: 16),
        _buildVerticalActionButton(
          icon: Icons.remove_red_eye_outlined,
          iconColor: Colors.white,
          count: _viewsCount,
          onPressed: _openViewsPage,
        ),
      ],
    );
  }

  Widget _buildVerticalActionButton({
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
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: Colors.black.withOpacity(0.2),
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(0.3),
                  blurRadius: 4,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            child: Icon(icon, color: iconColor, size: 22),
          ),
          if (showCount && count != null) ...[
            const SizedBox(height: 2),
            Text(
              _formatCount(count),
              style: const TextStyle(
                color: Colors.white,
                fontSize: 11,
                fontWeight: FontWeight.w600,
                shadows: [Shadow(blurRadius: 2, color: Colors.black)],
              ),
            ),
          ],
        ],
      ),
    );
  }
}