// lib/screens/profile_screen.dart
// ProfileScreen — نسخة محسّنة مع دعم كامل للجودة المزدوجة (240p/480p)
// ✅ استخدام PostCard فقط - لا يوجد ReelCard
// ✅ إرسال رابط فيديو واحد فقط لتجنب التضارب
// ✅ تثبيت الـ key لمنع إعادة بناء الـ widget
// ✅ تسخين الرابط الرئيسي فقط
// ✅ إضافة mainAxisSize: MainAxisSize.min لحل مشكلة Overflow

import '../services/scroll_coordinator.dart';
import 'dart:math';
import 'dart:typed_data';
import 'dart:convert';
import 'dart:async';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:postgrest/postgrest.dart';
import 'package:visibility_detector/visibility_detector.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../core/theme/colors.dart';
import '../core/theme/shadows.dart';
import '../core/ambient/ambient_light_controller.dart';

import 'messages_screen_ps.dart';

import '../../widgets/add_friend_button.dart';
import '../../widgets/post_card.dart';
import '../../services/privacy_service.dart';
import '../../shared/post_bridge.dart';
import '../../services/voice_assistant.dart';
import 'profile/profile_settings_screen.dart';
import '../../services/media_cache.dart';

enum _PhotoType { avatar, cover }

class _PhotoItem {
  final _PhotoType type;
  final String id;
  final String url;
  final String? caption;
  _PhotoItem({required this.type, required this.id, required this.url, this.caption});
}

enum _CoverAction { pickGallery, reposition, remove }

class ProfileScreen extends StatefulWidget {
  final String? profileUserId;
  final void Function(String threadId, String otherUserId)? onOpenThread;
  const ProfileScreen({super.key, this.profileUserId, this.onOpenThread});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> 
    with WidgetsBindingObserver, AutomaticKeepAliveClientMixin {
  final _sb = Supabase.instance.client;

  final ScrollController _scroll = ScrollController();
  static const double _approxItemExtent = 350.0;
  static const double _headerOffset = 420.0;
  int _currentIndex = 0;

  Map<String, dynamic>? _row;
  bool _loading = true;
  bool _isOnline = false;
  String? _error;
  String? _connectionError;

  final _picker = ImagePicker();

  double _coverAlignY = 0.0;
  int _friendsCount = 0;

  List<Map<String, dynamic>> _posts = [];
  List<Map<String, dynamic>> _cachedPosts = [];
  
  RealtimeChannel? _postsChannel;
  RealtimeChannel? _friendsCh;
  RealtimeChannel? _likesCh;
  RealtimeChannel? _commentsCh;
  RealtimeChannel? _profilePostsRtCh;
  RealtimeChannel? _profileReelsRtCh;

  String? _effectiveUserId;

  final TextEditingController _searchCtrl = TextEditingController();
  String _search = '';

  bool _isFriend = false;
  bool _hasPublicStory = false;
  bool _hasFriendsStory = false;

  final _privacy = PrivacyService();
  RealtimeChannel? _privacyCh;
  bool _canViewProfile = true;
  bool _canMessage = true;

  List<Map<String, dynamic>> _avatarHistory = [];
  List<Map<String, dynamic>> _coverHistory = [];

  final List<Map<String, dynamic>> _suggested = [];
  int _suggestPage = 0;
  int _suggestSeed = DateTime.now().millisecondsSinceEpoch;
  bool _loadingSuggest = false;

  DateTime _lastSoftRefresh = DateTime.fromMillisecondsSinceEpoch(0);

  List<Map<String, dynamic>> _linkedAccounts = [];
  int _reelsViewsTotal = 0;
  bool _pageVisible = true;

  static const _kProfileCacheKeyPrefix = 'profile.cache.';
  static const _kProfileCacheTsKeyPrefix = 'profile.cache.ts.';
  static const _kCacheTTL = Duration(minutes: 15);
  static const _kPostsCacheKeyPrefix = 'profile.posts.cache.';

  late AmbientLightController _ambientController;
  Color _currentAmbientColor = AppColors.ambientBlue;

  bool _isMounted = false;
  bool _shouldPreventRefresh = false;
  Timer? _refreshDebounceTimer;

  @override
  bool get wantKeepAlive => true;

  bool get _isMe {
    final me = _sb.auth.currentUser?.id;
    final target = _effectiveUserId;
    return me != null && target == me;
  }

  String? get _targetUserId => _effectiveUserId;

  String get _profileCacheKey => '${_kProfileCacheKeyPrefix}$_targetUserId';
  String get _profileCacheTsKey => '${_kProfileCacheTsKeyPrefix}$_targetUserId';
  String get _postsCacheKey => '${_kPostsCacheKeyPrefix}$_targetUserId';

  @override
  void initState() {
    super.initState();
    _isMounted = true;
    
    WakelockPlus.enable();
    
    WidgetsBinding.instance.addObserver(this);

    _ambientController = AmbientLightController();
    _ambientController.initialize().then((_) {
      if (_isMounted) {
        setState(() {
          _currentAmbientColor = _ambientController.currentAmbientColor;
        });
      }
    });

    _scroll.addListener(_updateCurrentIndexFromScroll);
    _scroll.addListener(_maybeSoftRefreshOnBottom);
    ScrollCoordinator.register('profile', _scroll);

    _searchCtrl.addListener(() {
      final v = _searchCtrl.text.trim();
      if (v != _search) {
        setState(() => _search = v);
        if (_targetUserId != null) _loadUserPostsWithCache(_targetUserId!, q: _search);
        if (_scroll.hasClients) {
          _scroll.animateTo(0, duration: const Duration(milliseconds: 200), curve: Curves.easeOut);
        }
      }
    });
    
    _wireVoiceAssistant();

    _loadProfileCache();
    _loadPostsCache();
    
    _checkConnection().then((_) {
      _loadDataWithCache();
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_posts.isNotEmpty) {
        _prefetchTop(2);
      }
    });
  }

  // ==================== دوال الجودة ====================
  
  /// ✅ استخراج رابط 240p من media_urls أو video_json
  String? _getVideoUrl240p(Map<String, dynamic> reel) {
    final mu = reel['media_urls'];
    if (mu is List) {
      for (final url in mu) {
        final urlStr = url.toString().trim();
        if (urlStr.contains('_240p.mp4')) {
          return urlStr;
        }
      }
    }
    
    final videoJson = reel['video_json'];
    if (videoJson != null) {
      try {
        Map<String, dynamic> jsonData;
        if (videoJson is String) {
          jsonData = Map<String, dynamic>.from(jsonDecode(videoJson));
        } else if (videoJson is Map) {
          jsonData = Map<String, dynamic>.from(videoJson);
        } else {
          return null;
        }
        
        final video240 = jsonData['video_240p']?.toString();
        if (video240 != null && video240.isNotEmpty) return video240;
      } catch (_) {}
    }
    
    final direct = reel['video_240p']?.toString().trim();
    if (direct != null && direct.isNotEmpty) return direct;
    
    return null;
  }
  
  /// ✅ استخراج رابط 480p من media_urls أو video_json
  String? _getVideoUrl480p(Map<String, dynamic> reel) {
    final mu = reel['media_urls'];
    if (mu is List) {
      for (final url in mu) {
        final urlStr = url.toString().trim();
        if (urlStr.contains('_480p.mp4')) {
          return urlStr;
        }
      }
    }
    
    final videoJson = reel['video_json'];
    if (videoJson != null) {
      try {
        Map<String, dynamic> jsonData;
        if (videoJson is String) {
          jsonData = Map<String, dynamic>.from(jsonDecode(videoJson));
        } else if (videoJson is Map) {
          jsonData = Map<String, dynamic>.from(videoJson);
        } else {
          return null;
        }
        
        final video480 = jsonData['video_480p']?.toString();
        if (video480 != null && video480.isNotEmpty) return video480;
      } catch (_) {}
    }
    
    final direct = reel['video_480p']?.toString().trim();
    if (direct != null && direct.isNotEmpty) return direct;
    
    return null;
  }
  
  /// ✅ استخراج رابط فيديو مناسب (يفضل 480p إن وجد)
  String? _getBestVideoUrl(Map<String, dynamic> reel) {
    return _getVideoUrl480p(reel) ?? _getVideoUrl240p(reel);
  }
  
  /// ✅ دالة للتحقق مما إذا كان الرابط فيديو
  bool _isVideoFile(String url) {
    if (url.isEmpty) return false;
    final lower = url.toLowerCase();
    return lower.endsWith('.mp4') ||
        lower.endsWith('.mov') ||
        lower.endsWith('.webm') ||
        lower.endsWith('.m3u8') ||
        lower.contains('/video/') ||
        lower.contains('videodelivery.net') ||
        lower.contains('_240p.mp4') ||
        lower.contains('_480p.mp4');
  }

  Future<bool> _checkConnection() async {
    try {
      final connectivityResult = await Connectivity().checkConnectivity();
      final isOnline = connectivityResult != ConnectivityResult.none;
      if (_isMounted) {
        setState(() => _isOnline = isOnline);
      }
      return isOnline;
    } catch (e) {
      if (_isMounted) setState(() => _isOnline = false);
      return false;
    }
  }

  Future<void> _loadProfileCache() async {
    try {
      final sp = await SharedPreferences.getInstance();
      final raw = sp.getString(_profileCacheKey);
      if (raw != null) {
        final data = Map<String, dynamic>.from(jsonDecode(raw));
        if (_isMounted) {
          setState(() {
            _row = data;
            _coverAlignY = (data['cover_align_y'] as num?)?.toDouble() ?? 0.0;
          });
        }
      }
    } catch (e) {
      print('Error loading profile cache: $e');
    }
  }

  Future<void> _saveProfileCache(Map<String, dynamic> data) async {
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setString(_profileCacheKey, jsonEncode(data));
      await sp.setInt(_profileCacheTsKey, DateTime.now().millisecondsSinceEpoch);
    } catch (e) {
      print('Error saving profile cache: $e');
    }
  }

  Future<void> _loadPostsCache() async {
    try {
      final sp = await SharedPreferences.getInstance();
      final raw = sp.getString(_postsCacheKey);
      if (raw != null) {
        final list = (jsonDecode(raw) as List)
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
        if (_isMounted) {
          setState(() {
            _cachedPosts = list;
            _posts = list;
          });
          print('✅ تم تحميل الكاش: ${list.length} منشور');
        }
        return;
      }
    } catch (e) {
      print('Error loading posts cache: $e');
    }
  }

  Future<void> _savePostsCache(List<Map<String, dynamic>> data) async {
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setString(_postsCacheKey, jsonEncode(data));
      print('✅ تم حفظ الكاش: ${data.length} منشور');
    } catch (e) {
      print('Error saving posts cache: $e');
    }
  }

  Future<void> _loadDataWithCache() async {
    if (!_isMounted) return;
    
    setState(() {
      _loading = true;
      _error = null;
      _connectionError = null;
    });

    final isOnline = await _checkConnection();

    if (isOnline) {
      try {
        await _loadOnlineData();
      } catch (error) {
        print('Online fetch error: $error');
        
        if (_row == null && _posts.isEmpty) {
          setState(() => _connectionError = 'فشل تحميل البيانات');
        } else {
          setState(() => _connectionError = 'عرض البيانات المخزنة (فشل الاتصال)');
        }
        setState(() => _loading = false);
      }
    } else {
      if (_row == null && _posts.isEmpty) {
        setState(() {
          _loading = false;
          _connectionError = 'لا يوجد اتصال بالإنترنت ولا بيانات مخزّنة بعد';
        });
      } else {
        setState(() {
          _loading = false;
          _connectionError = 'عرض البيانات المخزنة (غير متصل بالإنترنت)';
        });
      }
    }
  }

  Future<void> _loadOnlineData() async {
    final me = _sb.auth.currentUser?.id;
    if (me == null) throw Exception('لا توجد جلسة مستخدم');

    final targetId = _targetUserId ?? me;
    final data = await _sb
        .from('profiles')
        .select(
            'id,name,gender,bio,phone,avatar_url,cover_url,cover_align_y,show_email,show_phone,status_text,lock_messages,hide_message_button,lock_profile,friends_only_profile')
        .eq('id', targetId)
        .maybeSingle();

    if (!_isMounted) return;
    setState(() {
      _row = data ?? {};
      _coverAlignY = (_row?['cover_align_y'] as num?)?.toDouble() ?? 0.0;
    });

    await _saveProfileCache(_row ?? {});

    await Future.wait<void>([
      _loadFriendsCount(targetId),
      _checkFriendship(targetId),
      _checkStoriesState(targetId),
      _loadUserPostsWithCache(targetId, q: _search),
      _loadAvatarHistory(targetId),
      _loadCoverHistory(targetId),
      _loadSuggestions(reset: true),
      _loadLinkedAccounts(),
      _loadReelsViewsTotal(targetId),
    ]);

    final canView = await _privacy.canViewProfile(ownerId: targetId, viewerId: me);
    final canMsg  = await _privacy.canMessageUser(ownerId: targetId, viewerId: me);
    if (_isMounted) {
      setState(() {
        _canViewProfile = canView;
        _canMessage = canMsg;
      });
    }

    _setupPrivacyRealtime(targetId, me);
    _setupProfileRealtime(targetId);
    _setupOtherRealtime(targetId);

    _suggestSeed = DateTime.now().millisecondsSinceEpoch;
    await _shuffleSuggestions();
    
    setState(() => _loading = false);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) async {
    if (!_isMounted) return;
    
    if (state == AppLifecycleState.resumed) {
      _shouldPreventRefresh = true;
      _refreshDebounceTimer?.cancel();
      _refreshDebounceTimer = Timer(const Duration(seconds: 2), () {
        _shouldPreventRefresh = false;
      });
      
      if (_pageVisible) {
        setState(() => _pageVisible = true);
        WakelockPlus.enable();
        
        if (_targetUserId != null && !_shouldPreventRefresh) {
          _softRefresh();
        }
      }
    } else if (state == AppLifecycleState.inactive || state == AppLifecycleState.paused) {
      if (_pageVisible) {
        setState(() => _pageVisible = false);
      }
      WakelockPlus.disable();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final args = ModalRoute.of(context)?.settings.arguments;
    String? incomingId;
    if (args is String && args.isNotEmpty) {
      incomingId = args;
    } else if (args is Map) {
      final m = Map<Object?, Object?>.from(args as Map);
      final v = m['userId'] ?? m['id'];
      if (v is String && v.isNotEmpty) incomingId = v;
    }

    final me = _sb.auth.currentUser?.id;
    final target = incomingId ?? widget.profileUserId ?? me;

    if (target != null && target != _effectiveUserId) {
      _effectiveUserId = target;
      _teardownPostsRealtime();
      _teardownPrivacyRealtime();
      _teardownOtherRealtime();
      _teardownProfileRealtime();
      
      _loadProfileCache();
      _loadPostsCache();
      _loadDataWithCache();
      _wireVoiceAssistant();
    }
  }

  @override
  void dispose() {
    _isMounted = false;
    WakelockPlus.disable();
    _refreshDebounceTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _ambientController.dispose();
    _searchCtrl.dispose();
    _teardownPostsRealtime();
    _teardownPrivacyRealtime();
    _teardownOtherRealtime();
    _teardownProfileRealtime();
    ScrollCoordinator.unregister('profile', _scroll);
    _scroll.removeListener(_updateCurrentIndexFromScroll);
    _scroll.removeListener(_maybeSoftRefreshOnBottom);
    _scroll.dispose();
    
    super.dispose();
  }

  Future<void> _prefetchMediaFor(Map<String, dynamic> m) async {
    // ✅ استخدام الرابط الرئيسي فقط لتجنب التضارب
    final videoUrl = m['video_url']?.toString();
    
    try {
      if (videoUrl != null && videoUrl.isNotEmpty) {
        await MediaCache.I.prefetchVideo(videoUrl);
        print('🎬 تم تسخين الفيديو: $videoUrl');
      }
    } catch (e) {
      print('⚠️ فشل تسخين الفيديو: $e');
    }
  }

  Future<void> _prefetchTop(int count) async {
    if (_posts.isEmpty) return;
    final c = count.clamp(1, 4);
    final slice = _posts.take(c);
    for (final m in slice) { 
      await _prefetchMediaFor(m); 
    }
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

    final incomingType = (m['type'] ?? m['post_type'] ?? '').toString().toLowerCase();
    final hasVideoJson = (m['video_json'] != null);

    if (incomingType == 'reel' || hasVideoJson) {
      m['type'] = 'reel';
      m['is_reel_embed'] = true;
      m['poster_url'] = _getThumbnail(m) ?? (m['thumbnail_url'] ?? '').toString();
      
      if (hasVideoJson) {
        m['video_json'] = e['video_json'];
      }
    } else {
      m['type'] = 'post';
      m['poster_url'] = _getThumbnail(m) ?? (m['media_url'] ?? m['image_url'] ?? '').toString();
    }

    final content = (m['content'] ?? m['caption'] ?? '').toString();
    m['content'] = content;
    if ((m['caption'] ?? '').toString().isEmpty) {
      m['caption'] = content;
    }

    return m;
  }

 // ✅ دالة محسنة لتحويل الريلز مع الحفاظ على روابط الجودة (مطابقة لـ posts_screen)
Map<String, dynamic> _normalizeReelMap(Map<String, dynamic> r) {
  final rid = (r['id'] ?? r['reel_id'] ?? '').toString();
  final created = (r['created_at'] ?? DateTime.now().toIso8601String()).toString();
  final coverRaw = (r['cover_url'] ?? r['thumbnail_url'] ?? r['poster_url'] ?? r['image_url'] ?? r['media_url'] ?? '');
  final cover = _normalizeMediaUrl(coverRaw);
  final caption = (r['caption'] ?? r['content'] ?? '').toString();
  
  // ✅ الحصول على جميع روابط الوسائط
  final mediaUrlsRaw = r['media_urls'];
  final List<String> allMediaUrls = [];
  
  // جمع كل الروابط من media_urls إذا كانت موجودة
  if (mediaUrlsRaw is List) {
    for (final url in mediaUrlsRaw) {
      allMediaUrls.add(url.toString().trim());
    }
  }
  
  // ✅ البحث عن روابط الفيديو بجودات مختلفة
  String? videoUrl240p;
  String? videoUrl480p;
  String? videoUrl720p;
  
  for (final url in allMediaUrls) {
    final urlStr = url.toLowerCase();
    if (urlStr.contains('_240p.mp4')) {
      videoUrl240p = url;
    } else if (urlStr.contains('_480p.mp4')) {
      videoUrl480p = url;
    } else if (urlStr.contains('_720p.mp4')) {
      videoUrl720p = url;
    }
  }
  
  // 2. البحث في video_json إذا لم نجد الروابط في media_urls
  if (videoUrl240p == null && videoUrl480p == null) {
    final videoJson = r['video_json'];
    if (videoJson != null) {
      try {
        Map<String, dynamic> jsonData;
        if (videoJson is String) {
          jsonData = Map<String, dynamic>.from(jsonDecode(videoJson));
        } else if (videoJson is Map) {
          jsonData = Map<String, dynamic>.from(videoJson);
        } else {
          jsonData = {};
        }
        
        final v240 = jsonData['video_240p']?.toString().trim();
        final v480 = jsonData['video_480p']?.toString().trim();
        final v720 = jsonData['video_720p']?.toString().trim();
        
        if (v480 != null && v480.isNotEmpty) {
          videoUrl480p = v480;
        }
        if (v240 != null && v240.isNotEmpty && videoUrl240p == null) {
          videoUrl240p = v240;
        }
        if (v720 != null && v720.isNotEmpty) {
          videoUrl720p = v720;
        }
      } catch (e) {
        print('⚠️ خطأ في فك video_json: $e');
      }
    }
  }
  
  // 3. البحث في الحقول المباشرة
  if (videoUrl240p == null) {
    final v240 = r['video_240p']?.toString().trim();
    if (v240 != null && v240.isNotEmpty) {
      videoUrl240p = v240;
    }
  }
  if (videoUrl480p == null) {
    final v480 = r['video_480p']?.toString().trim();
    if (v480 != null && v480.isNotEmpty) {
      videoUrl480p = v480;
    }
  }
  if (videoUrl720p == null) {
    final v720 = r['video_720p']?.toString().trim();
    if (v720 != null && v720.isNotEmpty) {
      videoUrl720p = v720;
    }
  }
  
  // 4. البحث في video_url كحل أخير
  String? fallbackVideoUrl;
  if (videoUrl480p == null && videoUrl240p == null) {
    final vUrl = r['video_url']?.toString().trim();
    if (vUrl != null && vUrl.isNotEmpty) {
      fallbackVideoUrl = vUrl;
    }
  }
  
  // ✅ بناء media_urls مع الاحتفاظ بجميع الروابط (مثل posts_screen)
  final List<String> finalMediaUrls = [];
  
  // إضافة الصورة المصغرة إذا وجدت
  if (cover.isNotEmpty && !_isVideoFile(cover)) {
    finalMediaUrls.add(cover);
  }
  
  // ✅ إضافة روابط الفيديو بجودات مختلفة (240p أولاً ثم 480p ثم 720p)
  if (videoUrl240p != null) {
    finalMediaUrls.add(videoUrl240p);
  }
  if (videoUrl480p != null) {
    finalMediaUrls.add(videoUrl480p);
  }
  if (videoUrl720p != null) {
    finalMediaUrls.add(videoUrl720p);
  }
  
  // إذا لم نجد روابط جودة محددة، نضيف أي رابط فيديو موجود من allMediaUrls
  if (videoUrl240p == null && videoUrl480p == null && videoUrl720p == null) {
    for (final url in allMediaUrls) {
      if (_isVideoFile(url)) {
        finalMediaUrls.add(url);
        break;
      }
    }
  }
  
  // إذا كانت القائمة فارغة ولا يوجد فيديو، نضيف الصورة فقط
  if (finalMediaUrls.isEmpty && cover.isNotEmpty) {
    finalMediaUrls.add(cover);
  }
  
  // تحديد أفضل رابط فيديو للاستخدام الافتراضي
  String? bestVideoUrl = videoUrl480p ?? videoUrl240p ?? videoUrl720p ?? fallbackVideoUrl;
  if (bestVideoUrl == null) {
    for (final url in finalMediaUrls) {
      if (_isVideoFile(url)) {
        bestVideoUrl = url;
        break;
      }
    }
  }
  
  print('🎬 الملف الشخصي - media_urls (مع جميع الروابط): $finalMediaUrls');
  print('🎬 الملف الشخصي - bestVideoUrl: $bestVideoUrl');
  print('🎬 الملف الشخصي - videoUrl240p: $videoUrl240p');
  print('🎬 الملف الشخصي - videoUrl480p: $videoUrl480p');
  
  return {
    'id': 'reel:$rid',
    'type': 'reel',
    'is_reel_embed': true,
    'reel_id': rid,
    'created_at': created,
    'author_id': (r['author_id'] ?? '').toString(),
    'author_name': (r['author_name'] ?? '').toString(),
    'author_avatar_url': (r['author_avatar_url'] ?? '').toString(),
    'caption': caption,
    'content': caption,
    'media_url': cover,
    'image_url': cover,
    'poster_url': cover,
    'thumbnail_url': cover,
    // ✅ إرسال جميع روابط الوسائط (الصور + روابط الفيديو بجميع الجودات)
    'media_urls': finalMediaUrls,
    'video_url': bestVideoUrl ?? '',
    // ✅ إضافة روابط الجودة بشكل منفصل لسهولة الوصول
    'video_url_240p': videoUrl240p,
    'video_url_480p': videoUrl480p,
    'video_url_720p': videoUrl720p,
    'video_json': r['video_json'],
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
      ...posts.map(_normalizePostMap),
      ...reels.map(_normalizeReelMap),
    ];
    all.sort(_compareByCreatedAt);
    return all;
  }

  String _normalizeMediaUrl(dynamic raw) {
    if (raw == null) return '';
    var t = raw.toString().trim();
    if (t.isEmpty) return t;
    
    try {
      final d = jsonDecode(t);
      if (d is List && d.isNotEmpty && d.first is String) t = d.first as String;
      else if (d is String) t = d;
    } catch (_) {}
    
    t = t.replaceAll('[', '').replaceAll(']', '').replaceAll('"', '').trim();
    return t;
  }

  void _updateCurrentIndexFromScroll() {
    if (_posts.isEmpty) {
      _currentIndex = 0;
      return;
    }
    final raw = (_scroll.offset - _headerOffset);
    final approx = (raw <= 0 ? 0 : raw / _approxItemExtent).round();
    final clamped = approx.clamp(0, _posts.length - 1);

    if (_currentIndex != clamped) {
      setState(() => _currentIndex = clamped);
    }
  }

  void _maybeSoftRefreshOnBottom() {
    if (!_scroll.hasClients) return;
    final max = _scroll.position.maxScrollExtent;
    final cur = _scroll.offset;
    if (max <= 0) return;
    if (cur > max - 120) {
      final now = DateTime.now();
      if (now.difference(_lastSoftRefresh).inSeconds >= 5) {
        _lastSoftRefresh = now;
        _softRefresh();
      }
    }
  }

  Future<void> _softRefresh() async {
    if (_targetUserId == null) return;
    await _fillCountsIfMissing(_posts);
    await _shuffleSuggestions();
    await _loadReelsViewsTotal(_targetUserId!);
    if (_isMounted) setState(() {});
  }

  void _wireVoiceAssistant() {
    VoiceAssistant.I.updateContext(
      getCurrentPostId: () {
        if (_posts.isEmpty) return null;
        final m = _posts[_currentIndex];
        final id = (m['id'] ?? m['post_id'])?.toString();
        return (id == null || id.isEmpty) ? null : id;
      },
      onRefresh: () async => _hardRefresh(),
      onSearch: (q) async {
        _searchCtrl.text = q;
        setState(() => _search = q);
        if (_targetUserId != null) await _loadUserPostsWithCache(_targetUserId!, q: q);
        if (_scroll.hasClients) {
          await _scroll.animateTo(0, duration: const Duration(milliseconds: 300), curve: Curves.easeOut);
        }
      },
      onNextPost: () async => _jumpToIndex((_currentIndex + 1).clamp(0, _posts.length - 1)),
      onPrevPost: () async => _jumpToIndex((_currentIndex - 1).clamp(0, _posts.length - 1)),
      onScrollDown: () async => _scrollBy(900),
      onScrollUp: () async => _scrollBy(-700),
      onOpenComments: (postId) async {
        if (!_isMounted) return;
        await Navigator.of(context).pushNamed('/posts/comments', arguments: postId);
        _softRefresh();
      },
      onShowEmail: () async => _setProfileFlag(field: 'show_email', value: true),
      onHideEmail: () async => _setProfileFlag(field: 'show_email', value: false),
      onShowPhone: () async => _setProfileFlag(field: 'show_phone', value: true),
      onHidePhone: () async => _setProfileFlag(field: 'show_phone', value: false),
      onOpenProfileByName: (name) async => _openProfileByName(name),
      onOpenProfileById: (id) async {
        if (!_isMounted) return;
        await Navigator.of(context).pushNamed('/profile', arguments: id);
        _hardRefresh();
      },
      onChangeAvatar: () async => _changeAvatar(),
      onChangeCover: () async => _changeCover(),
    );
  }

  Future<void> _scrollBy(double delta) async {
    if (!_scroll.hasClients) return;
    final target = (_scroll.offset + delta).clamp(0.0, _scroll.position.maxScrollExtent);
    await _scroll.animateTo(
      target,
      duration: const Duration(milliseconds: 320),
      curve: Curves.decelerate,
    );
  }

  Future<void> _jumpToIndex(int index) async {
    if (!_scroll.hasClients || _posts.isEmpty) return;
    final targetOffset = (_headerOffset + index * _approxItemExtent).clamp(
      0.0,
      _scroll.position.maxScrollExtent,
    );
    await _scroll.animateTo(
      targetOffset,
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
    );
  }

  Iterable<List<T>> _chunk<T>(List<T> list, int size) sync* {
    for (var i = 0; i < list.length; i += size) {
      final end = (i + i + size <= list.length) ? i + size : list.length;
      yield list.sublist(i, end);
    }
  }

  static String? _imageFromPost(Map<String, dynamic> post) {
    final img = (post['image_url'] ?? '').toString().trim();
    if (img.isNotEmpty) return img;

    final mu = (post['media_url'] ?? '').toString().trim();
    if (mu.isNotEmpty) return mu;

    return null;
  }

  static String? _getThumbnail(Map<String, dynamic> post) {
    final vjson = post['video_json'];
    if (vjson != null) {
      try {
        final m = vjson is Map<String, dynamic>
            ? vjson
            : Map<String, dynamic>.from(jsonDecode(vjson.toString()));
        final t = (m['thumbnail_url'] ?? m['video_thumb'] ?? '').toString().trim();
        if (t.isNotEmpty) return t;
      } catch (_) {}
    }

    final direct = (post['thumbnail_url'] ?? post['video_thumb'] ?? '').toString().trim();
    if (direct.isNotEmpty) return direct;

    final img = _imageFromPost(post);
    if (img != null) return img;

    final raw = post['media_urls'];
    if (raw is List && raw.isNotEmpty) {
      return raw.first.toString();
    }
    if (raw is String && raw.trim().isNotEmpty) {
      try {
        final dec = jsonDecode(raw);
        if (dec is List && dec.isNotEmpty) {
          return dec.first.toString();
        }
      } catch (_) {}
    }

    final poster = (post['poster_url'] ?? '').toString().trim();
    if (poster.isNotEmpty) return poster;

    return null;
  }

  static bool _isVideoFileStatic(String url) {
    if (url.isEmpty) return false;
    final lower = url.toLowerCase();
    return lower.endsWith('.mp4') ||
        lower.endsWith('.mov') ||
        lower.endsWith('.avi') ||
        lower.endsWith('.mkv') ||
        lower.endsWith('.webm') ||
        lower.endsWith('.flv') ||
        lower.contains('_240p.mp4') ||
        lower.contains('_480p.mp4') ||
        lower.contains('_720p.mp4');
  }
  
  static String? _getVideoUrlFromPost(Map<String, dynamic> post) {
    final vjson = post['video_json'];
    if (vjson != null) {
      try {
        final m = vjson is Map<String, dynamic>
            ? vjson
            : Map<String, dynamic>.from(jsonDecode(vjson.toString()));
        final url = (m['video_480p'] ?? m['video_240p'] ?? m['video_auto'] ?? m['video_url'] ?? '').toString().trim();
        if (url.isNotEmpty) return url;
      } catch (_) {}
    }

    final directUrls = [
      post['video_480p'],
      post['video_240p'],
      post['video_auto'],
      post['video_url']
    ];

    for (final url in directUrls) {
      final urlStr = (url ?? '').toString().trim();
      if (urlStr.isNotEmpty) return urlStr;
    }

    final mediaUrl = (post['media_url'] ?? '').toString().trim();
    if (mediaUrl.isNotEmpty && _isVideoFileStatic(mediaUrl)) {
      return mediaUrl;
    }

    return null;
  }

  static bool _hasVideo(Map<String, dynamic> post) {
    return _getVideoUrlFromPost(post) != null || (post['is_video'] == true);
  }

  static int? _getVideoDuration(Map<String, dynamic> post) {
    final duration = post['video_duration'];
    if (duration is int) return duration;
    if (duration is double) return duration.toInt();
    if (duration is String) {
      final parsed = int.tryParse(duration);
      if (parsed != null) return parsed;
    }
    return null;
  }

  static int? _getVideoSize(Map<String, dynamic> post) {
    final size = post['video_size'];
    if (size is int) return size;
    if (size is double) return size.toInt();
    if (size is String) {
      final parsed = int.tryParse(size);
      if (parsed != null) return parsed;
    }
    return null;
  }

  static bool _isReel(Map<String, dynamic> post) {
    final type = (post['type'] ?? post['post_type'] ?? '').toString().toLowerCase();
    final hasVideo = _hasVideo(post);
    return type == 'reel' || hasVideo;
  }

Future<List<Map<String, dynamic>>> _fetchUserReelsAsPosts(String userId, {String? q}) async {
  final List<Map<String, dynamic>> allReels = [];
  
  // ✅ المصدر الأول: جلب الريلز من جدول reels
  try {
    var reelsQuery = _sb
        .from('reels')
        .select('''
          id,
          author_id,
          author_name,
          author_avatar_url,
          caption,
          created_at,
          video_url,
          video_240p,
          video_480p,
          video_720p,
          video_auto,
          video_json,
          cover_url,
          thumbnail_url,
          media_urls,
          like_count,
          comment_count,
          share_count,
          save_count,
          view_count
        ''')
        .eq('author_id', userId);

    if (q != null && q.trim().isNotEmpty) {
      reelsQuery = reelsQuery.ilike('caption', '%${q.trim()}%');
    }

    final reelsRows = await reelsQuery.order('created_at', ascending: false);
    final reelsList = (reelsRows as List).cast<Map<String, dynamic>>();
    
    print('📊 تم جلب ${reelsList.length} ريلز من جدول reels');
    
    for (var reel in reelsList) {
      allReels.add(_normalizeReelMap(reel));
    }
  } catch (e) {
    print('⚠️ خطأ في جلب الريلز من reels: $e');
  }
  
  // ✅ المصدر الثاني: جلب الريلز من جدول posts (post_type = 'reel')
  try {
    var postsQuery = _sb
        .from('posts')
        .select('''
          id,
          author_id,
          caption,
          created_at,
          video_url,
          video_240p,
          video_480p,
          video_720p,
          video_auto,
          video_json,
          thumbnail_url,
          media_urls,
          likes_count,
          comments_count,
          shares_count,
          saves_count,
          views_count
        ''')
        .eq('author_id', userId)
        .eq('post_type', 'reel');

    if (q != null && q.trim().isNotEmpty) {
      postsQuery = postsQuery.ilike('caption', '%${q.trim()}%');
    }

    final postsRows = await postsQuery.order('created_at', ascending: false);
    final postsList = (postsRows as List).cast<Map<String, dynamic>>();
    
    print('📊 تم جلب ${postsList.length} ريلز من جدول posts (post_type=reel)');
    
    for (var post in postsList) {
      // ✅ جلب اسم المستخدم وصورته من جدول profiles
      String authorName = '';
      String authorAvatar = '';
      try {
        final profile = await _sb
            .from('profiles')
            .select('name, avatar_url')
            .eq('id', post['author_id'])
            .maybeSingle();
        if (profile != null) {
          authorName = profile['name'] ?? 'مستخدم';
          authorAvatar = profile['avatar_url'] ?? '';
        }
      } catch (_) {}
      
      final convertedPost = {
        'id': post['id'],
        'author_id': post['author_id'],
        'author_name': authorName,
        'author_avatar_url': authorAvatar,
        'caption': post['caption'],
        'created_at': post['created_at'],
        'video_url': post['video_url'],
        'video_240p': post['video_240p'],
        'video_480p': post['video_480p'],
        'video_720p': post['video_720p'],
        'video_auto': post['video_auto'],
        'video_json': post['video_json'],
        'cover_url': post['thumbnail_url'],
        'thumbnail_url': post['thumbnail_url'],
        'media_urls': post['media_urls'],
        'like_count': post['likes_count'] ?? 0,
        'comment_count': post['comments_count'] ?? 0,
        'share_count': post['shares_count'] ?? 0,
        'save_count': post['saves_count'] ?? 0,
        'view_count': post['views_count'] ?? 0,
      };
      allReels.add(_normalizeReelMap(convertedPost));
    }
  } catch (e) {
    print('⚠️ خطأ في جلب الريلز من posts: $e');
  }
  
  // ✅ إزالة التكرارات بناءً على id
  final uniqueReels = <String, Map<String, dynamic>>{};
  for (var reel in allReels) {
    final id = reel['id']?.toString() ?? '';
    if (id.isNotEmpty && !uniqueReels.containsKey(id)) {
      uniqueReels[id] = reel;
    }
  }
  
  final result = uniqueReels.values.toList();
  result.sort((a, b) {
    final dateA = DateTime.tryParse(a['created_at'] ?? '') ?? DateTime(1970);
    final dateB = DateTime.tryParse(b['created_at'] ?? '') ?? DateTime(1970);
    return dateB.compareTo(dateA);
  });
  
  print('✅ إجمالي الريلز بعد الدمج: ${result.length}');
  return result;
}

Future<void> _loadUserPostsWithCache(String userId, {String? q}) async {
  if (!_isMounted) return;
  
  try {
    // ✅ جلب المنشورات العادية فقط (ليست ريلز)
    PostgrestFilterBuilder postsQuery = _sb
        .from('posts_with_counts_view')
        .select(r'''
          id, author_id, author_name, author_avatar_url,
          content, media_url, media_urls, image_url, created_at, 
          video_url, post_type, video_json,
          v_likes_count, v_comments_count, v_saves_count, 
          v_views_count, v_shares_count,
          likes_count, comments_count, saves_count, 
          views_count, shares_count,
          is_liked, is_saved, type
        ''')
        .eq('author_id', userId)
        .neq('post_type', 'reel');  // ✅ استثناء الريلز من المنشورات العادية

    if (q != null && q.trim().isNotEmpty) {
      postsQuery = postsQuery.ilike('content', '%${q.trim()}%');
    }

    final rawPosts = await postsQuery.order('created_at', ascending: false).limit(100) as List;
    final posts = rawPosts
        .map<Map<String, dynamic>>((e) => Map<String, dynamic>.from(e as Map))
        .toList();

    print('📊 تم جلب ${posts.length} منشور عادي');

    // ✅ جلب الريلز من المصدرين (reels + posts)
    final reelsAsPosts = await _fetchUserReelsAsPosts(userId, q: q);

    if (!_isMounted) return;
    
    // ✅ دمج المنشورات والريلز
    final mergedPosts = _mergeAndSort(posts: posts, reels: reelsAsPosts);
    
    print('✅ تم الدمج: ${posts.length} منشور + ${reelsAsPosts.length} ريلز = ${mergedPosts.length} إجمالي');
    
    setState(() {
      _posts = mergedPosts;
      _cachedPosts = List.from(mergedPosts);
    });

    await _savePostsCache(_posts);
    _prefetchTop(2);
    await _fillCountsIfMissing(_posts);
    await _fillFlagsIfMissing(_posts);
    
  } catch (e) {
    debugPrint('loadUserPosts error: $e');
    
    // ✅ محاولة الفشل الاحتياطي
    try {
      // جلب المنشورات من PostBridge
      final posts = await PostBridge.fetchUserPosts(
        userId,
        q: q,
        fallbackAuthorName: _row?['name'],
        fallbackAuthorAvatar: _row?['avatar_url'],
        preferContain: true,
      );

      // جلب الريلز من الدالة المحسنة
      final reelsAsPosts = await _fetchUserReelsAsPosts(userId, q: q);

      // دمج وترتيب النتائج
      final merged = <Map<String, dynamic>>[
        ...posts.map(_normalizePostMap),
        ...reelsAsPosts,
      ]..sort((a, b) {
          final ta = DateTime.tryParse((a['created_at'] ?? '').toString()) ?? DateTime(1970);
          final tb = DateTime.tryParse((b['created_at'] ?? '').toString()) ?? DateTime(1970);
          return tb.compareTo(ta);
        });

      if (_isMounted) {
        setState(() {
          _posts = merged;
          _cachedPosts = List.from(merged);
          _currentIndex = 0;
        });
        
        await _savePostsCache(_posts);
        _prefetchTop(2);
        
        // ✅ إظهار رسالة للمستخدم
        if (_isMounted && context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('تم تحميل البيانات بنجاح'),
              backgroundColor: Colors.green,
              duration: Duration(seconds: 2),
            ),
          );
        }
      }
    } catch (err) {
      debugPrint('Fallback loadUserPosts error: $err');
      
      // ✅ في حالة فشل كل شيء، إظهار رسالة خطأ
      if (_isMounted && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('فشل تحميل البيانات: ${err.toString()}'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }
}

  Future<void> _fillFlagsIfMissing(List<Map<String, dynamic>> list) async {
    final uid = _sb.auth.currentUser?.id;
    if (uid == null || list.isEmpty) return;

    final needLiked = list.any((m) => m['is_liked'] == null);
    final needSaved = list.any((m) => m['is_saved'] == null);
    if (!needLiked && !needSaved) return;

    final ids = <String>{for (final m in list) (m['id'] ?? '').toString()};
    if (ids.isEmpty) return;

    if (needLiked) {
      for (final batch in _chunk(ids.toList(), 300)) {
        try {
          final rows = await _sb
              .from('likes')
              .select('post_id')
              .eq('user_id', uid)
              .inFilter('post_id', batch);
          final likedSet = {
            for (final r in (rows as List)) (r as Map)['post_id']?.toString()
          };
          for (final m in list) {
            if (m['is_liked'] == null) {
              m['is_liked'] = likedSet.contains(m['id']?.toString()) == true;
            }
          }
        } catch (_) {}
      }
    }

    if (needSaved) {
      for (final batch in _chunk(ids.toList(), 300)) {
        try {
          final rows = await _sb
              .from('saves')
              .select('post_id')
              .eq('user_id', uid)
              .inFilter('post_id', batch);
          final savedSet = {
            for (final r in (rows as List)) (r as Map)['post_id']?.toString()
          };
          for (final m in list) {
            if (m['is_saved'] == null) {
              m['is_saved'] = savedSet.contains(m['id']?.toString()) == true;
            }
          }
        } catch (_) {}
      }
    }
  }

  Future<void> _fillCountsIfMissing(List<Map<String, dynamic>> list) async {
    if (list.isEmpty) return;

    final ids = <String>{for (final m in list) (m['id'] ?? '').toString()};
    if (ids.isEmpty) return;

    bool needLikes   = list.any((m) => m['likes_count'] == null && (m['type'] != 'reel'));
    bool needComments= list.any((m) => m['comments_count'] == null && (m['type'] != 'reel'));
    bool needSaves   = list.any((m) => m['saves_count'] == null && (m['type'] != 'reel'));
    bool needViews   = list.any((m) => m['views_count'] == null);

    Future<Map<String, int>> _bulkCountByPostId(String table, Set<String> ids) async {
      final out = <String, int>{};
      if (ids.isEmpty) return out;
      for (final batch in _chunk(ids.toList(), 300)) {
        try {
          final rows = await _sb.from(table).select('post_id').inFilter('post_id', batch);
          for (final r in (rows as List)) {
            final pid = (r as Map)['post_id']?.toString();
            if (pid == null) continue;
            out.update(pid, (v) => v + 1, ifAbsent: () => 1);
          }
        } catch (_) {}
      }
      return out;
    }

    if (needLikes) {
      final map = await _bulkCountByPostId('likes', ids);
      for (final m in list) {
        if (m['type'] == 'reel') continue;
        m['likes_count'] = map[m['id']?.toString()] ?? (m['likes_count'] ?? 0);
      }
    }
    if (needComments) {
      final map = await _bulkCountByPostId('comments', ids);
      for (final m in list) {
        if (m['type'] == 'reel') continue;
        m['comments_count'] = map[m['id']?.toString()] ?? (m['comments_count'] ?? 0);
      }
    }
    if (needSaves) {
      final map = await _bulkCountByPostId('saves', ids);
      for (final m in list) {
        if (m['type'] == 'reel') continue;
        m['saves_count'] = map[m['id']?.toString()] ?? (m['saves_count'] ?? 0);
      }
    }

    if (needViews) {
      final map = await _bulkCountByPostId('views', ids);
      for (final m in list) {
        m['views_count'] = m['views_count'] ?? map[m['id']?.toString()] ?? 0;
      }
    }
  }

  Future<void> _loadReelsViewsTotal(String userId) async {
    try {
      final reelsRows = await _sb
          .from('reels')
          .select('id,view_count')
          .eq('author_id', userId);

      final reels = (reelsRows as List?)?.cast<Map<String, dynamic>>() ?? const [];
      final reelIds = reels.map((e) => (e['id'] ?? '').toString()).where((e) => e.isNotEmpty).toList();

      int total = 0;

      final innerSum = reels.fold<int>(0, (acc, e) => acc + ((e['view_count'] as num?)?.toInt() ?? 0));
      total = innerSum;

      Future<int> trySum(String table, String idCol) async {
        int s = 0;
        for (final batch in _chunk(reelIds, 500)) {
          try {
            final rows = await _sb.from(table).select(idCol).inFilter(idCol, batch);
            s += (rows as List).length;
          } catch (_) {}
        }
        return s;
      }

      if (total == 0 && reelIds.isNotEmpty) {
        final candidates = <Map<String, String>>[
          {'t': 'reel_views',  'c': 'reel_id'},
          {'t': 'reels_views', 'c': 'reel_id'},
          {'t': 'views_reels', 'c': 'reel_id'},
        ];
        for (final c in candidates) {
          final s = await trySum(c['t']!, c['c']!);
          if (s > 0) {
            total = s;
            break;
          }
        }
      }

      if (_isMounted) setState(() => _reelsViewsTotal = total);
    } catch (_) {
      if (_isMounted) setState(() => _reelsViewsTotal = 0);
    }
  }

  Future<void> _hardRefresh() async {
    if (_shouldPreventRefresh) {
      print('🚫 منع التحديث - العودة من الخلفية');
      return;
    }
    
    setState(() {
      _loading = true;
      _connectionError = null;
    });
    
    final isOnline = await _checkConnection();
    if (isOnline) {
      try {
        await _loadOnlineData();
        if (!_isMounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('تم تحديث الصفحة')),
        );
      } catch (e) {
        if (_isMounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('فشل التحديث: $e')),
          );
        }
      }
    } else {
      setState(() {
        _loading = false;
        _connectionError = 'لا يوجد اتصال بالإنترنت';
      });
    }
  }

  Future<void> _loadFriendsCount(String targetId) async {
    try {
      final rows = await _sb
          .from('friends')
          .select('user_a,user_b')
          .or('user_a.eq.$targetId,user_b.eq.$targetId');
      final cnt = (rows as List).length;
      if (_isMounted) setState(() => _friendsCount = cnt);
    } catch (_) {}
  }

  Future<void> _checkFriendship(String targetId) async {
    try {
      final me = _sb.auth.currentUser?.id;
      if (me == null || me == targetId) {
        if (_isMounted) setState(() => _isFriend = true);
        return;
      }
      final rows = await _sb
          .from('friends')
          .select('user_a,user_b')
          .or('(user_a.eq.$me.and(user_b.eq.$targetId)),(user_b.eq.$me.and(user_a.eq.$targetId))')
          .limit(1);
      if (_isMounted) setState(() => _isFriend = (rows as List).isNotEmpty);
    } catch (_) {
      if (_isMounted) setState(() => _isFriend = false);
    }
  }

  Future<void> _checkStoriesState(String userId) async {
    try {
      final nowIso = DateTime.now().toUtc().toIso8601String();
      final rows = await _sb
          .from('stories')
          .select('id, privacy, expires_at')
          .eq('user_id', userId)
          .gt('expires_at', nowIso)
          .order('created_at', ascending: false);

      bool hasPub = false;
      bool hasFrd = false;
      if (rows is List && rows.isNotEmpty) {
        for (final r in rows) {
          final privacy = (r['privacy'] ?? 'public').toString().toLowerCase();
          if (privacy == 'friends' || privacy == 'friends_only') {
            hasFrd = true;
          } else {
            hasPub = true;
          }
        }
      }
      if (_isMounted) {
        setState(() {
          _hasPublicStory = hasPub;
          _hasFriendsStory = !hasPub && hasFrd;
        });
      }
    } catch (_) {
      if (_isMounted) {
        setState(() {
          _hasPublicStory = false;
          _hasFriendsStory = false;
        });
      }
    }
  }

  void _setupProfileRealtime(String userId) {
    if (!_isOnline) return;
    
    _teardownProfileRealtime();
    
    bool _isUserRecord(Map<String, dynamic>? record, String userId) {
      if (record == null) return false;
      final authorId = record['author_id']?.toString();
      return authorId == userId;
    }
    
    _profilePostsRtCh = _sb
        .channel('profile_posts_live_$userId')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'posts',
          callback: (payload) async {
            final t = payload.eventType;
            final newRow = payload.newRecord;
            final oldRow = payload.oldRecord;
            
            if (!_isUserRecord(newRow ?? oldRow, userId)) return;
            
            final record = newRow ?? oldRow;
            if (record == null) return;
            
            final pid = record['id']?.toString();
            if (pid == null) return;
            
            if (t == 'INSERT' || t == 'UPDATE') {
              await _reloadProfilePostById(pid);
            } else if (t == 'DELETE') {
              if (_isMounted) {
                setState(() {
                  _posts.removeWhere((e) => (e['id'] ?? '').toString() == pid);
                  _cachedPosts.removeWhere((e) => (e['id'] ?? '').toString() == pid);
                });
                await _savePostsCache(_posts);
              }
            }
          },
        )
        .subscribe();
    
    _profileReelsRtCh = _sb
        .channel('profile_reels_live_$userId')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'reels',
          callback: (payload) async {
            final t = payload.eventType;
            final newRow = payload.newRecord;
            final oldRow = payload.oldRecord;
            
            if (!_isUserRecord(newRow ?? oldRow, userId)) return;
            
            final record = newRow ?? oldRow;
            if (record == null) return;
            
            final rid = record['id']?.toString();
            if (rid == null) return;
            
            if (t == 'INSERT' || t == 'UPDATE') {
              await _reloadProfileReelById(rid);
            } else if (t == 'DELETE') {
              final stableId = 'reel:$rid';
              if (_isMounted) {
                setState(() => _posts.removeWhere((e) => 
                    (e['id'] ?? '').toString() == stableId));
                _cachedPosts.removeWhere((e) => 
                    (e['id'] ?? '').toString() == stableId);
                await _savePostsCache(_posts);
              }
            }
          },
        )
        .subscribe();
  }

  Future<void> _reloadProfilePostById(String? postId) async {
    if (postId == null || postId.isEmpty) return;
    try {
      final rows = await _sb
          .from('posts_with_counts_view')
          .select(r'''
            id, author_id, author_name, author_avatar_url,
            content, media_url, media_urls, image_url, created_at, 
            video_url, post_type, video_json,
            v_likes_count, v_comments_count, v_saves_count, 
            v_views_count, v_shares_count,
            likes_count, comments_count, saves_count, 
            views_count, shares_count,
            is_liked, is_saved, type
          ''')
          .eq('id', postId)
          .limit(1);

      if (rows is List && rows.isNotEmpty) {
        final m = Map<String, dynamic>.from(rows.first as Map);
        final n = _normalizePostMap(m);

        final idx = _posts.indexWhere((e) => (e['id'] ?? '').toString() == postId);
        if (idx != -1 && _isMounted) {
          setState(() => _posts[idx] = n);
          if (idx < _cachedPosts.length) _cachedPosts[idx] = n;
          _prefetchMediaFor(n);
          await _savePostsCache(_posts);
        }
      }
    } catch (_) {}
  }

  Future<void> _reloadProfileReelById(String? reelId) async {
    if (reelId == null || reelId.isEmpty) return;
    try {
      final rows = await _sb
          .from('reels')
          .select('''
            id, author_id, caption, video_url, video_240p, video_480p, video_720p, video_auto,
            cover_url, thumbnail_url, created_at, video_json,
            like_count, comment_count, save_count, view_count
          ''')
          .eq('id', reelId)
          .limit(1);
          
      if (rows is List && rows.isNotEmpty) {
        final m = Map<String, dynamic>.from(rows.first as Map);
        final normalized = _normalizeReelMap(m);
        final stableId = 'reel:$reelId';
        
        final i = _posts.indexWhere((e) => (e['id'] ?? '').toString() == stableId);
        if (i != -1 && _isMounted) {
          setState(() => _posts[i] = normalized);
          if (i < _cachedPosts.length) _cachedPosts[i] = normalized;
          await _savePostsCache(_posts);
        } else if (_isMounted) {
          setState(() {
            _posts = [..._posts, normalized]..sort(_compareByCreatedAt);
            _cachedPosts = [..._cachedPosts, normalized]..sort(_compareByCreatedAt);
          });
          await _savePostsCache(_posts);
        }
      }
    } catch (_) {}
  }

  void _teardownProfileRealtime() {
    _profilePostsRtCh?.unsubscribe();
    _profilePostsRtCh = null;
    _profileReelsRtCh?.unsubscribe();
    _profileReelsRtCh = null;
  }

  void _setupOtherRealtime(String userId) {
    if (!_isOnline) return;
    
    _teardownOtherRealtime();

    bool _friendsPayloadInvolvesUser(dynamic payload, String uid) {
      final aNew = payload.newRecord?['user_a']?.toString();
      final bNew = payload.newRecord?['user_b']?.toString();
      final aOld = payload.oldRecord?['user_a']?.toString();
      final bOld = payload.oldRecord?['user_b']?.toString();
      return aNew == uid || bNew == uid || aOld == uid || bOld == uid;
    }

    _friendsCh = _sb
        .channel('profile_friends_$userId')
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'public',
          table: 'friends',
          callback: (payload) {
            if (_friendsPayloadInvolvesUser(payload, userId)) {
              _loadFriendsCount(userId);
            }
          },
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.delete,
          schema: 'public',
          table: 'friends',
          callback: (payload) {
            if (_friendsPayloadInvolvesUser(payload, userId)) {
              _loadFriendsCount(userId);
            }
          },
        )
        .subscribe();

    _commentsCh = _sb
        .channel('profile_comments_$userId')
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'public',
          table: 'comments',
          callback: (payload) {
            final postId = payload.newRecord['post_id']?.toString();
            if (postId == null) return;
            final idx = _posts.indexWhere((p) => p['id']?.toString() == postId);
            if (idx != -1) {
              final cur = (_posts[idx]['comments_count'] as int?) ?? 0;
              setState(() => _posts[idx]['comments_count'] = cur + 1);
              if (idx < _cachedPosts.length) _cachedPosts[idx] = _posts[idx];
              _savePostsCache(_posts);
            }
          },
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.delete,
          schema: 'public',
          table: 'comments',
          callback: (payload) {
            final postId = payload.oldRecord['post_id']?.toString();
            if (postId == null) return;
            final idx = _posts.indexWhere((p) => p['id']?.toString() == postId);
            if (idx != -1) {
              final cur = (_posts[idx]['comments_count'] as int?) ?? 0;
              setState(() => _posts[idx]['comments_count'] = (cur - 1).clamp(0, 1 << 31));
              if (idx < _cachedPosts.length) _cachedPosts[idx] = _posts[idx];
              _savePostsCache(_posts);
            }
          },
        )
        .subscribe();

    _likesCh = _sb
        .channel('profile_likes_$userId')
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'public',
          table: 'likes',
          callback: (payload) {
            final postId = payload.newRecord['post_id']?.toString();
            if (postId == null) return;
            final idx = _posts.indexWhere((p) => p['id']?.toString() == postId);
            if (idx != -1) {
              final cur = (_posts[idx]['likes_count'] as int?) ?? 0;
              setState(() => _posts[idx]['likes_count'] = cur + 1);
              if (idx < _cachedPosts.length) _cachedPosts[idx] = _posts[idx];
              _savePostsCache(_posts);
            }
          },
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.delete,
          schema: 'public',
          table: 'likes',
          callback: (payload) {
            final postId = payload.oldRecord['post_id']?.toString();
            if (postId == null) return;
            final idx = _posts.indexWhere((p) => p['id']?.toString() == postId);
            if (idx != -1) {
              final cur = (_posts[idx]['likes_count'] as int?) ?? 0;
              setState(() => _posts[idx]['likes_count'] = (cur - 1).clamp(0, 1 << 31));
              if (idx < _cachedPosts.length) _cachedPosts[idx] = _posts[idx];
              _savePostsCache(_posts);
            }
          },
        )
        .subscribe();
  }

  void _teardownOtherRealtime() {
    _friendsCh?.unsubscribe();
    _friendsCh = null;
    _likesCh?.unsubscribe();
    _likesCh = null;
    _commentsCh?.unsubscribe();
    _commentsCh = null;
  }

  void _setupPrivacyRealtime(String userId, String? viewerId) {
    if (!_isOnline) return;
    
    _teardownPrivacyRealtime();
    _privacyCh = _privacy.watchFlags(userId, onData: (_) async {
      final canView = await _privacy.canViewProfile(ownerId: userId, viewerId: viewerId);
      final canMsg  = await _privacy.canMessageUser(ownerId: userId, viewerId: viewerId);
      if (_isMounted) {
        setState(() {
          _canViewProfile = canView;
          _canMessage = canMsg;
        });
      }
    });
  }

  void _teardownPostsRealtime() {
    if (_postsChannel != null) {
      _sb.removeChannel(_postsChannel!);
      _postsChannel = null;
    }
  }

  void _teardownPrivacyRealtime() {
    if (_privacyCh != null) {
      _sb.removeChannel(_privacyCh!);
      _privacyCh = null;
    }
  }

  Future<void> _changeAvatar() async {
    if (!_isMe) return;
    final uid = _sb.auth.currentUser?.id;
    if (uid == null) return;

    final src = await showModalBottomSheet<ImageSource?>(
      context: context,
      builder: (_) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_library),
              title: const Text('اختيار من الاستوديو'),
              onTap: () => Navigator.pop(context, ImageSource.gallery),
            ),
            ListTile(
              leading: const Icon(Icons.photo_camera),
              title: const Text('التقاط من الكاميرا'),
              onTap: () => Navigator.pop(context, ImageSource.camera),
            ),
            const Divider(height: 0),
            ListTile(
              leading: const Icon(Icons.collections),
              title: const Text('سجلّ صور الملف'),
              onTap: () {
                Navigator.pop(context);
                _openPhotosViewer(initialType: _PhotoType.avatar);
              },
            ),
          ],
        ),
      ),
    );

    final source = src ?? ImageSource.gallery;
    try {
      final picked = await _picker.pickImage(source: source, imageQuality: 90);
      if (picked == null) return;
      final caption = await _promptForCaption('أضف وصفًا لصورة الملف (اختياري)');

      final path = 'avatars/$uid/${DateTime.now().microsecondsSinceEpoch}.jpg';
      final bytes = await picked.readAsBytes();
      await _sb.storage.from('avatars').uploadBinary(
        path,
        bytes,
        fileOptions: const FileOptions(upsert: false, contentType: 'image/jpeg'),
      );
      final url = _sb.storage.from('avatars').getPublicUrl(path);

      try {
        await _sb.from('profile_photos').insert({
          'user_id': uid,
          'url': url,
          'caption': caption,
          'created_at': DateTime.now().toUtc().toIso8601String(),
        });
      } catch (_) {}
      await _sb.from('profiles').update({'avatar_url': url}).eq('id', uid);

      await PostBridge.publishPost(
        authorId: uid,
        content: 'قام ${(_row?['name'] ?? 'المستخدم')} بتحديث صورة ملفه الشخصي',
        media: [url],
        privacy: ((_row?['friends_only_profile'] as bool?) ?? false) ? 'friends' : 'public',
      );

      await Future.wait<void>([
        _loadAvatarHistory(uid),
        _loadDataWithCache(),
      ]);
    } catch (e) {
      _snack('تعذّر تغيير صورة الملف: $e');
    }
  }

  Future<void> _changeCover() async {
    if (!_isMe) return;
    final uid = _sb.auth.currentUser?.id;
    if (uid == null) return;

    final action = await showModalBottomSheet<_CoverAction>(
      context: context,
      builder: (_) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_library),
              title: const Text('تغيير الغلاف (الاستوديو)'),
              onTap: () => Navigator.pop(context, _CoverAction.pickGallery),
            ),
            ListTile(
              leading: const Icon(Icons.tune),
              title: const Text('إعادة تموضع الغلاف'),
              onTap: () => Navigator.pop(context, _CoverAction.reposition),
            ),
            const Divider(height: 0),
            ListTile(
              leading: const Icon(Icons.collections),
              title: const Text('سجلّ صور الغلاف'),
              onTap: () {
                Navigator.pop(context);
                _openPhotosViewer(initialType: _PhotoType.cover);
              },
            ),
            const Divider(height: 0),
            ListTile(
              leading: const Icon(Icons.delete_outline, color: Colors.red),
              title: const Text('حذف الغلاف', style: TextStyle(color: Colors.red)),
              onTap: () => Navigator.pop(context, _CoverAction.remove),
            ),
          ],
        ),
      ),
    );

    if (action == null) return;

    try {
      if (action == _CoverAction.remove) {
        await _sb.from('profiles').update({'cover_url': null, 'cover_align_y': 0.0}).eq('id', uid);
        _snack('تم حذف الغلاف');
        await _loadCoverHistory(uid);
        await _loadDataWithCache();
        return;
      }

      if (action == _CoverAction.reposition) {
        await _openCoverPositioner();
        return;
      }

      final picked = await _picker.pickImage(source: ImageSource.gallery, imageQuality: 90);
      if (picked == null) return;
      final caption = await _promptForCaption('أضف وصفًا لصورة الغلاف (اختياري)');

      final path = 'covers/$uid/${DateTime.now().microsecondsSinceEpoch}.jpg';
      final bytes = await picked.readAsBytes();
      await _sb.storage.from('covers').uploadBinary(
        path,
        bytes,
        fileOptions: const FileOptions(upsert: false, contentType: 'image/jpeg'),
      );
      final url = _sb.storage.from('covers').getPublicUrl(path);

      try {
        await _sb.from('cover_photos').insert({
          'user_id': uid,
          'url': url,
          'caption': caption,
          'created_at': DateTime.now().toUtc().toIso8601String(),
        });
      } catch (_) {}

      await _sb.from('profiles').update({'cover_url': url, 'cover_align_y': 0.0}).eq('id', uid);

      await PostBridge.publishPost(
        authorId: uid,
        content: 'قام ${(_row?['name'] ?? 'المستخدم')} بتحديث صورة الغلاف',
        media: [url],
        privacy: ((_row?['friends_only_profile'] as bool?) ?? false) ? 'friends' : 'public',
      );

      await Future.wait<void>([
        _loadCoverHistory(uid),
        _loadDataWithCache(),
      ]);
    } catch (e) {
      _snack('تعذّر تحديث الغلاف: $e');
    }
  }

  Future<void> _openCoverPositioner() async {
    if (!_isMe) return;
    double tempY = _coverAlignY;
    final cover = _row?['cover_url'] as String?;
    final uid = _sb.auth.currentUser?.id;

    await showModalBottomSheet(
      isScrollControlled: true,
      context: context,
      builder: (_) {
        return Directionality(
          textDirection: TextDirection.rtl,
          child: SafeArea(
            child: StatefulBuilder(
              builder: (localCtx, setLocal) {
                return Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text('إعادة تموضع الغلاف',
                          style: Theme.of(localCtx).textTheme.titleMedium),
                      const SizedBox(height: 12),
                      AspectRatio(
                        aspectRatio: 16 / 6,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(12),
                          child: GestureDetector(
                            onVerticalDragUpdate: (d) {
                              tempY = (tempY + (d.delta.dy / 200)).clamp(-1.0, 1.0);
                              setLocal(() {});
                            },
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                if (cover != null)
                                  Image.network(
                                    cover,
                                    fit: BoxFit.cover,
                                    alignment: Alignment(0, tempY),
                                  )
                                else
                                  Container(color: Colors.black12),
                                const Align(
                                  alignment: Alignment.topCenter,
                                  child: Padding(
                                    padding: EdgeInsets.all(8.0),
                                    child: Icon(Icons.drag_handle),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          const Text('الأعلى'),
                          Expanded(
                            child: Slider(
                              value: tempY,
                              onChanged: (v) {
                                tempY = v;
                                setLocal(() {});
                              },
                              min: -1.0,
                              max: 1.0,
                            ),
                          ),
                          const Text('الأسفل'),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton(
                              onPressed: () {
                                tempY = 0.0;
                                setLocal(() {});
                              },
                              child: const Text('توسيط'),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: ElevatedButton.icon(
                              icon: const Icon(Icons.save),
                              label: const Text('حفظ'),
                              onPressed: () async {
                                Navigator.pop(localCtx);
                                if (uid != null) {
                                  if (_isMounted) setState(() => _coverAlignY = tempY);
                                  await _sb
                                      .from('profiles')
                                      .update({'cover_align_y': tempY})
                                      .eq('id', uid);
                                }
                              },
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        );
      },
    );
  }

  Future<String?> _promptForCaption(String label) async {
    final ctrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(label),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'نص قصير…'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('حفظ')),
        ],
      ),
    );
    return ok == true ? (ctrl.text.trim().isEmpty ? null : ctrl.text.trim()) : null;
  }

  void _openPhotosViewer({required _PhotoType initialType, int initialIndex = 0}) {
    final List<_PhotoItem> items = [];
    if (initialType == _PhotoType.avatar) {
      for (final r in _avatarHistory) {
        items.add(_PhotoItem(
          type: _PhotoType.avatar,
          id: (r['id'] ?? '').toString(),
          url: (r['url'] ?? '').toString(),
          caption: (r['caption'] as String?),
        ));
      }
      if (items.isEmpty) {
        final a = _row?['avatar_url'] as String?;
        if (a != null) {
          items.add(_PhotoItem(type: _PhotoType.avatar, id: 'current_avatar', url: a));
        }
      }
    } else {
      for (final r in _coverHistory) {
        items.add(_PhotoItem(
          type: _PhotoType.cover,
          id: (r['id'] ?? '').toString(),
          url: (r['url'] ?? '').toString(),
          caption: (r['caption'] as String?),
        ));
      }
      if (items.isEmpty) {
        final c = _row?['cover_url'] as String?;
        if (c != null) {
          items.add(_PhotoItem(type: _PhotoType.cover, id: 'current_cover', url: c));
        }
      }
    }

    if (items.isEmpty) {
      _snack(initialType == _PhotoType.avatar
          ? 'لا توجد صور ملف لعرضها'
          : 'لا توجد صور غلاف لعرضها');
      return;
    }

    int start = (initialIndex < 0 || initialIndex >= items.length) ? 0 : initialIndex;

    showDialog(
      context: context,
      barrierColor: Colors.black.withOpacity(.9),
      builder: (_) {
        final pageCtrl = PageController(initialPage: start);
        int cur = start;

        void goPrev() {
          if (cur <= 0) return;
          pageCtrl.previousPage(duration: const Duration(milliseconds: 220), curve: Curves.easeOut);
        }

        void goNext() {
          if (cur >= items.length - 1) return;
          pageCtrl.nextPage(duration: const Duration(milliseconds: 220), curve: Curves.easeOut);
        }

        return StatefulBuilder(
          builder: (ctx, setS) {
            final item = items[cur];

            return GestureDetector(
              onTap: () => Navigator.pop(ctx),
              child: Scaffold(
                backgroundColor: Colors.transparent,
                body: SafeArea(
                  child: Container(
                    width: double.infinity,
                    height: double.infinity,
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      children: [
                        Row(
                          children: [
                            IconButton(
                              onPressed: () => Navigator.pop(ctx),
                              icon: const Icon(Icons.close, color: Colors.white),
                            ),
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                              decoration: BoxDecoration(
                                color: Colors.white.withOpacity(.12),
                                borderRadius: BorderRadius.circular(16),
                              ),
                              child: Text(
                                initialType == _PhotoType.avatar ? 'صورة الملف' : 'صورة الغلاف',
                                style: const TextStyle(color: Colors.white),
                              ),
                            ),
                            const Spacer(),
                          ],
                        ),

                        Expanded(
                          child: Stack(
                            children: [
                              PageView.builder(
                                controller: pageCtrl,
                                onPageChanged: (i) => setS(() => cur = i),
                                itemCount: items.length,
                                itemBuilder: (_, i) {
                                  final it = items[i];
                                  return Center(
                                    child: InteractiveViewer(
                                      minScale: .8,
                                      maxScale: 5,
                                      child: Image.network(
                                        it.url,
                                        fit: BoxFit.contain,
                                        errorBuilder: (_, __, ___) =>
                                            const Icon(Icons.broken_image, size: 64, color: Colors.white),
                                      ),
                                    ),
                                  );
                                },
                              ),

                              if (items.length > 1) ...[
                                Align(
                                  alignment: Alignment.centerLeft,
                                  child: IconButton.filled(
                                    style: IconButton.styleFrom(
                                      backgroundColor: Colors.black45,
                                      foregroundColor: Colors.white,
                                    ),
                                    onPressed: cur > 0 ? goPrev : null,
                                    icon: const Icon(Icons.chevron_left_rounded, size: 32),
                                  ),
                                ),
                                Align(
                                  alignment: Alignment.centerRight,
                                  child: IconButton.filled(
                                    style: IconButton.styleFrom(
                                      backgroundColor: Colors.black45,
                                      foregroundColor: Colors.white,
                                    ),
                                    onPressed: cur < items.length - 1 ? goNext : null,
                                    icon: const Icon(Icons.chevron_right_rounded, size: 32),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),

                        if (items.length > 1)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 6, top: 4),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: List.generate(
                                items.length,
                                (i) => Container(
                                  width: 8,
                                  height: 8,
                                  margin: const EdgeInsets.symmetric(horizontal: 3),
                                  decoration: BoxDecoration(
                                    color: i == cur ? Colors.white : Colors.white24,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                              ),
                            ),
                          ),

                        Column(
                          children: [
                            if ((item.caption ?? '').isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 6),
                                child: Text(
                                  item.caption!,
                                  style: const TextStyle(color: Colors.white70),
                                  textAlign: TextAlign.center,
                                ),
                              ),
                            Row(
                              children: [
                                if (_isMe)
                                  Expanded(
                                    child: OutlinedButton.icon(
                                      style: OutlinedButton.styleFrom(
                                        foregroundColor: Colors.white,
                                        side: BorderSide(color: Colors.white.withOpacity(.5)),
                                      ),
                                      onPressed: () {
                                        final uid = _sb.auth.currentUser!.id;
                                      },
                                      icon: const Icon(Icons.check_circle_outline),
                                      label: const Text('تعيين الحالية'),
                                    ),
                                  ),
                                if (_isMe) const SizedBox(width: 8),
                                if (_isMe)
                                  IconButton(
                                    tooltip: 'تعديل الوصف',
                                    onPressed: () async {
                                      final cap = await _promptForCaption('تعديل الوصف');
                                      if (cap == null) return;
                                      try {
                                        if (initialType == _PhotoType.avatar &&
                                            item.id.isNotEmpty &&
                                            item.id != 'current_avatar') {
                                          await _sb.from('profile_photos').update({'caption': cap}).eq('id', item.id);
                                          await _loadAvatarHistory(_targetUserId!);
                                        } else if (initialType == _PhotoType.cover &&
                                            item.id.isNotEmpty &&
                                            item.id != 'current_cover') {
                                          await _sb.from('cover_photos').update({'caption': cap}).eq('id', item.id);
                                          await _loadCoverHistory(_targetUserId!);
                                        }
                                      } catch (_) {}
                                    },
                                    icon: const Icon(Icons.edit, color: Colors.white70),
                                  ),
                                if (_isMe)
                                  IconButton(
                                    tooltip: 'حذف',
                                    onPressed: () async {
                                      try {
                                        if (initialType == _PhotoType.avatar &&
                                            item.id.isNotEmpty &&
                                            item.id != 'current_avatar') {
                                          await _sb.from('profile_photos').delete().eq('id', item.id);
                                          await _loadAvatarHistory(_targetUserId!);
                                        } else if (initialType == _PhotoType.cover &&
                                            item.id.isNotEmpty &&
                                            item.id != 'current_cover') {
                                          await _sb.from('cover_photos').delete().eq('id', item.id);
                                          await _loadCoverHistory(_targetUserId!);
                                        }
                                        items.removeAt(cur);
                                        if (items.isEmpty) {
                                          if (_isMounted) Navigator.pop(ctx);
                                        } else {
                                          setS(() {
                                            cur = cur.clamp(0, items.length - 1);
                                          });
                                        }
                                      } catch (e) {
                                        _snack('تعذّر الحذف');
                                      }
                                    },
                                    icon: const Icon(Icons.delete_outline, color: Colors.redAccent),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 6),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _loadLinkedAccounts() async {
    try {
      final me = _sb.auth.currentUser?.id;
      if (me == null) return;
      final rows = await _sb
          .from('linked_accounts')
          .select('account_id,account_name,account_avatar')
          .eq('owner_id', me);
      _linkedAccounts = (rows as List?)
              ?.map((e) => {
                    'id': e['account_id'],
                    'name': e['account_name'],
                    'avatar': e['account_avatar'],
                  })
              .cast<Map<String, dynamic>>()
              .toList() ??
          [];
      if (_isMounted) setState(() {});
    } catch (_) {}
  }

  Future<void> _addLinkedAccount() async {
    final idCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('إضافة حساب محفوظ'),
        content: TextField(
          controller: idCtrl,
          decoration: const InputDecoration(hintText: 'أدخل معرّف الحساب (id)'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('حفظ')),
        ],
      ),
    );
    if (ok != true) return;
    final otherId = idCtrl.text.trim();
    if (otherId.isEmpty) return;

    try {
      final me = _sb.auth.currentUser?.id;
      if (me == null) return;
      final row =
          await _sb.from('profiles').select('name,avatar_url').eq('id', otherId).maybeSingle();
      await _sb.from('linked_accounts').upsert({
        'owner_id': me,
        'account_id': otherId,
        'account_name': (row?['name'] ?? 'مستخدم'),
        'account_avatar': row?['avatar_url'],
      });
      await _loadLinkedAccounts();
      _snack('تم الحفظ');
    } catch (_) {
      _snack('تعذّر الإضافة');
    }
  }

  Future<void> _removeLinkedAccount(String id) async {
    try {
      final me = _sb.auth.currentUser?.id;
      if (me == null) return;
      await _sb.from('linked_accounts').delete().match({'owner_id': me, 'account_id': id});
      await _loadLinkedAccounts();
      _snack('تم الحذف');
    } catch (_) {}
  }

  Future<void> _loadAvatarHistory(String userId) async {
    try {
      final rows = await _sb
          .from('profile_photos')
          .select('id,url,caption,created_at')
          .eq('user_id', userId)
          .order('created_at', ascending: false);
      if (_isMounted) {
        setState(() => _avatarHistory = (rows as List).cast<Map<String, dynamic>>());
      }
    } catch (_) {
      if (_isMounted) setState(() => _avatarHistory = []);
    }
  }

  Future<void> _loadCoverHistory(String userId) async {
    try {
      final rows = await _sb
          .from('cover_photos')
          .select('id,url,caption,created_at')
          .eq('user_id', userId)
          .order('created_at', ascending: false);
      if (_isMounted) {
        setState(() => _coverHistory = (rows as List).cast<Map<String, dynamic>>());
      }
    } catch (_) {
      if (_isMounted) setState(() => _coverHistory = []);
    }
  }

  Future<void> _setProfileFlag({required String field, required bool value}) async {
    if (!_isMe) {
      _snack('هذا الإعداد يخص حسابك فقط');
      return;
    }
    final uid = _sb.auth.currentUser?.id;
    if (uid == null) return;
    try {
      await _sb.from('profiles').update({field: value}).eq('id', uid);
      setState(() {
        _row = {...?_row, field: value};
      });
      _snack(value ? 'تم التفعيل' : 'تم الإيقاف');
    } catch (e) {
      _snack('تعذّر تحديث الإعداد: $e');
    }
  }

  Future<void> _openProfileByName(String name) async {
    try {
      final rows = await _sb
          .from('profiles')
          .select('id,name')
          .filter('name', 'ilike', '%$name%')
          .limit(1);
      if (rows is List && rows.isNotEmpty) {
        final id = (rows.first['id'] ?? '').toString();
        if (id.isNotEmpty && _isMounted) {
          Navigator.of(context).pushNamed('/profile', arguments: id);
        }
      } else {
        _snack('لم أجد حسابًا بهذا الاسم');
      }
    } catch (e) {
      _snack('تعذّر فتح الحساب: $e');
    }
  }

  Future<void> _loadSuggestions({bool reset = false, bool append = false}) async {
    if (_loadingSuggest) return;
    final me = _sb.auth.currentUser?.id;
    if (me == null) return;

    setState(() => _loadingSuggest = true);
    try {
      if (reset) {
        _suggestPage = 0;
        _suggested.clear();
      }

      final limit = 20;
      final offset = _suggestPage * limit;

      List rows;

      try {
        final rpc = await _sb.rpc('suggest_people', params: {
          'viewer_id': me,
          'limit_count': limit,
          'offset_count': offset,
        });
        rows = (rpc as List?) ?? [];
      } catch (_) {
        final profs = await _sb
            .from('profiles')
            .select('id,name,avatar_url,created_at')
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
          if (pid.isEmpty || myFriends.contains(pid)) continue;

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
          rows.add({
            'id': pid,
            'name': p['name'],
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
        await _shuffleSuggestions();
      }
    } catch (_) {
    } finally {
      if (_isMounted) setState(() => _loadingSuggest = false);
    }
  }

  Future<void> _shuffleSuggestions() async {
    if (_suggested.isEmpty) return;
    final rand = Random(_suggestSeed);
    _suggested.sort((a, b) {
      final am = (a['mutual_count'] ?? 0) as int;
      final bm = (b['mutual_count'] ?? 0) as int;
      final cmp = bm.compareTo(am);
      if (cmp != 0) return cmp;
      return rand.nextBool() ? 1 : -1;
    });
  }

  Widget _suggestionsStrip({required String title}) {
    if (_suggested.isEmpty) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 8),
        Row(
          children: [
            const Icon(Icons.person_add_alt_1_outlined, size: 18),
            const SizedBox(width: 6),
            Text(title, style: Theme.of(context).textTheme.titleMedium),
            const Spacer(),
            TextButton(
              onPressed: _loadingSuggest ? null : () => _loadSuggestions(append: true),
              child: _loadingSuggest
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Text('عرض المزيد'),
            ),
          ],
        ),
        const SizedBox(height: 6),
        SizedBox(
          height: 140,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 4),
            itemBuilder: (ctx, i) {
              final u = _suggested[i % _suggested.length];
              return _SuggestedMiniCard(
                user: u,
                currentUserId: _sb.auth.currentUser?.id,
              );
            },
            separatorBuilder: (_, __) => const SizedBox(width: 8),
            itemCount: min(_suggested.length, 24),
          ),
        ),
        const SizedBox(height: 8),
      ],
    );
  }

  Future<void> _openChatWithProfileOwner() async {
    if (!_canMessage) {
      _snack('قام المستخدم بقفل الرسائل');
      return;
    }

    final lockMessages = (_row?['lock_messages'] as bool?) ?? false;
    final hideBtn = (_row?['hide_message_button'] as bool?) ?? false;
    if (lockMessages || hideBtn) {
      _snack('قام المستخدم بقفل الرسائل');
      return;
    }

    final me = _sb.auth.currentUser?.id;
    final other = _row?['id'] as String?;
    if (me == null || other == null || me == other) return;

    if (!_isMounted) return;
    Navigator.of(context).pushNamed(
      MessagesScreenPS.route,
      arguments: {'otherUserId': other},
    );
  }

  Future<void> _openSettings() async {
    if (!_isMe) return;
    if (!_isMounted) return;
    Navigator.of(context).pushNamed(ProfileSettingsScreen.route);
  }

  Widget _sectionHeader(BuildContext ctx, String title, IconData icon) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6, top: 6),
      child: Row(
        children: [
          Icon(icon, size: 20, color: Theme.of(ctx).colorScheme.primary),
          const SizedBox(width: 6),
          Text(
            title,
            style: Theme.of(ctx)
                .textTheme
                .titleSmall
                ?.copyWith(fontWeight: FontWeight.w700),
          ),
        ],
      ),
    );
  }

  void _snack(String msg) {
    if (!_isMounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    
    if (_loading && _row == null) {
      return Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          backgroundColor: Colors.transparent,
          body: Container(
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Color(0xFF0E0F13),
                  Color(0xFF12141A),
                  Color(0xFF0A0B0F),
                ],
              ),
            ),
            child: const Center(child: CircularProgressIndicator()),
          ),
        ),
      );
    }

    if (_error != null && _row == null) {
      return Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          backgroundColor: Colors.transparent,
          body: Container(
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Color(0xFF0E0F13),
                  Color(0xFF12141A),
                  Color(0xFF0A0B0F),
                ],
              ),
            ),
            child: Center(child: Text('خطأ: $_error', style: const TextStyle(color: Colors.white))),
          ),
        ),
      );
    }

    final name = (_row?['name'] as String?)?.trim();
    final avatar = _row?['avatar_url'] as String?;
    final cover = _row?['cover_url'] as String?;
    final gender = _row?['gender'] as String?;

    BoxDecoration _avatarRingDecoration(BuildContext ctx) {
      if (_hasPublicStory) {
        return const BoxDecoration(
          shape: BoxShape.circle,
          gradient: LinearGradient(colors: [Colors.green, Colors.red]),
        );
      } else if (_hasFriendsStory) {
        return BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: Colors.red, width: 3),
        );
      }
      return BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: Colors.white, width: 2),
      );
    }

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: Stack(
          children: [
            Container(
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Color(0xFF0E0F13),
                    Color(0xFF12141A),
                    Color(0xFF0A0B0F),
                  ],
                ),
              ),
            ),
            
            Positioned.fill(
              child: IgnorePointer(
                child: Center(
                  child: Container(
                    width: 400,
                    height: 400,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: _currentAmbientColor.withOpacity(0.1),
                      boxShadow: [
                        BoxShadow(
                          color: _currentAmbientColor.withOpacity(0.2),
                          blurRadius: 100,
                          spreadRadius: 40,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            
            SafeArea(
              child: NestedScrollView(
                controller: _scroll,
                headerSliverBuilder: (ctx, inner) => [
                  SliverToBoxAdapter(
                    child: Column(
                      children: [
                        GestureDetector(
                          onTap: () => _openPhotosViewer(initialType: _PhotoType.cover),
                          child: Stack(
                            children: [
                              Container(
                                height: 200,
                                width: double.infinity,
                                child: cover != null
                                    ? Image.network(
                                        cover,
                                        fit: BoxFit.cover,
                                        alignment: Alignment(0, _coverAlignY),
                                      )
                                    : Container(
                                        decoration: BoxDecoration(
                                          gradient: LinearGradient(
                                            begin: Alignment.topRight,
                                            end: Alignment.bottomLeft,
                                            colors: [
                                              AppColors.ambientBlue.withOpacity(.45),
                                              AppColors.ambientPurple.withOpacity(.25),
                                            ],
                                          ),
                                        ),
                                      ),
                              ),
                              Container(
                                height: 200,
                                decoration: const BoxDecoration(
                                  gradient: LinearGradient(
                                    begin: Alignment.topCenter,
                                    end: Alignment.bottomCenter,
                                    colors: [Colors.transparent, Colors.black38],
                                  ),
                                ),
                              ),
                              if (_isMe)
                                Positioned(
                                  right: 12,
                                  bottom: 12,
                                  child: ElevatedButton.icon(
                                    style: ElevatedButton.styleFrom(
                                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                      backgroundColor: Colors.black45,
                                      foregroundColor: Colors.white,
                                    ),
                                    onPressed: _changeCover,
                                    icon: const Icon(Icons.image_outlined),
                                    label: const Text('تعديل الغلاف'),
                                  ),
                                ),
                            ],
                          ),
                        ).animate().fadeIn(duration: 600.ms),
                        
                        Transform.translate(
                          offset: const Offset(0, -40),
                          child: GestureDetector(
                            onTap: () => _openPhotosViewer(initialType: _PhotoType.avatar),
                            child: Container(
                              width: 120,
                              height: 120,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: _currentAmbientColor.withOpacity(0.5),
                                  width: 3,
                                ),
                                boxShadow: [
                                  BoxShadow(
                                    color: _currentAmbientColor.withOpacity(0.3),
                                    blurRadius: 20,
                                    spreadRadius: 5,
                                  ),
                                ],
                              ),
                              child: Stack(
                                children: [
                                  CircleAvatar(
                                    radius: 56,
                                    backgroundColor: AppColors.bgSecondary,
                                    backgroundImage: avatar != null ? NetworkImage(avatar) : null,
                                    child: avatar == null
                                        ? Icon(Icons.person, size: 56, color: AppColors.textSecondary)
                                        : null,
                                  ),
                                  if (_isMe)
                                    Positioned(
                                      right: 2,
                                      bottom: 2,
                                      child: InkWell(
                                        onTap: _changeAvatar,
                                        borderRadius: BorderRadius.circular(16),
                                        child: Container(
                                          decoration: BoxDecoration(
                                            color: Colors.black54,
                                            borderRadius: BorderRadius.circular(16),
                                          ),
                                          padding: const EdgeInsets.all(6),
                                          child: const Icon(Icons.camera_alt,
                                              size: 18, color: Colors.white),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ).animate().fadeIn(duration: 600.ms).scale(delay: 200.ms),
                        
                        Transform.translate(
                          offset: const Offset(0, -30),
                          child: Text(
                            name ?? 'مستخدم',
                            style: GoogleFonts.cairo(
                              fontSize: 28,
                              fontWeight: FontWeight.w700,
                              color: AppColors.textPrimary,
                            ),
                          ),
                        ).animate().fadeIn(duration: 600.ms, delay: 300.ms),
                        
                        if (_isMe)
                          Transform.translate(
                            offset: const Offset(0, -25),
                            child: IconButton(
                              icon: const Icon(Icons.settings, color: Colors.deepPurple),
                              onPressed: _openSettings,
                            ),
                          ).animate().fadeIn(duration: 600.ms, delay: 400.ms),
                        
                        const SizedBox(height: 8),
                        _buildGlassCard(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (gender != null && gender.isNotEmpty)
                                Row(
                                  children: [
                                    Icon(Icons.person_outline, size: 20, color: AppColors.textSecondary),
                                    const SizedBox(width: 8),
                                    Text(
                                      'النوع: $gender',
                                      style: GoogleFonts.cairo(
                                        fontSize: 16,
                                        color: AppColors.textSecondary,
                                      ),
                                    ),
                                  ],
                                ),
                              
                              const SizedBox(height: 16),
                              _AnimatedSearchBar(
                                controller: _searchCtrl,
                                onSearch: (query) {
                                  if (_targetUserId != null) {
                                    _loadUserPostsWithCache(_targetUserId!, q: query);
                                  }
                                },
                              ),
                            ],
                          ),
                        ).animate().fadeIn(duration: 600.ms, delay: 500.ms),
                      ],
                    ),
                  ),
                  if (_connectionError != null)
                    SliverToBoxAdapter(
                      child: Container(
                        width: double.infinity,
                        color: Colors.orange.shade50,
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                        child: Row(
                          children: [
                            Icon(Icons.wifi_off, size: 16, color: Colors.orange.shade700),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                _connectionError!,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: Colors.orange.shade800,
                                ),
                              ),
                            ),
                            if (!_isOnline)
                              TextButton(
                                onPressed: () async {
                                  setState(() => _loading = true);
                                  await Future.delayed(const Duration(seconds: 1));
                                  await _loadDataWithCache();
                                },
                                child: Text(
                                  'فحص الاتصال',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: Colors.orange.shade800,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                ],
                body: VisibilityDetector(
                  key: const Key('profile-page-visible'),
                  onVisibilityChanged: (info) {
                    final v = info.visibleFraction > 0.0;
                    if (v != _pageVisible && _isMounted) {
                      setState(() => _pageVisible = v);
                    }
                  },
                  child: RefreshIndicator(
                    onRefresh: _hardRefresh,
                    child: 
                      (_cachedPosts.isNotEmpty && _posts.isEmpty)
                          ? ListView.separated(
                              padding: const EdgeInsets.only(top: 12, bottom: 12),
                              itemCount: _cachedPosts.length,
                              itemBuilder: (ctx, i) => _buildProfilePostItem(_cachedPosts[i], i),
                              separatorBuilder: (_, __) => const _FeedSeparator(),
                            )
                          : (_loading && _posts.isEmpty)
                              ? const Center(child: CircularProgressIndicator())
                              : (!_pageVisible)
                                  ? ListView(
                                      padding: const EdgeInsets.only(top: 12, bottom: 12),
                                      children: const [],
                                    )
                                  : (_posts.isEmpty && _connectionError != null && _row == null)
                                      ? Center(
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
                                                  _connectionError!,
                                                  textAlign: TextAlign.center,
                                                  style: const TextStyle(
                                                    color: Colors.grey,
                                                    fontSize: 16,
                                                  ),
                                                ),
                                                const SizedBox(height: 20),
                                                if (_isOnline)
                                                  ElevatedButton(
                                                    onPressed: _hardRefresh,
                                                    style: ElevatedButton.styleFrom(
                                                      backgroundColor: const Color(0xFF1877F2),
                                                      foregroundColor: Colors.white,
                                                    ),
                                                    child: const Text('حاول مرة أخرى'),
                                                  ),
                                              ],
                                            ),
                                          ),
                                        )
                                      : _posts.isEmpty
                                          ? const Center(
                                              child: Text('لا توجد منشورات بعد', style: TextStyle(color: Colors.white70)),
                                            )
                                          : ListView.separated(
                                              padding: const EdgeInsets.only(top: 12, bottom: 12),
                                              itemCount: _posts.length,
                                              itemBuilder: (ctx, i) => _buildProfilePostItem(_posts[i], i),
                                              separatorBuilder: (_, __) => const _FeedSeparator(),
                                            ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ✅ دالة بناء عنصر المنشور - تستخدم PostCard فقط
  Widget _buildProfilePostItem(Map<String, dynamic> m, int index) {
    // ✅ استخدام id ثابت لتجنب إعادة بناء الـ widget
    final String stableId = (m['id'] ?? m['reel_id'] ?? '').toString();
    
    // ✅ إذا كان id فارغ، استخدم معرف فريد ثابت
    final String finalKey = stableId.isNotEmpty 
        ? stableId 
        : 'post_${index}_${m['created_at'] ?? ''}';

    final List<Widget> children = [];

    if (_suggested.isNotEmpty && _shouldShowSuggestionsBefore(index)) {
      children.add(_suggestionsStrip(title: 'أشخاص مقترحون'));
      children.add(const SizedBox(height: 8));
    }

    children.add(
      RepaintBoundary(
        child: Padding(
          padding: const EdgeInsets.only(bottom: 0),
          child: PostCard(
            key: ValueKey(finalKey),  // ✅ استخدام id ثابت
            post: m,
            openInPlayer: true,  // ✅ إضافة هذا السطر لفتح عارض الفيديو عند النقر
            pageVisible: _pageVisible,
            listIndex: index,
            onChanged: (updated) {
              setState(() {
                if (index < _posts.length) _posts[index] = updated;
                if (index < _cachedPosts.length) _cachedPosts[index] = updated;
              });
              _savePostsCache(_posts);
            },
            onDeleted: () {
              setState(() {
                _posts.removeWhere((e) =>
                    (e['id'] ?? '').toString() == stableId);
                _cachedPosts.removeWhere((e) =>
                    (e['id'] ?? '').toString() == stableId);
              });
              _savePostsCache(_posts);
            },
            onRequireReloadAll: () async {
              if (_targetUserId != null) {
                await _loadUserPostsWithCache(_targetUserId!, q: _search);
                _prefetchTop(2);
              }
            },
            onOpenReelCarousel: null, // ✅ لا نحتاج لفتح عارض الريلز
          ),
        ).animate().fadeIn(
          duration: 400.ms,
          delay: (index * 50).ms,
        ),
      ),
    );

    // ✅ الحل الأساسي لمشكلة Overflow - إضافة mainAxisSize: MainAxisSize.min
    return Column(
      mainAxisSize: MainAxisSize.min,  // ✅ هذا السطر يحل مشكلة التجاوز
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );
  }

  Widget _buildGlassCard({required Widget child}) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(22),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
          child: Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: AppColors.bgGlass,
              borderRadius: BorderRadius.circular(22),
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

  bool _shouldShowSuggestionsBefore(int postIndex) {
    if (postIndex == 10) return true;
    if (postIndex > 10 && ((postIndex - 10) % 20 == 0)) return true;
    return false;
  }

  void _replaceItemById(Map<String, dynamic> updated) {
    final id = updated['id'];
    if (id == null) return;
    final idx = _posts.indexWhere((p) => p['id'] == id);
    if (idx != -1) {
      if (_hasVideo(updated) && updated['thumbnail_url'] == null) {
        final thumb = _getThumbnail(updated);
        if (thumb != null) {
          updated['thumbnail_url'] = thumb;
        }
      }
      setState(() => _posts[idx] = updated);
      if (idx < _cachedPosts.length) _cachedPosts[idx] = updated;
      _savePostsCache(_posts);
    }
  }

  void _removeItemById(String id) {
    setState(() {
      _posts.removeWhere((p) => p['id'] == id);
      _cachedPosts.removeWhere((p) => p['id'] == id);
    });
    _savePostsCache(_posts);
  }
}

// ✅ فاصل الخلاصة
class _FeedSeparator extends StatelessWidget {
  const _FeedSeparator();

  @override
  Widget build(BuildContext context) {
    return Column(
      children: const [
        SizedBox(height: 8),
        Divider(height: 1, thickness: 0.6, color: Color(0x14FFFFFF)),
        SizedBox(height: 8),
        ColoredBox(
          color: Color(0xFF1A1C24),
          child: SizedBox(height: 10, width: double.infinity),
        ),
      ],
    );
  }
}

// ✅ زر البحث المتحرك
class _AnimatedSearchBar extends StatefulWidget {
  final TextEditingController controller;
  final ValueChanged<String> onSearch;

  const _AnimatedSearchBar({
    required this.controller,
    required this.onSearch,
  });

  @override
  __AnimatedSearchBarState createState() => __AnimatedSearchBarState();
}

class __AnimatedSearchBarState extends State<_AnimatedSearchBar>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<Color?> _animation;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 3),
    )..repeat(reverse: true);

    _animation = ColorTween(
      begin: AppColors.ambientBlue,
      end: AppColors.ambientPurple,
    ).animate(_controller);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _animation,
      builder: (context, child) {
        return Container(
          padding: const EdgeInsets.all(2),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [
                _animation.value!,
                AppColors.ambientPurple,
                _animation.value!.withOpacity(0.7),
              ],
            ),
            borderRadius: BorderRadius.circular(30),
            boxShadow: [
              BoxShadow(
                color: _animation.value!.withOpacity(0.3),
                blurRadius: 20,
                spreadRadius: 5,
              ),
            ],
          ),
          child: Container(
            decoration: BoxDecoration(
              color: AppColors.bgSecondary,
              borderRadius: BorderRadius.circular(28),
            ),
            child: TextField(
              controller: widget.controller,
              decoration: InputDecoration(
                hintText: 'بحث في منشورات الملف...',
                hintStyle: const TextStyle(color: AppColors.textSecondary),
                prefixIcon: Icon(Icons.search, color: AppColors.ambientBlue),
                suffixIcon: widget.controller.text.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear, color: Colors.redAccent),
                        onPressed: () {
                          widget.controller.clear();
                          widget.onSearch('');
                        },
                      )
                    : null,
                border: InputBorder.none,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 15,
                ),
              ),
              onChanged: widget.onSearch,
              style: const TextStyle(fontSize: 16, color: AppColors.textPrimary),
            ),
          ),
        );
      },
    );
  }
}

// ======= الكروت المساعدة =======
class _InfoRow extends StatelessWidget {
  final String label;
  final String value;
  final bool visible;

  const _InfoRow({
    required this.label,
    required this.value,
    required this.visible,
  });

  @override
  Widget build(BuildContext context) {
    if (!visible) return const SizedBox.shrink();

    final bool isAscii = RegExp(r'^[\x00-\x7F]+$').hasMatch(value);
    final dir = isAscii ? TextDirection.ltr : TextDirection.rtl;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          SizedBox(
            width: 110,
            child: Text(
              label,
              style: Theme.of(context)
                  .textTheme
                  .bodyMedium
                  ?.copyWith(fontWeight: FontWeight.w600, color: AppColors.textPrimary),
            ),
          ),
          Expanded(
            child: Text(
              value.isEmpty ? '-' : value,
              textDirection: dir,
              style: const TextStyle(color: AppColors.textSecondary),
            ),
          ),
        ],
      ),
    );
  }
}

class _LockedBox extends StatelessWidget {
  final String text;

  const _LockedBox({required this.text});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.bgSecondary,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(Icons.lock_outline, color: AppColors.textSecondary),
          const SizedBox(width: 8),
          Expanded(child: Text(text, style: const TextStyle(color: AppColors.textSecondary))),
        ],
      ),
    );
  }
}

class _SuggestedMiniCard extends StatelessWidget {
  final Map<String, dynamic> user;
  final String? currentUserId;

  const _SuggestedMiniCard({
    required this.user,
    required this.currentUserId,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final uid = (user['id'] ?? '').toString();

    final String nameRaw = (user['name'] ?? '') is String
        ? (user['name'] as String)
        : (user['name'] ?? '').toString();
    final String name = nameRaw.trim().isEmpty ? 'مستخدم' : nameRaw.trim();

    final String? avatar = user['avatar_url'] as String?;
    final int mutual = (user['mutual_count'] ?? 0) is int
        ? (user['mutual_count'] as int)
        : int.tryParse((user['mutual_count'] ?? '0').toString()) ?? 0;

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.bgSecondary,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: Colors.white.withOpacity(0.1),
          width: 0.5,
        ),
      ),
      child: Row(
        children: [
          CircleAvatar(
            radius: 22,
            backgroundColor: AppColors.bgSecondary,
            backgroundImage:
                (avatar != null && avatar.isNotEmpty) ? NetworkImage(avatar) : null,
            child: (avatar == null || avatar.isEmpty)
                ? Icon(Icons.person, color: AppColors.textSecondary)
                : null,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name, style: const TextStyle(color: AppColors.textPrimary, fontWeight: FontWeight.w600)),
                if (mutual > 0)
                  Text(
                    '$mutual أصدقاء مشتركون',
                    style: const TextStyle(color: AppColors.textSecondary, fontSize: 12),
                  ),
              ],
            ),
          ),
          if (currentUserId != null && currentUserId != uid)
            AddFriendButton(
              otherUserId: uid,
              currentUserId: currentUserId!,
            ),
        ],
      ),
    );
  }
}