// lib/screens/posts/posts_screen.dart
// ✅ النسخة فائقة السرعة (v5.1) - دعم كامل للجودة المزدوجة (240p/480p)
// ✅ تحسين _normalizeReelMap للحفاظ على روابط 240p و 480p
// ✅ إضافة video_url_240p, video_url_480p للمنشورات
// ✅ دعم كامل للكاش والـ Offline

import 'dart:ui';
import 'dart:math';
import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:postgrest/postgrest.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:visibility_detector/visibility_detector.dart';
import 'package:chewie/chewie.dart';
import 'package:video_player/video_player.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../providers/user_provider.dart';
import '../../providers/posts_provider.dart' as pp;
import '../../services/posts_comments_service.dart' as pcs;
import '../../widgets/post_card.dart';
import '../../widgets/reel_card.dart';
import '../../providers/notifications_provider.dart';
import '../../services/scroll_coordinator.dart';
import '../../providers/friends_provider.dart';
import '../../core/ambient/ambient_light_controller.dart';
import '../../core/theme/colors.dart';
import '../../core/theme/shadows.dart';
import '../../core/theme/radius.dart';
import '../friends/friend_requests_screen.dart';
import 'create_post_sheet.dart';
import '../reels/reel_uploader.dart';
import '../../services/media_cache.dart';

class PostsScreen extends StatefulWidget {
  static const routeName = "/posts";
  const PostsScreen({super.key});

  @override
  State<PostsScreen> createState() => PostsScreenState();
}

class PostsScreenState extends State<PostsScreen> with WidgetsBindingObserver {
  final _sb = Supabase.instance.client;
  final ScrollController _scroll = ScrollController();

  // ✅ متغيرات الحالة
  bool _isMounted = false;
  bool _loading = false;
  bool _initialLoadDone = false;
  List<Map<String, dynamic>> _posts = [];
  List<Map<String, dynamic>> _cachedPosts = [];
  bool _isOnline = true;
  String _connectionError = '';
  
  String _q = "";

  bool _loadingStories = false;
  List<Map<String, dynamic>> _stories = [];

  int _incomingReqCount = 0;
  int _outgoingReqCount = 0;
  RealtimeChannel? _frRealtimeCh;

  final List<Map<String, dynamic>> _suggested = [];
  bool _loadingSuggest = false;
  int _suggestPage = 0;
  int _suggestSeed = DateTime.now().millisecondsSinceEpoch;

  RealtimeChannel? _postsRtCh;
  RealtimeChannel? _reelsRtCh;

  String? _myAvatarUrl;
  RealtimeChannel? _avatarRtCh;

  bool _pageVisible = true;

  // متغيرات عارض الريلز
  bool _showReelsCarousel = false;
  int _initialReelIndex = 0;
  List<Map<String, dynamic>> _filteredReels = [];

  // متغيرات الإضاءة الذكية
  late AmbientLightController _ambientController;
  Color _currentAmbientColor = AppColors.ambientBlue;
  double _ambientIntensity = 0.15;

  // ✅ مؤقت لتجميع تحديثات realtime
  Timer? _batchUpdateTimer;
  final Set<String> _pendingPostIds = {};
  final Set<String> _pendingReelIds = {};

  // ✅ مفتاح الكاش في SharedPreferences
  static const String _postsCacheKey = 'posts_cache_v2';

  @override
  void initState() {
    super.initState();
    _isMounted = true;
    
    WakelockPlus.enable();
    
    WidgetsBinding.instance.addObserver(this);
    ScrollCoordinator.register('posts', _scroll);

    _ambientController = AmbientLightController();
    _ambientController.initialize().then((_) {
      if (_isMounted) {
        setState(() {
          _currentAmbientColor = _ambientController.currentAmbientColor;
          _ambientIntensity = _ambientController.currentIntensity;
        });
      }
    });

    _loadCacheFromPrefs();
    _checkConnection();
    _loadInBackground();
    _loadStories();
    _loadIncomingCount();
    _loadOutgoingCount();
    _subscribeFriendRequestsRealtime();
    _loadSuggestions(reset: true);
    _subscribePostsRealtime();
    _subscribeReelsRealtime();
    _ensureMyAvatar();
    _subscribeMyAvatarRealtime();
  }

  Future<void> _loadCacheFromPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final String? cachedData = prefs.getString(_postsCacheKey);
      
      if (cachedData != null && cachedData.isNotEmpty) {
        final List<dynamic> decoded = jsonDecode(cachedData);
        final List<Map<String, dynamic>> loadedPosts = decoded
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        
        if (loadedPosts.isNotEmpty) {
          print('✅ تم تحميل الكاش من SharedPreferences: ${loadedPosts.length} منشور');
          setState(() {
            _cachedPosts = loadedPosts;
            _posts = List.from(loadedPosts);
            _initialLoadDone = true;
          });
          
          if (_posts.isNotEmpty && _posts.first['type'] == 'reel') {
            _prefetchFirstVideo();
          }
          return;
        }
      }
      print('ℹ️ لا يوجد كاش مخزن في SharedPreferences');
    } catch (e) {
      print('⚠️ خطأ في تحميل الكاش من SharedPreferences: $e');
    }
  }

  void _prefetchFirstVideo() {
    if (_posts.isEmpty || !_isMounted) return;
    
    final firstPost = _posts.first;
    if (firstPost['type'] == 'reel') {
      final mediaUrls = firstPost['media_urls'] as List?;
      if (mediaUrls != null && mediaUrls.isNotEmpty) {
        // ✅ البحث عن رابط 480p أو 240p للتسخين
        String? videoUrl;
        for (final url in mediaUrls) {
          final urlStr = url.toString().trim();
          if (urlStr.contains('_480p.mp4')) {
            videoUrl = urlStr;
            break;
          } else if (urlStr.contains('_240p.mp4')) {
            videoUrl = urlStr;
          }
        }
        if (videoUrl != null && videoUrl.isNotEmpty) {
          MediaCache.I.warmupUrl(videoUrl, seconds: 6);
        }
      }
    }
  }

  Future<void> _saveCacheToPrefs(List<Map<String, dynamic>> posts) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final String jsonData = jsonEncode(posts);
      await prefs.setString(_postsCacheKey, jsonData);
    } catch (e) {
      print('⚠️ خطأ في حفظ الكاش: $e');
    }
  }

  Future<void> _checkConnection() async {
    try {
      final connectivityResult = await Connectivity().checkConnectivity();
      final isOnline = connectivityResult != ConnectivityResult.none;
      if (_isMounted) {
        setState(() => _isOnline = isOnline);
      }
    } catch (e) {
      if (_isMounted) setState(() => _isOnline = false);
    }
  }

  Future<void> _loadInBackground() async {
    if (!_isMounted) return;
    
    try {
      PostgrestFilterBuilder qb = _sb.from('posts_with_counts_view').select(r'''
        id, author_id, author_name, author_avatar_url,
        content, media_url, media_urls, image_url, created_at, post_type,
        v_likes_count, v_comments_count, v_saves_count, v_views_count, v_shares_count,
        likes_count, comments_count, saves_count, views_count, shares_count,
        is_liked, is_saved, type
      ''');

      if (_q.trim().isNotEmpty) {
        qb = qb.ilike('content', '%${_q.trim()}%');
      }

      final rawPosts = await qb.order('created_at', ascending: false).limit(100) as List;
      
      final posts = rawPosts
          .map<Map<String, dynamic>>(
            (e) => _normalizePostMap(Map<String, dynamic>.from(e as Map)),
          )
          .toList();

PostgrestFilterBuilder rq = _sb
    .from('reels')
    .select('''
      id, author_id, author_name, author_avatar_url, caption, cover_url, thumbnail_url, created_at, like_count, comment_count, save_count, view_count, media_urls
    ''');

      if (_q.trim().isNotEmpty) {
        rq = rq.ilike('caption', '%${_q.trim()}%');
      }

      final rawReels = await rq.order('created_at', ascending: false).limit(100) as List;
      
      final reels = rawReels
          .map<Map<String, dynamic>>(
            (e) => _normalizeReelMap(Map<String, dynamic>.from(e as Map)),
          )
          .toList();

      if (!_isMounted) return;
      
      final newPosts = _mergeAndSort(posts: posts, reels: reels);
      
      _cachedPosts = List.from(newPosts);
      await _saveCacheToPrefs(_cachedPosts);
      
      setState(() {
        _posts = newPosts;
        _initialLoadDone = true;
        _isOnline = true;
        _connectionError = '';
      });

      _prefetchFirstVideo();

    } catch (e) {
      print('⚠️ خطأ في تحميل الخلفية: $e');
      if (_isMounted) {
        setState(() {
          _isOnline = false;
          _connectionError = 'فشل الاتصال بالخادم';
          _initialLoadDone = true;
        });
      }
      
      try {
        final rows = await pcs.fetchPostsWithCountsSafe(limit: 50, offset: 0);
        final filtered = (_q.trim().isEmpty)
            ? rows
            : rows.where((mm) {
                final text = ((mm['content'] ?? mm['body'] ?? mm['caption'] ?? '') as Object?)
                        ?.toString()
                        .toLowerCase() ??
                    '';
                return text.contains(_q.trim().toLowerCase());
              }).toList();
        if (!_isMounted) return;
        
        final newPosts = filtered
            .map((e) => _normalizePostMap(Map<String, dynamic>.from(e as Map)))
            .toList();
            
        _cachedPosts = List.from(newPosts);
        await _saveCacheToPrefs(_cachedPosts);
        
        setState(() {
          _posts = newPosts;
          _initialLoadDone = true;
        });
        
        _prefetchFirstVideo();
      } catch (err) {
        print('⚠️ Error in fallback: $err');
      }
    }
  }

  Future<void> _refreshAll() async {
    if (!_isMounted) return;
    
    await _loadInBackground();
    await _loadStories();
    await _loadSuggestions(reset: true);
    await _loadIncomingCount();
    await _loadOutgoingCount();
    await _ensureMyAvatar();
    
    if (_isMounted) {
      setState(() {
        _currentAmbientColor = _ambientController.currentAmbientColor;
        _ambientIntensity = _ambientController.currentIntensity;
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_isMounted) return;
    
    if (state == AppLifecycleState.resumed) {
      if (_pageVisible) {
        setState(() => _pageVisible = true);
        WakelockPlus.enable();
      }
    } else if (state == AppLifecycleState.inactive || state == AppLifecycleState.paused) {
      if (_pageVisible) {
        setState(() => _pageVisible = false);
      }
      WakelockPlus.disable();
    }
  }

  @override
  void dispose() {
    _isMounted = false;
    WakelockPlus.disable();
    _batchUpdateTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    ScrollCoordinator.unregister('posts', _scroll);
    _scroll.dispose();
    
    if (_frRealtimeCh != null) {
      _sb.removeChannel(_frRealtimeCh!);
      _frRealtimeCh = null;
    }
    if (_postsRtCh != null) {
      _sb.removeChannel(_postsRtCh!);
      _postsRtCh = null;
    }
    if (_reelsRtCh != null) {
      _sb.removeChannel(_reelsRtCh!);
      _reelsRtCh = null;
    }
    if (_avatarRtCh != null) {
      _sb.removeChannel(_avatarRtCh!);
      _avatarRtCh = null;
    }
    super.dispose();
  }

  void _scheduleBatchUpdate() {
    _batchUpdateTimer?.cancel();
    _batchUpdateTimer = Timer(const Duration(milliseconds: 500), () {
      if (!_isMounted) return;
      
      for (final postId in _pendingPostIds) {
        _reloadPostById(postId);
      }
      
      for (final reelId in _pendingReelIds) {
        _reloadReelById(reelId);
      }
      
      _pendingPostIds.clear();
      _pendingReelIds.clear();
    });
  }

  void _openReelsCarousel(int postIndex) {
    if (!_isMounted) return;
    
    final reels = _posts.where((post) => post['type'] == 'reel').toList();
    
    final reelIndex = reels.indexWhere((reel) {
      final originalIndex = _posts.indexWhere((p) => p['id'] == reel['id']);
      return originalIndex == postIndex;
    });

    if (reelIndex != -1) {
      setState(() {
        _filteredReels = reels;
        _initialReelIndex = reelIndex;
        _showReelsCarousel = true;
      });
    }
  }

  // ===== Helper Functions =====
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

  String normalizeMediaUrl(dynamic raw) {
    if (raw == null) return '';
    var t = raw.toString().trim();
    if (t.isEmpty) return t;
    try {
      final d = jsonDecode(t);
      if (d is List && d.isNotEmpty && d.first is String) t = d.first as String;
      else if (d is String) t = d;
    } catch (_) {}
    t = t.replaceAll('[', '').replaceAll(']', '').replaceAll('"', '').trim();
    t = _preferHls(t);
    return t;
  }

  List<String> normalizeMediaUrlsList(dynamic raw) {
    if (raw == null) return const [];
    if (raw is List) {
      return raw.map((e) => normalizeMediaUrl(e)).where((s) => s.isNotEmpty).toList();
    }
    final s = raw.toString().trim();
    if (s.isEmpty) return const [];
    try {
      final d = jsonDecode(s);
      if (d is List) {
        return d.map((e) => normalizeMediaUrl(e)).where((x) => x.isNotEmpty).toList();
      }
      if (d is String) return [normalizeMediaUrl(d)];
    } catch (_) {
      return s.split(',').map((e) => normalizeMediaUrl(e)).where((x) => x.isNotEmpty).toList();
    }
    return const [];
  }

  bool _looksLikeVideo(String url) {
    if (url.isEmpty) return false;
    final lcUrl = url.toLowerCase();
    return lcUrl.endsWith('.mp4') ||
           lcUrl.endsWith('.webm') ||
           lcUrl.endsWith('.m3u8') ||
           lcUrl.contains('/hls/') ||
           lcUrl.contains('videodelivery.net') ||
           lcUrl.contains('/video') ||
           lcUrl.contains('.mov');
  }

  String? _readAvatarFromUserProvider({bool watch = false}) {
    final up = watch ? context.watch<UserProvider>() as dynamic : context.read<UserProvider>() as dynamic;

    String? pick(dynamic v) {
      if (v == null) return null;
      final s = v.toString().trim();
      return s.isEmpty ? null : s;
    }

    try { final v = pick(up.avatarUrl); if (v != null) return v; } catch (_) {}
    try { final v = pick(up.avatarURL); if (v != null) return v; } catch (_) {}
    try { final v = pick(up.avatar_url); if (v != null) return v; } catch (_) {}
    try { final v = pick(up.avatar); if (v != null) return v; } catch (_) {}
    try { final v = pick(up.photoUrl); if (v != null) return v; } catch (_) {}
    try { final v = pick(up.imageUrl); if (v != null) return v; } catch (_) {}

    try {
      final p = up.profile;
      if (p is Map) {
        final v = pick(p['avatar_url'] ?? p['avatar'] ?? p['photoUrl'] ?? p['imageUrl']);
        if (v != null) return v;
      }
    } catch (_) {}
    try {
      final me = up.user ?? up.me ?? up.currentUser ?? up.data;
      if (me is Map) {
        final v = pick(me['avatar_url'] ?? me['avatar'] ?? me['photoUrl'] ?? me['imageUrl']);
        if (v != null) return v;
      }
    } catch (_) {}

    final meta = _sb.auth.currentUser?.userMetadata ?? {};
    return pick(meta['avatar_url'] ?? meta['avatar'] ?? meta['photoUrl'] ?? meta['imageUrl']);
  }

  Future<void> _ensureMyAvatar() async {
    if (!_isMounted) return;
    try {
      final v = _readAvatarFromUserProvider(watch: false);
      if (v != null && v.isNotEmpty) {
        if (_isMounted) setState(() => _myAvatarUrl = v);
        return;
      }
    } catch (_) {}

    final me = _sb.auth.currentUser?.id;
    if (me == null || me.isEmpty) return;
    try {
      final rows = await _sb.from('profiles').select('avatar_url').eq('id', me).limit(1);
      if (rows is List && rows.isNotEmpty) {
        final url = (rows.first['avatar_url'] ?? '').toString();
        if (url.isNotEmpty && _isMounted) {
          setState(() => _myAvatarUrl = url);
        }
      }
    } catch (_) {}
  }

  void _subscribeMyAvatarRealtime() {
    final me = _sb.auth.currentUser?.id;
    if (me == null) return;
    _avatarRtCh = _sb
        .channel('profile_avatar_live')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'profiles',
          callback: (payload) {
            if (!_isMounted) return;
            final newRow = payload.newRecord;
            if (newRow == null) return;
            final id = (newRow['id'] ?? '').toString();
            if (id != me) return;
            final newAvatar = (newRow['avatar_url'] ?? '').toString();
            if (newAvatar.isNotEmpty && _isMounted) {
              setState(() => _myAvatarUrl = newAvatar);
            }
          },
        )
        .subscribe();
  }

  Map<String, dynamic> _normalizePostMap(Map<String, dynamic> e) {
    final m = Map<String, dynamic>.from(e);
    int _int(dynamic v) =>
        v == null ? 0 : (v is int ? v : (v is num ? v.toInt() : (int.tryParse('$v') ?? 0)));

    m['likes_count']    = _int(m['likes_count']    ?? m['v_likes_count']);
    m['comments_count'] = _int(m['comments_count'] ?? m['v_comments_count']);
    m['saves_count']    = _int(m['saves_count']    ?? m['v_saves_count']);
    m['views_count']    = _int(m['views_count']    ?? m['v_views_count']);
    m['shares_count']   = _int(m['shares_count']   ?? m['v_shares_count']);

    m['media_url'] = normalizeMediaUrl(m['media_url'] ?? m['image_url']);
    
    final mediaUrls = normalizeMediaUrlsList(m['media_urls']);
    if (mediaUrls.isNotEmpty) {
      m['media_urls'] = mediaUrls;
      if ((m['media_url'] as String?)?.isEmpty ?? true) {
        m['media_url'] = mediaUrls.first;
      }
    }

    final incomingType = (m['type'] ?? m['post_type'] ?? '').toString().toLowerCase();
    
    final mediaUrlsList = m['media_urls'] as List?;
    final hasVideoInMediaUrls = mediaUrlsList != null && 
        mediaUrlsList.isNotEmpty && 
        mediaUrlsList.length > 1 && 
        _looksLikeVideo(mediaUrlsList[1].toString());
    
    if (incomingType == 'reel' || hasVideoInMediaUrls) {
      m['type'] = 'reel';
      m['is_reel_embed'] = true;
      
      m['poster_url'] = normalizeMediaUrl(
        (m['media_urls'] as List?)?.firstOrNull?.toString() ??
        m['poster_url'] ?? m['cover_url'] ?? m['thumbnail_url'] ?? 
        m['media_url'] ?? m['image_url']
      );
    } else {
      m['type'] = 'post';
      m['poster_url'] = normalizeMediaUrl(m['media_url'] ?? m['image_url']);
    }

    final content = (m['content'] ?? m['caption'] ?? '').toString();
    m['content'] = content;
    if ((m['caption'] ?? '').toString().isEmpty) {
      m['caption'] = content;
    }

    return m;
  }

// ✅ دالة محسنة لتحويل الريلز مع الحفاظ على روابط الجودة وجلب اسم المستخدم
Map<String, dynamic> _normalizeReelMap(Map<String, dynamic> r) {
  final rid = (r['id'] ?? r['reel_id'] ?? '').toString();
  final created = (r['created_at'] ?? DateTime.now().toIso8601String()).toString();
  
  final coverRaw = (r['cover_url'] ?? r['thumbnail_url'] ?? r['poster_url'] ?? r['image_url'] ?? r['media_url'] ?? '');
  final cover = normalizeMediaUrl(coverRaw);
  
  final caption = (r['caption'] ?? r['content'] ?? '').toString();
  
  // ✅ الحصول على جميع روابط الوسائط
  final mediaUrls = normalizeMediaUrlsList(r['media_urls']);
  
  // ✅ البحث عن روابط الفيديو بجودات مختلفة
  String? videoUrl240p;
  String? videoUrl480p;
  String? videoUrl720p;
  
  for (final url in mediaUrls) {
    final urlStr = url.toLowerCase();
    if (urlStr.contains('_240p.mp4')) {
      videoUrl240p = url;
    } else if (urlStr.contains('_480p.mp4')) {
      videoUrl480p = url;
    } else if (urlStr.contains('_720p.mp4')) {
      videoUrl720p = url;
    }
  }
  
  // ✅ بناء قائمة media_urls مع الاحتفاظ بكل الروابط
  final List<String> finalMediaUrls = [];
  
  // إضافة الصورة المصغرة إذا وجدت
  if (cover.isNotEmpty && !_looksLikeVideo(cover)) {
    finalMediaUrls.add(cover);
  }
  
  // ✅ إضافة روابط الفيديو بجودات مختلفة (240p أولاً ثم 480p)
  if (videoUrl240p != null) {
    finalMediaUrls.add(videoUrl240p);
  }
  if (videoUrl480p != null) {
    finalMediaUrls.add(videoUrl480p);
  }
  if (videoUrl720p != null) {
    finalMediaUrls.add(videoUrl720p);
  }
  
  // إذا لم نجد روابط جودة محددة، نضيف أي رابط فيديو موجود
  if (videoUrl240p == null && videoUrl480p == null && videoUrl720p == null) {
    for (final url in mediaUrls) {
      if (_looksLikeVideo(url)) {
        finalMediaUrls.add(url);
        break;
      }
    }
  }
  
  // إذا كانت القائمة فارغة، نضيف الصورة فقط
  if (finalMediaUrls.isEmpty && cover.isNotEmpty) {
    finalMediaUrls.add(cover);
  }
  
  // ✅ الحصول على اسم المستخدم وصورته - مهم جداً
  final String authorName = (r['author_name'] ?? '').toString().isNotEmpty
      ? (r['author_name'] ?? '').toString()
      : (r['name'] ?? '').toString();
  
  final String authorAvatar = (r['author_avatar_url'] ?? '').toString().isNotEmpty
      ? (r['author_avatar_url'] ?? '').toString()
      : (r['avatar_url'] ?? '').toString();
  
  return {
    'id': 'reel:$rid',
    'type': 'reel',
    'is_reel_embed': true,
    'reel_id': rid,
    'created_at': created,
    'author_id': (r['author_id'] ?? '').toString(),
    'author_name': authorName.isNotEmpty ? authorName : 'مستخدم',  // ✅ استخدام الاسم الحقيقي
    'author_avatar_url': authorAvatar,
    'caption': caption,
    'content': caption,
    'media_url': cover,
    'image_url': cover,
    'poster_url': cover,
    'thumbnail_url': cover,
    'media_urls': finalMediaUrls,
    
    // ✅ إضافة روابط الجودة بشكل منفصل لسهولة الوصول
    'video_url_240p': videoUrl240p,
    'video_url_480p': videoUrl480p,
    'video_url_720p': videoUrl720p,
    
    'likes_count': (r['like_count'] as num?)?.toInt() ?? 0,
    'comments_count': (r['comment_count'] as num?)?.toInt() ?? 0,
    'saves_count': (r['save_count'] as num?)?.toInt() ?? 0,
    'views_count': (r['view_count'] as num?)?.toInt() ?? 0,
    'is_liked': null,
    'is_saved': null,
    'media': const <String>[],
  };
}

  int _compareByCreatedAt(Map<String, dynamic> a, Map<String, dynamic> b) {
    DateTime parse(dynamic v) => DateTime.tryParse('$v') ?? DateTime.fromMillisecondsSinceEpoch(0);
    final ad = parse(a['created_at'] ?? a['createdAt']);
    final bd = parse(b['created_at'] ?? b['createdAt']);
    final c = bd.compareTo(ad);
    if (c != 0) return c;
    final aid = (a['id'] ?? a['reel_id'] ?? '').toString();
    final bid = (b['id'] ?? b['reel_id'] ?? '').toString();
    return bid.compareTo(aid);
  }

List<Map<String, dynamic>> _mergeAndSort({
  required List<Map<String, dynamic>> posts,
  required List<Map<String, dynamic>> reels,
}) {
  final all = <Map<String, dynamic>>[
    ...posts.map(_normalizePostMap),  // ✅ استخدم _normalizePostMap بدلاً من _normalizePostRow
    ...reels.map(_normalizeReelMap),
  ];
  all.sort(_compareByCreatedAt);
  return all;
}

  Future<void> _loadStories() async {
    if (!_isMounted) return;
    setState(() => _loadingStories = true);

    List rows = [];
    try {
      rows = await _sb
          .from('stories_view')
          .select('id,user_id,user_name,user_avatar_url,image_url,media_url,created_at')
          .order('created_at', ascending: false)
          .limit(30);
    } catch (_) {
      try {
        rows = await _sb
            .from('stories')
            .select('id,user_id,image_url,media_url,created_at')
            .order('created_at', ascending: false)
            .limit(30);
      } catch (_) {
        rows = [];
      }
    }

    if (!_isMounted) return;
    setState(() {
      _stories = rows.map<Map<String, dynamic>>((e) => Map<String, dynamic>.from(e as Map)).toList();
      _loadingStories = false;
    });
  }

  Future<void> _loadIncomingCount() async {
    final me = _sb.auth.currentUser?.id;
    if (me == null || !_isMounted) return;
    try {
      final rows = await _sb
          .from('friend_requests')
          .select('id')
          .eq('receiver_id', me)
          .eq('status', 'pending');
      final c = (rows as List).length;
      if (_isMounted) setState(() => _incomingReqCount = c);
    } catch (_) {}
  }

  Future<void> _loadOutgoingCount() async {
    final me = _sb.auth.currentUser?.id;
    if (me == null || !_isMounted) return;
    try {
      final rows = await _sb
          .from('friend_requests')
          .select('id')
          .eq('sender_id', me)
          .eq('status', 'pending');
      final c = (rows as List).length;
      if (_isMounted) setState(() => _outgoingReqCount = c);
    } catch (_) {}
  }

  void _subscribeFriendRequestsRealtime() {
    final me = _sb.auth.currentUser?.id;
    if (me == null) return;
    _frRealtimeCh = _sb
        .channel('posts_friend_requests_badge')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'friend_requests',
          callback: (payload) {
            _loadIncomingCount();
            _loadOutgoingCount();
          },
        )
        .subscribe();
  }

  void _subscribePostsRealtime() {
    _postsRtCh = _sb
        .channel('posts_live')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'posts',
          callback: (payload) async {
            if (!_isMounted) return;
            final t = payload.eventType;
            final newRow = payload.newRecord;
            final oldRow = payload.oldRecord;
            if (t == 'INSERT' && newRow != null) {
              final pid = (newRow['id'] ?? '').toString();
              _pendingPostIds.add(pid);
              _scheduleBatchUpdate();
              return;
            }
            if (t == 'UPDATE' && newRow != null) {
              final pid = (newRow['id'] ?? '').toString();
              _pendingPostIds.add(pid);
              _scheduleBatchUpdate();
              return;
            }
            if (t == 'DELETE' && oldRow != null) {
              final pid = (oldRow['id'] ?? '').toString();
              if (_isMounted) {
                setState(() {
                  _posts.removeWhere((e) => (e['id'] ?? '').toString() == pid);
                  _cachedPosts.removeWhere((e) => (e['id'] ?? '').toString() == pid);
                });
                _saveCacheToPrefs(_cachedPosts);
              }
            }
          },
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'likes',
          callback: (payload) async {
            if (!_isMounted) return;
            final row = payload.newRecord ?? payload.oldRecord;
            final pid = (row?['post_id'] ?? row?['pid'] ?? '').toString();
            if (pid.isNotEmpty) {
              _pendingPostIds.add(pid);
              _scheduleBatchUpdate();
            }
          },
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'post_likes',
          callback: (payload) async {
            if (!_isMounted) return;
            final row = payload.newRecord ?? payload.oldRecord;
            final pid = (row?['post_id'] ?? row?['pid'] ?? '').toString();
            if (pid.isNotEmpty) {
              _pendingPostIds.add(pid);
              _scheduleBatchUpdate();
            }
          },
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'comments',
          callback: (payload) async {
            if (!_isMounted) return;
            final row = payload.newRecord ?? payload.oldRecord;
            final pid = (row?['post_id'] ?? row?['pid'] ?? '').toString();
            if (pid.isNotEmpty) {
              _pendingPostIds.add(pid);
              _scheduleBatchUpdate();
            }
          },
        )
        .subscribe();
  }

  void _subscribeReelsRealtime() {
    _reelsRtCh = _sb
        .channel('reels_live_for_feed')
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'public',
          table: 'reels',
          callback: (payload) async {
            if (!_isMounted) return;
            final row = payload.newRecord;
            if (row == null) return;
            final normalized = _normalizeReelMap(row);
            final reelStableId = (normalized['id'] ?? '').toString();
            if (reelStableId.isEmpty) return;
            final exists = _posts.any((e) => (e['id'] ?? '').toString() == reelStableId);
            if (exists) return;
            if (!_isMounted) return;
            setState(() {
              _posts = [..._posts, normalized]..sort(_compareByCreatedAt);
              _cachedPosts = [..._cachedPosts, normalized]..sort(_compareByCreatedAt);
            });
            _saveCacheToPrefs(_cachedPosts);
          },
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.update,
          schema: 'public',
          table: 'reels',
          callback: (payload) async {
            if (!_isMounted) return;
            final row = payload.newRecord;
            final rid = (row?['id'] ?? '').toString();
            if (rid.isNotEmpty) {
              _pendingReelIds.add(rid);
              _scheduleBatchUpdate();
            }
          },
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.delete,
          schema: 'public',
          table: 'reels',
          callback: (payload) async {
            if (!_isMounted) return;
            final old = payload.oldRecord;
            final rid = (old?['id'] ?? '').toString();
            final stableId = 'reel:$rid';
            if (_isMounted) {
              setState(() {
                _posts.removeWhere((e) => (e['id'] ?? '').toString() == stableId);
                _cachedPosts.removeWhere((e) => (e['id'] ?? '').toString() == stableId);
              });
              _saveCacheToPrefs(_cachedPosts);
            }
          },
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'reel_likes',
          callback: (p) async {
            if (!_isMounted) return;
            final rid = (p.newRecord?['reel_id'] ?? p.oldRecord?['reel_id'] ?? '').toString();
            if (rid.isNotEmpty) {
              _pendingReelIds.add(rid);
              _scheduleBatchUpdate();
            }
          },
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'reels_likes',
          callback: (p) async {
            if (!_isMounted) return;
            final rid = (p.newRecord?['reel_id'] ?? p.oldRecord?['reel_id'] ?? '').toString();
            if (rid.isNotEmpty) {
              _pendingReelIds.add(rid);
              _scheduleBatchUpdate();
            }
          },
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'likes_reels',
          callback: (p) async {
            if (!_isMounted) return;
            final rid = (p.newRecord?['reel_id'] ?? p.oldRecord?['reel_id'] ?? '').toString();
            if (rid.isNotEmpty) {
              _pendingReelIds.add(rid);
              _scheduleBatchUpdate();
            }
          },
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'reel_comments',
          callback: (p) async {
            if (!_isMounted) return;
            final rid = (p.newRecord?['reel_id'] ?? p.oldRecord?['reel_id'] ?? '').toString();
            if (rid.isNotEmpty) {
              _pendingReelIds.add(rid);
              _scheduleBatchUpdate();
            }
          },
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'reels_comments',
          callback: (p) async {
            if (!_isMounted) return;
            final rid = (p.newRecord?['reel_id'] ?? p.oldRecord?['reel_id'] ?? '').toString();
            if (rid.isNotEmpty) {
              _pendingReelIds.add(rid);
              _scheduleBatchUpdate();
            }
          },
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'comments_reels',
          callback: (p) async {
            if (!_isMounted) return;
            final rid = (p.newRecord?['reel_id'] ?? p.oldRecord?['reel_id'] ?? '').toString();
            if (rid.isNotEmpty) {
              _pendingReelIds.add(rid);
              _scheduleBatchUpdate();
            }
          },
        )
        .subscribe();
  }

  Future<void> _loadSuggestions({bool reset = false, bool append = false}) async {
    if (_loadingSuggest || !_isMounted) return;
    final me = _sb.auth.currentUser?.id;
    if (me == null) return;

    setState(() => _loadingSuggest = true);
    try {
      if (reset) {
        _suggestPage = 0;
        _suggested.clear();
        _suggestSeed = DateTime.now().millisecondsSinceEpoch;
      }

      final limit = 20;
      final offset = _suggestPage * limit;

      final List pendRows = await _sb
          .from('friend_requests')
          .select('sender_id,receiver_id,status')
          .or('sender_id.eq.$me,receiver_id.eq.$me')
          .eq('status', 'pending');

      final Set<String> pendingWithMe = {};
      for (final r in pendRows) {
        final s = (r['sender_id'] ?? '').toString();
        final rc = (r['receiver_id'] ?? '').toString();
        if (s == me && rc.isNotEmpty) pendingWithMe.add(rc);
        if (rc == me && s.isNotEmpty) pendingWithMe.add(s);
      }

      List rows;

      try {
        final rpc = await _sb.rpc('suggest_people', params: {
          'viewer_id': me,
          'limit_count': limit,
          'offset_count': offset,
        });
        rows = (rpc as List?) ?? [];
        rows = rows
            .where((e) => !pendingWithMe.contains((e['id'] ?? e['user_id'] ?? '').toString()))
            .toList();
      } catch (_) {
        final profs = await _sb
            .from('profiles')
            .select('id,name,full_name,avatar_url,created_at')
            .neq('id', me)
            .order('created_at', ascending: false)
            .range(offset, offset + limit - 1);

        final frA =
            await _sb.from('friends').select('user_a,user_b').or('user_a.eq.$me,user_b.eq.$me');
        final Set<String> myFriends = {};
        for (final f in (frA as List)) {
          final a = (f['user_a'] ?? '').toString();
          final b = (f['user_b'] ?? '').toString();
          if (a == me && b.isNotEmpty) myFriends.add(b);
          if (b == me && a.isNotEmpty) myFriends.add(a);
        }

        rows = <Map<String, dynamic>>[];
        for (final p in (profs as List)) {
          final pid = (p['id'] ?? '').toString();
          if (pid.isEmpty) continue;
          if (myFriends.contains(pid)) continue;
          if (pendingWithMe.contains(pid)) continue;

          int mutuals = 0;
          try {
            final frX = await _sb
                .from('friends')
                .select('user_a,user_b')
                .or('user_a.eq.$pid,user_b.eq.$pid');
            final Set<String> theirs = {};
            for (final f in (frX as List)) {
              final a = (f['user_a'] ?? '').toString();
              final b = (f['user_b'] ?? '').toString();
              if (a.isNotEmpty) theirs.add(a);
              if (b.isNotEmpty) theirs.add(b);
            }
            mutuals = theirs.intersection(myFriends).length;
          } catch (_) {}
          final name = (() {
            final n = (p['name'] ?? p['full_name'] ?? '')?.toString().trim() ?? '';
            return n.isEmpty ? 'مستخدم' : n;
          })();

          rows.add({
            'id': pid,
            'name': name,
            'avatar_url': p['avatar_url'],
            'mutual_count': mutuals,
          });
        }

        rows.sort((a, b) =>
            ((b['mutual_count'] ?? 0) as int).compareTo((a['mutual_count'] ?? 0) as int));
      }

      if (rows.isNotEmpty) {
        _suggested.addAll(rows.map((e) => Map<String, dynamic>.from(e as Map)));
        _suggestPage += 1;
        _shuffleSuggestions();
      }
    } catch (_) {
    } finally {
      if (_isMounted) setState(() => _loadingSuggest = false);
    }
  }

  void _shuffleSuggestions() {
    if (_suggested.isEmpty) return;
    final rand = Random(_suggestSeed);
    _suggested.shuffle(rand);
  }

  void _openProfile(String uid) {
    if (uid.isEmpty || !_isMounted) return;
    Navigator.of(context).pushNamed('/profile', arguments: uid).catchError((_) {
      Navigator.of(context).pushNamed('/profiles', arguments: uid).catchError((_) {});
    });
  }

  Future<void> _sendFriendAndRemove(String otherId, {VoidCallback? afterLocalRemove}) async {
    final me = _sb.auth.currentUser?.id;
    if (me == null) {
      _snack('يلزم تسجيل الدخول');
      return;
    }

    if (_isMounted) {
      setState(() {
        _suggested.removeWhere((e) => (e['id'] ?? '').toString() == otherId);
      });
    }
    afterLocalRemove?.call();

    try {
      try {
        final fp = context.read<FriendsProvider>();
        await fp.sendFriendRequest(otherId);
      } catch (_) {
        await _sb.from('friend_requests').insert({
          'sender_id': me,
          'receiver_id': otherId,
          'status': 'pending',
          'created_at': DateTime.now().toUtc().toIso8601String(),
        });
      }
      _snack('تم إرسال طلب الصداقة');
    } catch (e) {
      _snack('تعذّر إرسال الطلب: $e');
    }
  }

  Future<void> _addStory() async {
    _snack('إنشاء قصة… اربطه بشاشتك');
  }

  void _openFriendRequests() {
    if (!_isMounted) return;
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const FriendRequestsScreen()),
    );
  }

  Widget _buildStoriesRow() {
    return SizedBox(
      height: 180,
      child: ListView.separated(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        scrollDirection: Axis.horizontal,
        itemBuilder: (_, i) => _CreateStoryCircle(avatarUrl: _myAvatarUrl, onCreate: _addStory),
        separatorBuilder: (_, __) => const SizedBox(width: 12),
        itemCount: 1,
      ),
    );
  }

  void _openSearch() async {
    final res = await showSearch<String?>(
      context: context,
      delegate: _PostSearchDelegate(initial: _q),
    );
    if (res != null && _isMounted) {
      setState(() => _q = res);
      await _loadInBackground();
    }
  }

  void _clearSearch() async {
    if (_q.isEmpty || !_isMounted) return;
    setState(() => _q = "");
    await _loadInBackground();
  }

  Widget _topIconsBar() {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: _Glass(
        radius: 22,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Column(
          children: [
            Text(
              "Vinto Book",
              style: GoogleFonts.poppins(
                fontSize: 22,
                fontWeight: FontWeight.w600,
                color: AppColors.textPrimary,
              ),
            ).animate().fadeIn(duration: 600.ms).slideY(begin: -0.1, end: 0),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                _AmbientButton(
                  icon: Icons.swap_horiz,
                  onPressed: _refreshAll,
                ),
                _AmbientButton(
                  icon: Icons.people,
                  onPressed: _openFriendRequests,
                ),
                Consumer<NotificationsProvider>(
                  builder: (context, np, _) {
                    final unread = np.unreadCount;
                    return Stack(
                      clipBehavior: Clip.none,
                      children: [
                        _AmbientButton(
                          icon: Icons.notifications,
                          onPressed: () => Navigator.of(context).pushNamed('/notifications'),
                        ),
                        if (unread > 0)
                          Positioned(
                            right: 2, 
                            top: 2, 
                            child: _BadgeCount(count: unread),
                          ),
                      ],
                    );
                  },
                ),
                _AmbientButton(
                  icon: Icons.search,
                  onPressed: _openSearch,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openComposer() async {
    final created = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const CreatePostSheet(),
    );
    if (created == true && _isMounted) {
      await _loadInBackground();
      try { final provider = context.read<pp.PostsProvider>(); final _ = provider; } catch (_) {}
    }
  }

  Future<void> _openReelUploader() async {
    final res = await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const ReelUploaderScreen()),
    );
    if (res is Map && _isMounted) {
      final reelId = (res['reel_id'] ?? '').toString();
      final created = res['created'] == true;
      final updated = res['updated'] == true;
      if (reelId.isNotEmpty) {
        await _insertInlineReelById(reelId);
        _snack(created
            ? 'تم نشر الريل — أُضيف في مكانه حسب التاريخ.'
            : (updated ? 'تم تحديث الريل — تم تحديث الخلاصة.' : 'تمت العملية.'));
        _reloadReelById(reelId);
        return;
      }
      if (created == true || updated == true) {
        _snack('تمت العملية بنجاح.');
        _loadInBackground();
        return;
      }
    } else if (res == true && _isMounted) {
      _snack('تم نشر الريل — سيظهر في الخلاصة تلقائيًا.');
      _loadInBackground();
    }
  }

  void _openReel(String reelId) {
    if (!_isMounted) return;
    Navigator.of(context)
        .pushNamed('/reels', arguments: {'reelId': reelId})
        .catchError((_) {});
  }

  Future<Map<String, dynamic>?> _fetchReelById(String reelId) async {
    try {
      final rows = await _sb
          .from('reels')
          .select(
              'id, author_id, caption, cover_url, thumbnail_url, created_at, like_count, comment_count, save_count, view_count, media_urls')
          .eq('id', reelId)
          .limit(1);
      if (rows is List && rows.isNotEmpty) {
        final r = Map<String, dynamic>.from(rows.first as Map);
        return _normalizeReelMap(r);
      }
    } catch (_) {}
    return null;
  }

  Future<void> _insertInlineReel(Map<String, dynamic> reel) async {
    final id = (reel['id'] ?? '').toString();
    if (id.isEmpty || !_isMounted) return;

    final exists = _posts.any((e) => (e['id'] ?? '').toString() == id);
    if (exists) return;

    setState(() {
      _posts = [..._posts, reel]..sort(_compareByCreatedAt);
      _cachedPosts = [..._cachedPosts, reel]..sort(_compareByCreatedAt);
    });
    
    _saveCacheToPrefs(_cachedPosts);
  }

  Future<void> _insertInlineReelById(String reelId) async {
    final reel = await _fetchReelById(reelId);
    if (reel != null && _isMounted) {
      await _insertInlineReel(reel);
    }
  }

  Future<void> _reloadPostById(String? postId) async {
    if (postId == null || postId.isEmpty || !_isMounted) return;
    try {
      final rows = await _sb
          .from('posts_with_counts_view')
          .select(r'''
            id, author_id, author_name, author_avatar_url,
            content, media_url, media_urls, image_url, created_at, post_type,
            v_likes_count, v_comments_count, v_saves_count, v_views_count, v_shares_count,
            likes_count, comments_count, saves_count, views_count, shares_count,
            is_liked, is_saved, type
          ''')
          .eq('id', postId)
          .limit(1);

      if (rows is List && rows.isNotEmpty && _isMounted) {
        final m = Map<String, dynamic>.from(rows.first as Map);
        final n = _normalizePostMap(m);

        final idx = _posts.indexWhere((e) => (e['id'] ?? '').toString() == postId);
        if (idx != -1) {
          setState(() => _posts[idx] = n);
          final cacheIdx = _cachedPosts.indexWhere((e) => (e['id'] ?? '').toString() == postId);
          if (cacheIdx != -1) _cachedPosts[cacheIdx] = n;
          _saveCacheToPrefs(_cachedPosts);
        }
      }
    } catch (_) {}
  }

  Future<void> _reloadReelById(String? reelId) async {
    if (reelId == null || reelId.isEmpty || !_isMounted) return;
    try {
      final rows = await _sb
          .from('reels')
          .select('''
            id, author_id, caption, cover_url, thumbnail_url, created_at, 
            like_count, comment_count, save_count, view_count,
            media_urls
          ''')
          .eq('id', reelId)
          .limit(1);
      if (rows is List && rows.isNotEmpty && _isMounted) {
        final m = _normalizeReelMap(Map<String, dynamic>.from(rows.first as Map));
        final stableId = 'reel:$reelId';
        final i = _posts.indexWhere((e) => (e['id'] ?? '').toString() == stableId);
        if (i != -1) {
          setState(() => _posts[i] = m);
          final cacheIdx = _cachedPosts.indexWhere((e) => (e['id'] ?? '').toString() == stableId);
          if (cacheIdx != -1) _cachedPosts[cacheIdx] = m;
          _saveCacheToPrefs(_cachedPosts);
        } else if (_isMounted) {
          setState(() {
            _posts = [..._posts, m]..sort(_compareByCreatedAt);
            _cachedPosts = [..._cachedPosts, m]..sort(_compareByCreatedAt);
          });
          _saveCacheToPrefs(_cachedPosts);
        }
      } else {
        final stableId = 'reel:$reelId';
        if (_isMounted) {
          setState(() {
            _posts.removeWhere((e) => (e['id'] ?? '').toString() == stableId);
            _cachedPosts.removeWhere((e) => (e['id'] ?? '').toString() == stableId);
          });
          _saveCacheToPrefs(_cachedPosts);
        }
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: Stack(
          children: [
            // الخلفية المتدرجة مع الإضاءة الذكية
            Container(
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Color(0xFF0E0F13),
                    Color(0xFF12141A),
                    Color(0xFF0A0B0F),
                  ],
                ),
              ),
              child: Stack(
                children: [
                  Positioned.fill(
                    child: IgnorePointer(
                      child: AnimatedContainer(
                        duration: const Duration(seconds: 30),
                        curve: Curves.easeInOut,
                        child: Center(
                          child: Container(
                            width: 500,
                            height: 500,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: _currentAmbientColor.withOpacity(_ambientIntensity * 0.3),
                              boxShadow: [
                                BoxShadow(
                                  color: _currentAmbientColor.withOpacity(_ambientIntensity * 0.5),
                                  blurRadius: 120,
                                  spreadRadius: 60,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            
            SafeArea(
              child: NestedScrollView(
                controller: _scroll,
                headerSliverBuilder: (ctx, inner) => [
                  SliverToBoxAdapter(
                    child: Column(
                      children: [
                        const SizedBox(height: 8),
                        _topIconsBar(),
                        const SizedBox(height: 20),
                        _GlassInput(
                          avatarUrl: _myAvatarUrl,
                          onTap: _openComposer,
                        ),
                        const SizedBox(height: 16),
                        _ReelsButton(onTap: _openReelUploader),
                        const SizedBox(height: 20),
                        _loadingStories
                            ? SizedBox(
                                height: 180,
                                child: Center(
                                  child: CircularProgressIndicator(
                                    color: AppColors.ambientBlue,
                                  ),
                                ),
                              )
                            : _buildStoriesRow(),
                      ],
                    ),
                  ),
                ],
                body: VisibilityDetector(
                  key: const Key('posts-page-visible'),
                  onVisibilityChanged: (info) {
                    final v = info.visibleFraction > 0.0;
                    if (v != _pageVisible && _isMounted) {
                      setState(() => _pageVisible = v);
                    }
                  },
                  child: RefreshIndicator(
                    onRefresh: _refreshAll,
                    color: AppColors.ambientBlue,
                    backgroundColor: AppColors.bgSecondary,
                    child: 
                      (_cachedPosts.isNotEmpty && _posts.isEmpty) 
                          ? ListView.separated(
                              padding: const EdgeInsets.only(top: 12, bottom: 12),
                              itemCount: _cachedPosts.length,
                              itemBuilder: (ctx, i) => _buildPostItem(_cachedPosts[i], i),
                              separatorBuilder: (_, __) => const _FeedSeparator(),
                            )
                          : (_loading && !_initialLoadDone)
                              ? Center(
                                  child: CircularProgressIndicator(
                                    color: AppColors.ambientBlue,
                                  ),
                                )
                              : (!_pageVisible)
                                  ? ListView(
                                      padding: const EdgeInsets.only(top: 12, bottom: 12),
                                      children: const [],
                                    )
                                  : (_posts.isEmpty)
                                      ? Center(
                                          child: Column(
                                            mainAxisAlignment: MainAxisAlignment.center,
                                            children: [
                                              Icon(
                                                _isOnline ? Icons.inbox : Icons.wifi_off,
                                                size: 60,
                                                color: AppColors.textSecondary,
                                              ),
                                              const SizedBox(height: 16),
                                              Text(
                                                _isOnline 
                                                    ? 'لا توجد منشورات بعد' 
                                                    : (_cachedPosts.isEmpty 
                                                        ? 'لا توجد منشورات مخزنة' 
                                                        : 'عرض البيانات المخزنة'),
                                                style: TextStyle(
                                                  color: AppColors.textSecondary,
                                                  fontSize: 16,
                                                ),
                                              ),
                                              if (!_isOnline && _cachedPosts.isEmpty)
                                                Padding(
                                                  padding: const EdgeInsets.all(16.0),
                                                  child: ElevatedButton(
                                                    onPressed: _refreshAll,
                                                    child: const Text('حاول مرة أخرى'),
                                                  ),
                                                ),
                                            ],
                                          ),
                                        )
                                      : ListView.separated(
                                          padding: const EdgeInsets.only(top: 12, bottom: 12),
                                          itemCount: _posts.length,
                                          itemBuilder: (ctx, i) => _buildPostItem(_posts[i], i),
                                          separatorBuilder: (_, __) => const _FeedSeparator(),
                                        ),
                  ),
                ),
              ),
            ),

            if (_showReelsCarousel && _filteredReels.isNotEmpty && _isMounted)
              ReelsCarousel(
                reels: _filteredReels,
                initialIndex: _initialReelIndex,
                onClose: () {
                  if (!_isMounted) return;
                  setState(() {
                    _showReelsCarousel = false;
                    _filteredReels = [];
                  });
                },
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildPostItem(Map<String, dynamic> m, int index) {
    final List<Widget> children = [];

    if (_suggested.isNotEmpty && _shouldShowSuggestionsBefore(index)) {
      children.add(_suggestionsStrip());
      children.add(const SizedBox(height: 8));
    }

    if (index + 1 < _posts.length && _posts[index + 1]['type'] == 'reel') {
      final nextPost = _posts[index + 1];
      final mediaUrls = nextPost['media_urls'] as List?;
      if (mediaUrls != null && mediaUrls.isNotEmpty) {
        // ✅ البحث عن رابط 480p أو 240p للتسخين
        String? videoUrl;
        for (final url in mediaUrls) {
          final urlStr = url.toString().trim();
          if (urlStr.contains('_480p.mp4')) {
            videoUrl = urlStr;
            break;
          } else if (urlStr.contains('_240p.mp4')) {
            videoUrl = urlStr;
          }
        }
        if (videoUrl != null && videoUrl.isNotEmpty) {
          MediaCache.I.warmupUrl(videoUrl, seconds: 6);
        }
      }
    }

    final String stableId = ((m['id'] ?? '').toString()).isNotEmpty
        ? (m['id'] as Object).toString()
        : (m['reel_id'] != null ? 'reel:${m['reel_id']}' : 'item:$index');

    children.add(
      RepaintBoundary(
        child: Padding(
          padding: const EdgeInsets.only(bottom: 0),
          child: PostCard(
            key: ValueKey('post-$stableId'),
            post: m,
            openInPlayer: true,  // ✅ إضافة هذا السطر لفتح عارض الفيديو عند النقر
            onChanged: (updated) {
              if (!_isMounted) return;
              setState(() {
                if (index < _posts.length) _posts[index] = updated;
                if (index < _cachedPosts.length) _cachedPosts[index] = updated;
              });
              _saveCacheToPrefs(_cachedPosts);
            },
            onDeleted: () {
              if (!_isMounted) return;
              setState(() {
                _posts.removeWhere((e) => (e['id'] ?? '').toString() == stableId);
                _cachedPosts.removeWhere((e) => (e['id'] ?? '').toString() == stableId);
              });
              _saveCacheToPrefs(_cachedPosts);
            },
            onRequireReloadAll: () async {
              await _loadInBackground();
            },
            onOpenReelCarousel: m['type'] == 'reel' 
                ? () => _openReelsCarousel(index)
                : null,
          ),
        ).animate().fadeIn(
          duration: 400.ms,
          delay: (index * 50).ms,
        ),
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );
  }

  Widget _suggestionsStrip() {
    if (_suggested.isEmpty) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            children: [
              Icon(Icons.people_alt_outlined, size: 18, color: AppColors.textSecondary),
              const SizedBox(width: 6),
              Text(
                'اقتراحات قد تعرفهم',
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  color: AppColors.textPrimary,
                ),
              ),
              const Spacer(),
              TextButton.icon(
                onPressed: _isMounted ? () {
                  _loadSuggestions(reset: false);
                } : null,
                icon: _loadingSuggest
                    ? SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: AppColors.ambientBlue,
                        ),
                      )
                    : Icon(Icons.refresh, color: AppColors.ambientBlue),
                label: Text(
                  'المزيد',
                  style: TextStyle(color: AppColors.ambientBlue),
                ),
                style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
              ),
            ],
          ),
        ),
        SizedBox(
          height: 170,
          child: ListView.separated(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            scrollDirection: Axis.horizontal,
            itemBuilder: (context, index) {
              final u = _suggested[index];
              final uid = (u['id'] ?? u['user_id'] ?? '').toString();
              return _SuggestedCardMini(
                user: u,
                onOpen: () => _openProfile(uid),
                onAdd: () => _sendFriendAndRemove(uid),
              );
            },
            separatorBuilder: (_, __) => const SizedBox(width: 10),
            itemCount: _suggested.length.clamp(0, 12),
          ),
        ),
      ],
    );
  }

  void _snack(String msg) {
    if (!_isMounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: AppColors.bgSecondary,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
        ),
      ),
    );
  }

  bool _shouldShowSuggestionsBefore(int postIndex) {
    if (postIndex == 10) return true;
    if (postIndex > 10 && ((postIndex - 10) % 20 == 0)) return true;
    return false;
  }
}

// ======= مكون عارض الريلز (ReelsCarousel) - لم يتغير =======
class ReelsCarousel extends StatefulWidget {
  final List<Map<String, dynamic>> reels;
  final int initialIndex;
  final VoidCallback onClose;

  const ReelsCarousel({
    super.key,
    required this.reels,
    required this.initialIndex,
    required this.onClose,
  });

  @override
  State<ReelsCarousel> createState() => _ReelsCarouselState();
}

class _ReelsCarouselState extends State<ReelsCarousel> with WidgetsBindingObserver {
  late PageController _pageController;
  late int _currentIndex;
  List<bool> _visibilityList = [];
  
  final Map<int, VideoPlayerController> _videoControllers = {};
  final Map<int, ChewieController> _chewieControllers = {};
  final Set<int> _prefetchedIndices = {};
  bool _isDisposed = false;

  @override
  void initState() {
    super.initState();
    _isDisposed = false;
    WidgetsBinding.instance.addObserver(this);
    
    _currentIndex = widget.initialIndex;
    _pageController = PageController(initialPage: widget.initialIndex);
    
    _visibilityList = List<bool>.filled(widget.reels.length, false);
    _visibilityList[_currentIndex] = true;
    
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_isDisposed) _prefetchAdjacentVideos(_currentIndex);
    });
  }

  @override
  void dispose() {
    _isDisposed = true;
    WidgetsBinding.instance.removeObserver(this);
    _pageController.dispose();
    _disposeAllVideoControllers();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_isDisposed) return;
    
    if (state == AppLifecycleState.paused || state == AppLifecycleState.inactive) {
      _pauseAllVideos();
    } else if (state == AppLifecycleState.resumed) {
      _playVideo(_currentIndex);
    }
  }

  void _closeCarousel() {
    if (_isDisposed || !mounted) return;
    _disposeAllVideoControllers();
    widget.onClose();
  }

  void _disposeAllVideoControllers() {
    for (var controller in _chewieControllers.values) {
      try { controller.dispose(); } catch (_) {}
    }
    _chewieControllers.clear();
    
    for (var controller in _videoControllers.values) {
      try { 
        if (controller.value.isPlaying) controller.pause();
        controller.dispose(); 
      } catch (_) {}
    }
    _videoControllers.clear();
    _prefetchedIndices.clear();
  }

  void _pauseAllVideos() {
    if (_isDisposed) return;
    for (var controller in _videoControllers.values) {
      try { if (controller.value.isPlaying) controller.pause(); } catch (_) {}
    }
  }

  void _prefetchAdjacentVideos(int currentIndex) {
    if (_isDisposed) return;
    
    final indicesToPrefetch = [
      currentIndex + 1,
      if (currentIndex - 1 >= 0) currentIndex - 1,
    ];
    
    for (var index in indicesToPrefetch) {
      if (index >= 0 && 
          index < widget.reels.length && 
          !_prefetchedIndices.contains(index) &&
          !_videoControllers.containsKey(index)) {
        _prefetchedIndices.add(index);
        _warmupVideo(index);
      }
    }
  }

  void _warmupVideo(int index) {
    if (_isDisposed) return;
    
    final reel = widget.reels[index];
    final mediaUrls = reel['media_urls'] as List?;
    String? videoUrl;
    
    if (mediaUrls != null && mediaUrls.isNotEmpty) {
      // ✅ البحث عن رابط 480p أو 240p للتسخين
      for (final url in mediaUrls) {
        final urlStr = url.toString().trim();
        if (urlStr.contains('_480p.mp4')) {
          videoUrl = urlStr;
          break;
        } else if (urlStr.contains('_240p.mp4')) {
          videoUrl = urlStr;
        }
      }
    }
    
    if (videoUrl == null || videoUrl.isEmpty) return;
    
    try {
      MediaCache.I.warmupUrl(videoUrl, seconds: 10);
    } catch (_) {}
  }

  void _pauseVideo(int index) {
    if (_isDisposed) return;
    if (_videoControllers.containsKey(index)) {
      try { if (_videoControllers[index]!.value.isPlaying) _videoControllers[index]!.pause(); } catch (_) {}
    }
  }

  void _playVideo(int index) {
    if (_isDisposed) return;
    if (_videoControllers.containsKey(index)) {
      try { _videoControllers[index]!.play(); } catch (_) {}
    }
  }

  void _pauseAllExcept(int currentIndex) {
    if (_isDisposed) return;
    final keysToPause = _videoControllers.keys.where((key) => key != currentIndex).toList();
    for (var key in keysToPause) {
      _pauseVideo(key);
    }
  }

  void _onVideoControllerCreated(int index, VideoPlayerController? controller) {
    if (_isDisposed) {
      if (controller != null) { try { controller.dispose(); } catch (_) {} }
      return;
    }
    
    if (controller != null) {
      _videoControllers[index] = controller;
      
      if (index == _currentIndex) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!_isDisposed && mounted) _playVideo(index);
        });
      } else {
        _pauseVideo(index);
      }
    } else {
      _videoControllers.remove(index);
    }
  }

  void _onChewieControllerCreated(int index, ChewieController? controller) {
    if (_isDisposed) {
      if (controller != null) { try { controller.dispose(); } catch (_) {} }
      return;
    }
    
    if (controller != null) {
      _chewieControllers[index] = controller;
      if (index != _currentIndex) controller.pause();
    } else {
      _chewieControllers.remove(index);
    }
  }

  void _onPageChanged(int index) {
    if (_isDisposed) return;
    
    if (_currentIndex != index) {
      _pauseVideo(_currentIndex);
      
      if (mounted) {
        setState(() {
          _visibilityList[_currentIndex] = false;
          _currentIndex = index;
          _visibilityList[_currentIndex] = true;
        });
      }
      
      _pauseAllExcept(index);
      _playVideo(index);
      _prefetchAdjacentVideos(index);
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvoked: (didPop) {
        if (!didPop && mounted && !_isDisposed) _closeCarousel();
      },
      child: Material(
        color: Colors.black,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Container(color: Colors.black),
            
            PageView.builder(
              controller: _pageController,
              itemCount: widget.reels.length,
              onPageChanged: _onPageChanged,
              scrollDirection: Axis.vertical,
              physics: const BouncingScrollPhysics(),
              itemBuilder: (context, index) {
                final reel = widget.reels[index];
                
                final enhancedReel = Map<String, dynamic>.from(reel);
                
                if (!enhancedReel.containsKey('media_urls') || enhancedReel['media_urls'] == null) {
                  final mediaUrl = enhancedReel['media_url'] ?? enhancedReel['image_url'] ?? '';
                  enhancedReel['media_urls'] = [mediaUrl, mediaUrl];
                }
                
                return Container(
                  key: ValueKey('reel_container_$index'),
                  color: Colors.black,
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8.0, vertical: 16.0),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(22),
                        child: ReelCard(
                          key: ValueKey('reel_card_${enhancedReel['id']}_$index'),
                          post: enhancedReel,
                          inline: true,
                          autoPlay: index == _currentIndex,
                          pageVisible: true,
                          showActions: true,
                          dense: false,
                          isVisible: _visibilityList[index],
                          
                          onVideoControllerCreated: (controller) => 
                              _onVideoControllerCreated(index, controller),
                          onChewieControllerCreated: (controller) => 
                              _onChewieControllerCreated(index, controller),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
            
            SafeArea(
              child: Align(
                alignment: Alignment.topRight,
                child: Padding(
                  padding: const EdgeInsets.all(16.0),
                  child: GestureDetector(
                    onTap: _closeCarousel,
                    child: Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: Colors.black54,
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white30, width: 1),
                      ),
                      child: const Icon(
                        Icons.close,
                        color: Colors.white,
                        size: 22,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            
            Positioned(
              bottom: 20,
              left: 20,
              child: GestureDetector(
                onTap: _closeCarousel,
                child: Container(
                  width: 50,
                  height: 50,
                  decoration: BoxDecoration(
                    color: Colors.black54,
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white30, width: 1),
                  ),
                  child: const Icon(
                    Icons.arrow_back,
                    color: Colors.white,
                    size: 24,
                  ),
                ),
              ),
            ),
            
            if (_currentIndex < widget.reels.length - 1)
              Positioned(
                bottom: 20,
                right: 20,
                child: Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: Colors.black38,
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.keyboard_arrow_down,
                    color: Colors.white,
                    size: 28,
                  ),
                ),
              ),
            
            Positioned(
              top: 16,
              left: 16,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  color: Colors.black54,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: Colors.white30, width: 0.5),
                ),
                child: Text(
                  '${_currentIndex + 1}/${widget.reels.length}',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ======= المكونات المساعدة (بدون تغيير) =======
class _AmbientButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback onPressed;
  const _AmbientButton({required this.icon, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 56,
      height: 56,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: Colors.white.withOpacity(0.05),
        border: Border.all(color: Colors.white.withOpacity(0.1)),
        boxShadow: AppShadows.soft,
      ),
      child: IconButton(
        onPressed: onPressed,
        icon: Icon(icon, color: AppColors.textPrimary, size: 24),
        splashRadius: 28,
      ),
    ).animate().scale(
      duration: 150.ms,
      curve: Curves.easeOutCubic,
      begin: const Offset(1, 1),
      end: const Offset(0.95, 0.95),
    );
  }
}

class _BadgeCount extends StatelessWidget {
  final int count;
  const _BadgeCount({required this.count});

  @override
  Widget build(BuildContext context) {
    final text = count > 99 ? '99+' : '$count';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
      decoration: BoxDecoration(
        color: Colors.redAccent,
        borderRadius: BorderRadius.circular(10),
        boxShadow: AppShadows.soft,
      ),
      constraints: const BoxConstraints(minWidth: 18),
      child: Text(
        text,
        style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700),
        textAlign: TextAlign.center,
      ),
    );
  }
}

class _GlassInput extends StatelessWidget {
  final String? avatarUrl;
  final VoidCallback onTap;
  const _GlassInput({required this.avatarUrl, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return _Glass(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(22),
        child: Row(
          children: [
            Icon(Icons.edit, color: AppColors.ambientPurple),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                "بم تفكر؟",
                style: GoogleFonts.cairo(
                  fontSize: 16,
                  color: AppColors.textSecondary,
                ),
              ),
            ),
            CircleAvatar(
              radius: 18,
              backgroundColor: AppColors.bgSecondary,
              backgroundImage: (avatarUrl != null && avatarUrl!.isNotEmpty)
                  ? NetworkImage(avatarUrl!)
                  : null,
              child: (avatarUrl == null || avatarUrl!.isEmpty)
                  ? Icon(Icons.person, size: 18, color: AppColors.textMuted)
                  : null,
            ),
          ],
        ),
      ),
    );
  }
}

class _ReelsButton extends StatelessWidget {
  final VoidCallback onTap;
  const _ReelsButton({required this.onTap});

  @override
  Widget build(BuildContext context) {
    return _Glass(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(22),
        child: Row(
          children: [
            Icon(Icons.video_call, color: AppColors.ambientWarm),
            const SizedBox(width: 12),
            Text(
              "إضافة ريلز",
              style: GoogleFonts.cairo(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: AppColors.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Glass extends StatelessWidget {
  final Widget child;
  final double radius;
  final EdgeInsets padding;
  final bool withBorder;

  const _Glass({
    super.key,
    required this.child,
    this.radius = 22,
    this.padding = const EdgeInsets.all(16),
    this.withBorder = true,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
          child: Container(
            padding: padding,
            decoration: BoxDecoration(
              color: const Color(0xFF12141A).withOpacity(0.7),
              borderRadius: BorderRadius.circular(radius),
              border: withBorder ? Border.all(
                color: Colors.white.withOpacity(0.1),
                width: 0.5,
              ) : null,
              boxShadow: AppShadows.soft,
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}

class _CreateStoryCircle extends StatelessWidget {
  final String? avatarUrl;
  final VoidCallback onCreate;
  const _CreateStoryCircle({required this.avatarUrl, required this.onCreate});

  static const double _storyDiameter = 108;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: _storyDiameter,
      child: Column(
        children: [
          Stack(
            alignment: Alignment.bottomRight,
            children: [
              Container(
                width: _storyDiameter,
                height: _storyDiameter,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  boxShadow: AppShadows.soft,
                  image: (avatarUrl != null && avatarUrl!.isNotEmpty)
                      ? DecorationImage(
                          fit: BoxFit.cover,
                          image: NetworkImage(avatarUrl!),
                        )
                      : null,
                  color: AppColors.bgSecondary,
                ),
                child: (avatarUrl == null || avatarUrl!.isEmpty)
                    ? Center(
                        child: Icon(Icons.image_rounded, size: 32, color: AppColors.textMuted),
                      )
                    : null,
              ),
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: LinearGradient(
                    colors: [AppColors.ambientBlue, AppColors.ambientPurple],
                  ),
                  border: Border.all(color: AppColors.bgPrimary, width: 2),
                  boxShadow: AppShadows.soft,
                ),
                child: IconButton(
                  onPressed: onCreate,
                  icon: const Icon(Icons.add, color: Colors.white, size: 24),
                  padding: EdgeInsets.zero,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            'إنشاء قصة',
            style: TextStyle(
              fontSize: 12,
              color: AppColors.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}

class _SuggestedCardMini extends StatelessWidget {
  final Map<String, dynamic> user;
  final VoidCallback onOpen;
  final VoidCallback onAdd;
  const _SuggestedCardMini({
    required this.user,
    required this.onOpen,
    required this.onAdd,
  });

  @override
  Widget build(BuildContext context) {
    final nameRaw = ((user['name'] ?? user['full_name'] ?? '') as String).trim();
    final name = nameRaw.isEmpty ? 'مستخدم' : nameRaw;
    final avatar = user['avatar_url']?.toString();
    final mutual = (user['mutual_count'] ?? 0) as int;
    final cardW = MediaQuery.of(context).size.width / 3.2;

    return SizedBox(
      width: cardW,
      child: Card(
        elevation: 0,
        color: AppColors.bgCard,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onOpen,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 12, 10, 10),
            child: Column(
              children: [
                CircleAvatar(
                  radius: 24,
                  backgroundColor: AppColors.bgSecondary,
                  backgroundImage: (avatar != null && avatar.isNotEmpty)
                      ? NetworkImage(avatar) as ImageProvider
                      : null,
                  child: (avatar == null || avatar.isEmpty)
                      ? Icon(Icons.person, size: 24, color: AppColors.textMuted)
                      : null,
                ),
                const SizedBox(height: 6),
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: AppColors.textPrimary,
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                  ),
                  textAlign: TextAlign.center,
                ),
                if (mutual > 0)
                  Text(
                    '$mutual صديق مشترك',
                    style: TextStyle(
                      color: AppColors.textMuted,
                      fontSize: 11,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                const Spacer(),
                SizedBox(
                  width: double.infinity,
                  child: SizedBox(
                    height: 32,
                    child: FilledButton.icon(
                      onPressed: onAdd,
                      icon: const Icon(Icons.person_add_alt_1, size: 14),
                      label: const Text('إضافة', style: TextStyle(fontSize: 11)),
                      style: FilledButton.styleFrom(
                        backgroundColor: AppColors.ambientBlue,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(20),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PostSearchDelegate extends SearchDelegate<String?> {
  _PostSearchDelegate({String? initial}) : super(searchFieldLabel: "ابحث في المنشورات") {
    query = initial ?? "";
  }
  
  @override
  TextInputAction get textInputAction => TextInputAction.search;
  
  @override
  ThemeData appBarTheme(BuildContext context) {
    final theme = Theme.of(context).copyWith(
      appBarTheme: const AppBarTheme(
        backgroundColor: AppColors.bgPrimary,
        foregroundColor: AppColors.textPrimary,
      ),
      inputDecorationTheme: InputDecorationTheme(
        hintStyle: TextStyle(color: AppColors.textMuted),
        border: InputBorder.none,
      ),
    );
    return theme;
  }
  
  @override
  List<Widget>? buildActions(BuildContext context) =>
      [if (query.isNotEmpty) IconButton(onPressed: () => query = "", icon: const Icon(Icons.clear, color: AppColors.textSecondary))];
  
  @override
  Widget? buildLeading(BuildContext context) =>
      IconButton(onPressed: () => close(context, null), icon: const Icon(Icons.arrow_back, color: AppColors.textSecondary));
  
  @override
  Widget buildResults(BuildContext context) => buildSuggestions(context);
  
  @override
  Widget buildSuggestions(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Container(
        color: AppColors.bgPrimary,
        child: ListTile(
          title: Text(
            query.isNotEmpty ? "بحث: $query" : "أدخل كلمات البحث",
            style: TextStyle(color: AppColors.textSecondary),
          ),
          trailing: FilledButton(
            onPressed: () => close(context, query),
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.ambientBlue,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            child: const Text("تطبيق"),
          ),
        ),
      ),
    );
  }
}

class _FeedSeparator extends StatelessWidget {
  const _FeedSeparator();

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        const SizedBox(height: 8),
        Divider(
          height: 1,
          thickness: 0.5,
          color: Colors.white.withOpacity(0.1),
        ),
        const SizedBox(height: 8),
        Container(
          color: AppColors.bgPrimary,
          height: 8,
        ),
      ],
    );
  }
}