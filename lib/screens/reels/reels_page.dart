// lib/screens/reels/reels_page.dart
// ✅ النسخة فائقة السرعة (v6.0) - مع تصفية المشاركات باستخدام shared_post_type
// ✅ إزالة قياس سرعة الإنترنت بالكامل (يتم في PostCard فقط)
// ✅ إزالة مؤشر السرعة من Key PostCard لمنع إعادة البناء
// ✅ تقليل عدد التحميل المسبق إلى 3 فيديوهات فقط
// ✅ تقليل التأخير بين التحميلات
// ✅ استخدام PostCard مع تحويل بيانات الـ Reel
// ✅ منع ظهور المشاركات (shared posts) في صفحة الريلز باستخدام shared_post_type

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:connectivity_plus/connectivity_plus.dart';

import '../../widgets/post_card.dart';
import '../../services/media_cache.dart';
import '../../managers/video_manager.dart';

class ReelsPage extends StatefulWidget {
  final int? initialIndex;
  final List<Map<String, dynamic>>? reelsList;
  final bool pageVisible;
  final String? targetReelId;
  final bool fromPostCard;

  const ReelsPage({
    super.key,
    this.initialIndex,
    this.reelsList,
    this.pageVisible = false,
    this.targetReelId,
    this.fromPostCard = false,
  });

  @override
  State<ReelsPage> createState() => ReelsPageState();
}

class ReelsPageState extends State<ReelsPage>
    with AutomaticKeepAliveClientMixin, WidgetsBindingObserver {
  final _sb = Supabase.instance.client;
  final List<Map<String, dynamic>> _reels = [];

  // ==================== الثوابت ====================
  static const String _kCacheKey = 'reels.cache.v16'; // ✅ زيادة الإصدار
  static const String _kCacheTsKey = 'reels.cache.ts.v16';
  static const String _kLastIdxKey = 'reels.last.index.v16';
  static const int _pageSize = 12;
  static const int _maxPrefetchCount = 3;
  static const int _prefetchDelayMs = 50;
  
  // ==================== متغيرات الحالة ====================
  bool _initialLoading = true;
  bool _isOnline = false;
  bool _cacheLoaded = false;
  bool _warmupStarted = false;
  bool _targetReelFound = false;
  bool _targetReelLoaded = false;
  
  String? _error;
  String? _cursorIso;
  
  late final PageController _page;
  int _current = 0;
  int _warmupToken = 0;
  
  RealtimeChannel? _rt;
  
  final Set<int> _prefetchedIndices = {};
  Timer? _visibilityDebounce;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _page = PageController()..addListener(_onScroll);
    
    _loadCacheImmediately();
    
    WidgetsBinding.instance.addPostFrameCallback((_) => _bootstrap());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _page.removeListener(_onScroll);
    _page.dispose();
    _unsubscribeRealtime();
    _cancelWarmup();
    _visibilityDebounce?.cancel();
    
    VideoManager().stopAllVideos();
    VideoManager().cleanup();
    print('🛑 ReelsPage: تم إيقاف وتنظيف جميع الفيديوهات');
    
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.paused:
      case AppLifecycleState.inactive:
      case AppLifecycleState.detached:
        VideoManager().pauseAllVideos();
        break;
        
      case AppLifecycleState.resumed:
        if (widget.pageVisible && mounted) {
          _resumeCurrentVideo();
        }
        break;
        
      case AppLifecycleState.hidden:
        VideoManager().pauseAllVideos();
        break;
    }
  }

  @override
  void didUpdateWidget(covariant ReelsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    
    if (oldWidget.pageVisible != widget.pageVisible) {
      if (widget.pageVisible) {
        _onPageVisible();
      } else {
        _onPageHidden();
      }
    }
    
    if (oldWidget.targetReelId != widget.targetReelId) {
      _findAndSetTargetReel();
      _jumpAndPrefetch();
    }
  }

  void _onPageVisible() {
    print('👁️ ReelsPage: أصبحت مرئية');
    _resumeCurrentVideo();
    _startWarmupInitial();
  }

  void _onPageHidden() {
    print('👁️ ReelsPage: أصبحت مخفية');
    VideoManager().pauseAllVideos();
    
    Future.delayed(const Duration(seconds: 2), () {
      if (mounted && !widget.pageVisible) {
        VideoManager().cleanupInactiveVideos([]);
      }
    });
  }

  void _resumeCurrentVideo() {
    if (_reels.isNotEmpty && _current < _reels.length) {
      final currentReelId = _reels[_current]['id']?.toString() ?? '';
      if (currentReelId.isNotEmpty) {
        VideoManager().activateVideo(currentReelId);
      }
    }
  }

  Future<void> _loadCacheImmediately() async {
    try {
      final sp = await SharedPreferences.getInstance();
      final raw = sp.getString(_kCacheKey);
      
      if (raw != null) {
        final list = (jsonDecode(raw) as List)
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
        
        _reels
          ..clear()
          ..addAll(list);
        
        _current = sp.getInt(_kLastIdxKey) ?? 0;
        
        print('✅ ReelsPage: تم تحميل ${list.length} ريل من الكاش');
        
        if (mounted) {
          setState(() {
            _initialLoading = false;
            _cacheLoaded = true;
          });
        }
        
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (_current < _reels.length && _page.hasClients) {
            _page.jumpToPage(_current);
          }
        });
        
        return;
      }
    } catch (e) {
      print('⚠️ ReelsPage: خطأ في تحميل الكاش: $e');
    }
    
    if (mounted) {
      setState(() => _initialLoading = false);
    }
  }

  Future<bool> _checkConnection() async {
    try {
      final connectivityResult = await Connectivity().checkConnectivity();
      final isOnline = connectivityResult != ConnectivityResult.none;
      
      if (mounted) setState(() => _isOnline = isOnline);
      return isOnline;
    } catch (e) {
      if (mounted) setState(() => _isOnline = false);
      return false;
    }
  }

  Future<void> _saveCache(List<Map<String, dynamic>> data) async {
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setString(_kCacheKey, jsonEncode(data));
      await sp.setInt(_kCacheTsKey, DateTime.now().millisecondsSinceEpoch);
    } catch (e) {
      print('⚠️ ReelsPage: خطأ في حفظ الكاش: $e');
    }
  }

  Future<void> _saveLastIndex(int i) async {
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setInt(_kLastIdxKey, i);
    } catch (e) {
      print('⚠️ ReelsPage: خطأ في حفظ آخر مؤشر: $e');
    }
  }

  String _normalizeVideoUrl(String url) {
    if (url.contains('reels-worker.haider151500.workers.dev')) {
      return url
          .replaceFirst('_240p.mp4', '_480p.mp4')
          .replaceFirst('_360p.mp4', '_480p.mp4')
          .replaceFirst('_720p.mp4', '_480p.mp4');
    }
    return url;
  }

  String? _extractVideoUrl(Map<String, dynamic> reel) {
    final mu = reel['media_urls'];
    if (mu is List && mu.length > 1) {
      final video = mu[1].toString().trim();
      if (video.isNotEmpty) return _normalizeVideoUrl(video);
    }
    
    final direct = reel['video_url']?.toString().trim();
    if (direct != null && direct.isNotEmpty) return _normalizeVideoUrl(direct);
    
    return null;
  }

  String? _extractThumbnailUrl(Map<String, dynamic> reel) {
    final mu = reel['media_urls'];
    if (mu is List && mu.isNotEmpty) {
      final thumb = mu[0].toString().trim();
      if (thumb.isNotEmpty) return thumb;
    }
    
    final direct = (reel['thumbnail_url'] ?? '').toString().trim();
    if (direct.isNotEmpty) return direct;
    
    return null;
  }

  Future<Map<String, dynamic>> _fetchAuthorData(String authorId) async {
    try {
      final profile = await _sb
          .from('profiles')
          .select('name, avatar_url')
          .eq('id', authorId)
          .maybeSingle();
      
      if (profile != null) {
        return {
          'author_name': profile['name'] ?? 'مستخدم',
          'author_avatar_url': profile['avatar_url'] ?? '',
        };
      }
    } catch (e) {
      print('⚠️ ReelsPage: خطأ في جلب بيانات الكاتب: $e');
    }
    return {
      'author_name': 'مستخدم',
      'author_avatar_url': '',
    };
  }

  Map<String, dynamic> _convertReelToPost(Map<String, dynamic> reel) {
    final post = Map<String, dynamic>.from(reel);
    
    post['id'] = reel['id'] ?? '';
    post['author_id'] = reel['author_id'] ?? '';
    post['author_name'] = reel['author_name'] ?? 'مستخدم';
    post['author_avatar_url'] = reel['author_avatar_url'] ?? '';
    post['content'] = reel['caption'] ?? reel['content'] ?? '';
    post['caption'] = post['content'];
    
    post['video_format'] = reel['video_format'] ?? 'h264_baseline';
    post['video_level'] = reel['video_level'] ?? '3.0';
    post['video_compatible'] = reel['video_compatible'] ?? true;
    
    final List<String> mediaUrls = [];
    
    final thumb = _extractThumbnailUrl(reel);
    if (thumb != null && thumb.isNotEmpty && !_looksLikeVideo(thumb)) {
      mediaUrls.add(thumb);
    }
    
    final video240p = reel['video_240p'] ?? reel['video_240p'];
    final video480p = reel['video_480p'] ?? reel['video_480p'];
    
    if (video480p != null && video480p.toString().isNotEmpty) {
      mediaUrls.add(video480p.toString());
    } else if (video240p != null && video240p.toString().isNotEmpty) {
      mediaUrls.add(video240p.toString());
    } else {
      final mu = reel['media_urls'];
      if (mu is List) {
        for (final url in mu) {
          final urlStr = url.toString().trim();
          if (urlStr.isNotEmpty && !mediaUrls.contains(urlStr)) {
            mediaUrls.add(urlStr);
          }
        }
      }
    }
    
    post['media_urls'] = mediaUrls;
    post['media_url'] = mediaUrls.isNotEmpty ? mediaUrls.first : null;
    post['thumbnail_url'] = thumb;
    
    post['type'] = 'reel';
    post['post_type'] = 'reel';
    
    post['likes_count'] = reel['likes_count'] ?? 0;
    post['comments_count'] = reel['comments_count'] ?? 0;
    post['views_count'] = reel['views_count'] ?? 0;
    post['shares_count'] = reel['shares_count'] ?? 0;
    post['is_liked'] = reel['is_liked'] ?? false;
    
    post['v_likes_count'] = post['likes_count'];
    post['v_comments_count'] = post['comments_count'];
    post['v_views_count'] = post['views_count'];
    post['v_shares_count'] = post['shares_count'];
    
    post['created_at'] = reel['created_at'] ?? DateTime.now().toIso8601String();
    
    return post;
  }

  bool _looksLikeVideo(String url) {
    if (url.isEmpty) return false;
    final l = url.toLowerCase();
    return l.endsWith('.mp4') || l.endsWith('.webm') || 
           l.endsWith('.m3u8') || l.endsWith('.mov') ||
           l.contains('/video') || l.contains('stream') || l.contains('/v/');
  }

  // ✅ استعلام Supabase بالحقول الصحيحة مع منع المشاركات
  Future<List<Map<String, dynamic>>> _fetchReelsWithAuthors(String? excludeReelId) async {
    try {
      // ✅ الشرط الأساسي: type = 'reel' AND (shared_post_type IS NULL OR shared_post_type != 'reel')
      // هذا يمنع ظهور المشاركات (الريلز التي تمت مشاركتها) في صفحة الريلز
      var query = _sb
          .from('posts')
          .select('''
            id,
            author_id,
            caption,
            content,
            created_at,
            media_url,
            media_urls,
            thumbnail_url,
            video_format,
            video_level,
            video_compatible,
            likes_count,
            comments_count,
            views_count,
            shares_count,
            shared_post_type
          ''')
          .eq('post_type', 'reel')
          .or('shared_post_type.is.null,shared_post_type.neq.reel');
      
      if (excludeReelId != null && excludeReelId.isNotEmpty) {
        query = query.neq('id', excludeReelId);
      }
      
      final rows = await query
          .order('created_at', ascending: false)
          .limit(_pageSize - (excludeReelId != null ? 1 : 0));
      
      final List<Map<String, dynamic>> reels = 
          List<Map<String, dynamic>>.from(rows);
      
      final enhancedReels = <Map<String, dynamic>>[];
      
      for (final reel in reels) {
        final authorId = reel['author_id']?.toString() ?? '';
        final authorData = await _fetchAuthorData(authorId);
        
        final enhancedReel = Map<String, dynamic>.from(reel);
        enhancedReel['author_name'] = authorData['author_name'];
        enhancedReel['author_avatar_url'] = authorData['author_avatar_url'];
        
        enhancedReel['video_format'] = reel['video_format'] ?? 'h264_baseline';
        enhancedReel['video_level'] = reel['video_level'] ?? '3.0';
        enhancedReel['video_compatible'] = reel['video_compatible'] ?? true;
        
        enhancedReel['v_likes_count'] = reel['likes_count'] ?? 0;
        enhancedReel['v_comments_count'] = reel['comments_count'] ?? 0;
        enhancedReel['v_views_count'] = reel['views_count'] ?? 0;
        enhancedReel['v_shares_count'] = reel['shares_count'] ?? 0;
        
        enhancedReels.add(enhancedReel);
      }
      
      print('✅ ReelsPage: تم جلب ${enhancedReels.length} ريل أصلي (بدون مشاركات)');
      return enhancedReels;
    } catch (e) {
      print('⚠️ ReelsPage: خطأ في جلب الريلز: $e');
      return [];
    }
  }

  Future<void> _loadTargetReelInBackground() async {
    final isOnline = await _checkConnection();

    if (isOnline) {
      try {
        // ✅ جلب الريل المستهدف مع التأكد أنه ليس مشاركة
        final targetReel = await _sb
            .from('posts')
            .select('''
              id,
              author_id,
              caption,
              content,
              created_at,
              media_url,
              media_urls,
              thumbnail_url,
              video_format,
              video_level,
              video_compatible,
              likes_count,
              comments_count,
              views_count,
              shares_count,
              shared_post_type
          ''')
            .eq('id', widget.targetReelId!)
            .eq('post_type', 'reel')
            .or('shared_post_type.is.null,shared_post_type.neq.reel')
            .maybeSingle();

        if (targetReel != null) {
          final Map<String, dynamic> targetReelMap = Map<String, dynamic>.from(targetReel);
          
          final authorId = targetReelMap['author_id']?.toString() ?? '';
          final authorData = await _fetchAuthorData(authorId);
          targetReelMap['author_name'] = authorData['author_name'];
          targetReelMap['author_avatar_url'] = authorData['author_avatar_url'];
          
          targetReelMap['video_format'] = targetReel['video_format'] ?? 'h264_baseline';
          targetReelMap['video_level'] = targetReel['video_level'] ?? '3.0';
          targetReelMap['video_compatible'] = targetReel['video_compatible'] ?? true;
          
          targetReelMap['v_likes_count'] = targetReel['likes_count'] ?? 0;
          targetReelMap['v_comments_count'] = targetReel['comments_count'] ?? 0;
          targetReelMap['v_views_count'] = targetReel['views_count'] ?? 0;
          targetReelMap['v_shares_count'] = targetReel['shares_count'] ?? 0;
          
          if (_cacheLoaded && _reels.isNotEmpty) {
            _reels.insert(0, targetReelMap);
          } else {
            _reels.clear();
            _reels.add(targetReelMap);
          }
          
          _targetReelLoaded = true;
          
          final otherReels = await _fetchReelsWithAuthors(widget.targetReelId);
          _reels.addAll(otherReels);
          
        } else {
          await _loadDataInBackground();
        }
        
        if (_reels.isNotEmpty) {
          await _saveCache(_reels);
          if (mounted) setState(() {});
        }
        
        _subscribeRealtime();
        
      } catch (error) {
        print('⚠️ ReelsPage: خطأ في تحميل الريل المستهدف: $error');
      }
    }
  }

  Future<void> _loadDataInBackground() async {
    final isOnline = await _checkConnection();

    if (isOnline) {
      try {
        final reels = await _fetchReelsWithAuthors(null);
        
        if (reels.isNotEmpty) {
          _reels
            ..clear()
            ..addAll(reels);
          _cursorIso = _reels.isNotEmpty ? _reels.last['created_at']?.toString() : null;
          
          await _saveCache(reels);
          if (mounted) setState(() {});
        }
        
        _subscribeRealtime();
        
      } catch (error) {
        print('⚠️ ReelsPage: خطأ في التحميل: $error');
        if (mounted) setState(() => _error = 'حدث خطأ في التحميل');
      }
    } else {
      if (mounted) setState(() => _error = 'لا يوجد اتصال بالإنترنت');
    }
  }

  Future<void> _refreshInBackground() async {
    _cancelWarmup();
    _prefetchedIndices.clear();
    
    if (widget.targetReelId != null && widget.targetReelId!.isNotEmpty && widget.fromPostCard) {
      await _loadTargetReelInBackground();
    } else {
      await _loadDataInBackground();
    }
  }

  Future<void> _bootstrap() async {
    print('🎬 ReelsPage: بدء التحميل في الخلفية');
    
    if (widget.reelsList != null && widget.reelsList!.isNotEmpty) {
      _reels
        ..clear()
        ..addAll(widget.reelsList!);
      
      if (widget.targetReelId != null && widget.targetReelId!.isNotEmpty) {
        final targetIndex = _findReelIndexById(widget.targetReelId!);
        if (targetIndex != -1) {
          _current = targetIndex;
          _targetReelFound = true;
        } else {
          _current = widget.initialIndex ?? 0;
        }
      } else {
        _current = widget.initialIndex ?? 0;
      }
      
      await _saveCache(_reels);
      _finalizeLoad();
      return;
    }

    if (widget.targetReelId != null && widget.targetReelId!.isNotEmpty && widget.fromPostCard) {
      await _loadTargetReelInBackground();
    } else {
      await _loadDataInBackground();
    }

    _findAndSetTargetReel();
    _jumpAndPrefetch();
  }

  int _findReelIndexById(String reelId) {
    for (int i = 0; i < _reels.length; i++) {
      final id = (_reels[i]['id'] ?? '').toString();
      if (id == reelId) return i;
    }
    return -1;
  }

  void _findAndSetTargetReel() {
    if (widget.targetReelId != null && widget.targetReelId!.isNotEmpty && _reels.isNotEmpty) {
      final targetIndex = _findReelIndexById(widget.targetReelId!);
      if (targetIndex != -1) {
        _current = targetIndex;
        _targetReelFound = true;
      }
    }
  }

  void _finalizeLoad() {
    setState(() => _initialLoading = false);

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (_current < _reels.length && _page.hasClients) {
        _page.jumpToPage(_current);
        
        if (widget.pageVisible) {
          await _prefetchAround(_current);
          _startWarmupInitial();
          _resumeCurrentVideo();
        } else {
          await _prefetchThumbsAround(_current);
        }
      }
    });
  }

  void _jumpAndPrefetch() {
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || _reels.isEmpty) return;
      
      if (_current >= _reels.length) _current = 0;
      
      if (_page.hasClients && _current < _reels.length) {
        _page.animateToPage(
          _current,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeInOut,
        );
        
        if (widget.pageVisible) {
          await _prefetchAround(_current);
          _startWarmupInitial();
          _resumeCurrentVideo();
        } else {
          await _prefetchThumbsAround(_current);
        }
      }
    });
  }

  void _subscribeRealtime() {
    if (!_isOnline) return;
    
    _unsubscribeRealtime();
    _rt = _sb.channel('reels-feed')
      ..onPostgresChanges(
        event: PostgresChangeEvent.insert,
        schema: 'public',
        table: 'posts',
        callback: (payload) async {
          final row = payload.newRecord;
          if (row == null || row['post_type'] != 'reel') return;
          
          // ✅ التحقق من أن الريل الجديد ليس مشاركة
          final sharedPostType = row['shared_post_type']?.toString();
          if (sharedPostType == 'reel') return;
          
          final reel = Map<String, dynamic>.from(row);
          final authorId = reel['author_id']?.toString() ?? '';
          final authorData = await _fetchAuthorData(authorId);
          reel['author_name'] = authorData['author_name'];
          reel['author_avatar_url'] = authorData['author_avatar_url'];
          
          reel['video_format'] = row['video_format'] ?? 'h264_baseline';
          reel['video_level'] = row['video_level'] ?? '3.0';
          reel['video_compatible'] = row['video_compatible'] ?? true;
          
          setState(() => _reels.insert(0, reel));
          _saveCache(_reels);
        },
      )
      ..subscribe();
  }

  void _unsubscribeRealtime() {
    if (_rt != null) {
      _sb.removeChannel(_rt!);
      _rt = null;
    }
  }

  void _onScroll() {
    final p = _page.page ?? _current.toDouble();
    final idx = p.round();

    if (!widget.pageVisible) return;
    if (idx != _current && idx >= 0 && idx < _reels.length) {
      _onPageChanged(idx);
    }
  }

  void _onPageChanged(int i) async {
    final oldIndex = _current;
    _current = i;
    _saveLastIndex(i);
    
    print('📄 ReelsPage: تغيير الصفحة من $oldIndex إلى $i');
    
    if (i < _reels.length) {
      final reelId = _reels[i]['id']?.toString() ?? '';
      if (reelId.isNotEmpty) {
        VideoManager().activateVideo(reelId);
      }
    }
    
    _cleanupDistantVideos(i);
    _prefetchAround(i);
    
    setState(() {});
  }

  void _cleanupDistantVideos(int currentIndex) {
    final keepIndices = <int>{};
    for (int i = currentIndex - 3; i <= currentIndex + 3; i++) {
      if (i >= 0 && i < _reels.length) keepIndices.add(i);
    }
    
    final visibleIds = keepIndices
        .map((i) => _reels[i]['id']?.toString() ?? '')
        .where((id) => id.isNotEmpty)
        .toList();
    
    VideoManager().cleanupInactiveVideos(visibleIds);
  }

  Future<void> _prefetchThumbsAround(int index) async {
    if (!mounted) return;
    
    final ids = <int>{index, index + 1, index + 2};
    for (final i in ids) {
      if (i < 0 || i >= _reels.length) continue;
      
      final thumb = _extractThumbnailUrl(_reels[i]);
      if (thumb != null) {
        unawaited(MediaCache.I.prefetchImage(thumb));
      }
    }
  }

  Future<void> _prefetchAround(int index) async {
    if (!mounted) return;
    if (!widget.pageVisible) return _prefetchThumbsAround(index);

    final ids = <int>{index, index + 1, index + 2, index + 3};
    
    for (final i in ids) {
      if (i < 0 || i >= _reels.length) continue;
      if (_prefetchedIndices.contains(i)) continue;
      
      final reel = _reels[i];
      final thumb = _extractThumbnailUrl(reel);
      final video = _extractVideoUrl(reel);
      
      if (thumb != null) unawaited(MediaCache.I.prefetchImage(thumb));
      
      if (video != null && video.isNotEmpty && i > index) {
        unawaited(MediaCache.I.prefetchVideo(video));
        _prefetchedIndices.add(i);
      }
    }
  }

  void _cancelWarmup() {
    _warmupStarted = false;
    _warmupToken++;
    _prefetchedIndices.clear();
  }

  Future<void> _startWarmupInitial() async {
    if (!mounted || _warmupStarted || _reels.isEmpty) return;
    
    _warmupStarted = true;
    final token = ++_warmupToken;

    final order = <int>[];
    void addValid(int i) {
      if (i >= 0 && i < _reels.length && !order.contains(i)) order.add(i);
    }

    addValid(_current + 1);
    addValid(_current + 2);
    addValid(_current + 3);

    for (final i in order) {
      if (!mounted || token != _warmupToken) break;

      final reel = _reels[i];
      final thumb = _extractThumbnailUrl(reel);
      final video = _extractVideoUrl(reel);

      if (thumb != null && thumb.isNotEmpty) {
        try {
          await MediaCache.I.prefetchImage(thumb);
        } catch (_) {}
      }

      if (video != null && video.isNotEmpty) {
        try {
          await MediaCache.I.prefetchVideo(video);
        } catch (_) {}
      }

      await Future.delayed(Duration(milliseconds: _prefetchDelayMs));
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);

    if (_reels.isNotEmpty) {
      final firstVideo = _extractVideoUrl(_reels.first);
      if (firstVideo != null && firstVideo.isNotEmpty) {
        MediaCache.I.warmupUrl(firstVideo, seconds: 6);
      }
    }

    if (_initialLoading && _reels.isEmpty) {
      return const Scaffold(
        backgroundColor: Colors.black,
        body: Center(
          child: CircularProgressIndicator(color: Colors.blue),
        ),
      );
    }

    if (_error != null && _reels.isEmpty) {
      return _buildErrorScreen();
    }

    if (_reels.isEmpty) {
      return const Scaffold(
        backgroundColor: Colors.black,
        body: Center(
          child: Text(
            'لا توجد ريلز بعد 😅',
            style: TextStyle(color: Colors.white70),
          ),
        ),
      );
    }

    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          RefreshIndicator(
            color: Colors.white,
            backgroundColor: Colors.black,
            onRefresh: _refreshInBackground,
            child: PageView.builder(
              controller: _page,
              scrollDirection: Axis.vertical,
              itemCount: _reels.length,
              itemBuilder: (context, index) {
                final reel = _reels[index];
                final isCurrent = index == _current;
                final canPlay = widget.pageVisible && isCurrent;

                final postData = _convertReelToPost(reel);

                return PostCard(
                  key: ValueKey('post-card-${reel['id']}'),
                  post: postData,
                  postId: reel['id']?.toString(),
                  authorId: reel['author_id']?.toString(),
                  authorName: reel['author_name'] ?? 'مستخدم',
                  authorAvatarUrl: reel['author_avatar_url'],
                  content: reel['caption'] ?? reel['content'] ?? '',
                  createdAt: reel['created_at'] != null 
                      ? DateTime.tryParse(reel['created_at'].toString()) 
                      : null,
                  pageVisible: canPlay,
                  listIndex: index,
                  onOpenReel: (String reelId) {
                    print('📱 فتح الريل: $reelId');
                  },
                );
              },
            ),
          ),
          
          if (!_isOnline && _reels.isNotEmpty)
            _buildOfflineIndicator(),
          
          if (_targetReelFound && widget.targetReelId != null && _reels.isNotEmpty)
            _buildTargetReelIndicator(),
        ],
      ),
    );
  }

  Widget _buildErrorScreen() {
    return Scaffold(
      backgroundColor: Colors.black,
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(20.0),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                _isOnline ? Icons.error_outline : Icons.wifi_off,
                size: 60,
                color: Colors.grey,
              ),
              const SizedBox(height: 20),
              Text(
                _error!,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white70, fontSize: 16),
              ),
              const SizedBox(height: 20),
              if (_isOnline)
                ElevatedButton(
                  onPressed: _refreshInBackground,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: Colors.black,
                  ),
                  child: const Text('حاول مرة أخرى'),
                ),
              if (!_isOnline)
                OutlinedButton(
                  onPressed: _refreshInBackground,
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: Colors.white),
                  ),
                  child: const Text(
                    'فحص الاتصال',
                    style: TextStyle(color: Colors.white),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildOfflineIndicator() {
    return Positioned(
      top: MediaQuery.of(context).padding.top + 10,
      right: 10,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: Colors.black.withOpacity(0.7),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: Colors.orange),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: const [
            Icon(Icons.wifi_off, size: 16, color: Colors.orange),
            SizedBox(width: 6),
            Text(
              'غير متصل',
              style: TextStyle(color: Colors.orange, fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTargetReelIndicator() {
    return Positioned(
      top: MediaQuery.of(context).padding.top + 50,
      left: 10,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: Colors.green.withOpacity(0.8),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: const [
            Icon(Icons.check_circle, size: 16, color: Colors.white),
            SizedBox(width: 6),
            Text(
              'تم فتح الريل المحدد',
              style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w500),
            ),
          ],
        ),
      ),
    );
  }
}