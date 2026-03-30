import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:visibility_detector/visibility_detector.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:share_plus/share_plus.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:gal/gal.dart';
import 'package:flutter/foundation.dart' show kIsWeb;

import '../../widgets/post_card.dart';
import '../../widgets/reel_player.dart';
import '../../managers/video_manager.dart';
import '../../services/media_cache.dart';
import '../../core/theme/colors.dart';
import '../../core/theme/shadows.dart';

class VideoPlayerScreen extends StatefulWidget {
  final Map<String, dynamic> post;
  final List<Map<String, dynamic>>? initialRelatedVideos;

  const VideoPlayerScreen({
    super.key,
    required this.post,
    this.initialRelatedVideos,
  });

  @override
  State<VideoPlayerScreen> createState() => _VideoPlayerScreenState();
}

class _VideoPlayerScreenState extends State<VideoPlayerScreen>
    with AutomaticKeepAliveClientMixin, WidgetsBindingObserver {
  final _sb = Supabase.instance.client;

  // متغيرات الفيديو الحالي
  late Map<String, dynamic> _currentPost;
  String? _videoUrl240p;
  String? _videoUrl480p;
  String? _selectedVideoUrl;
  String _currentQuality = '480p';
  Key _videoPlayerKey = UniqueKey();
  bool _isPlaying = true;
  bool _isMounted = false;
  bool _isLoadingVideo = false;

  // ✅ متغيرات التحكم في العرض
  bool _isFullscreen = false;
  bool _showControls = false;
  Timer? _controlsTimer;

  // متغيرات النص
  bool _isExpandedTitle = false;
  bool _isExpandedDescription = false;

  // متغيرات الفيديوهات المقترحة
  List<Map<String, dynamic>> _relatedVideos = [];
  bool _isLoadingRelated = false;
  bool _hasMore = true;
  int _currentPage = 0;
  final int _pageSize = 10;
  final ScrollController _scrollController = ScrollController();

  // متغيرات الإحصائيات
  int _likes = 0;
  int _comments = 0;
  int _views = 0;
  int _shares = 0;
  bool _liked = false;
  bool _saved = false;
  int _saves = 0;
  int _downloadCount = 0;
  
  // ✅ متغير المتابعة
  bool _isSubscribed = false;
  int _subscribersCount = 0;

  // متغيرات شريط التقدم
  Duration _currentPosition = Duration.zero;
  Duration _totalDuration = Duration.zero;

  // متغيرات أخرى
  bool _hasError = false;
  String? _errorMessage;
  bool _isDownloading = false;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _isMounted = true;
    _currentPost = widget.post;
    _extractVideoUrls();
    _loadPostStats();
    _loadRelatedVideosSmart();
    _scrollController.addListener(_onScroll);
    _checkSubscriptionStatus();
    _loadSubscribersCount();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      VideoManager().pauseAllVideos();
      WakelockPlus.enable();
    });
    
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    _isMounted = false;
    _controlsTimer?.cancel();
    _scrollController.dispose();
    WakelockPlus.disable();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.inactive) {
      _showControls = false;
      if (mounted) setState(() {});
      // ✅ إيقاف الفيديو عند الخروج من الشاشة أو توقف التطبيق
      _pauseVideo();
    }
  }

  // ✅ إيقاف الفيديو
  void _pauseVideo() {
    setState(() {
      _isPlaying = false;
    });
    // سيتم التعامل معه من خلال ReelPlayer
  }

  void _extractVideoUrls() {
    final mediaUrls = _currentPost['media_urls'] ?? [];
    _videoUrl240p = null;
    _videoUrl480p = null;

    for (final url in mediaUrls) {
      final urlStr = url.toString();
      if (urlStr.contains('_240p.mp4')) {
        _videoUrl240p = urlStr;
      } else if (urlStr.contains('_480p.mp4')) {
        _videoUrl480p = urlStr;
      }
    }

    if (_videoUrl480p == null && mediaUrls.isNotEmpty) {
      _videoUrl480p = mediaUrls.first.toString();
    }
    if (_videoUrl240p == null && mediaUrls.isNotEmpty) {
      _videoUrl240p = mediaUrls.first.toString();
    }

    _selectedVideoUrl = _videoUrl480p ?? _videoUrl240p;
  }

  Future<void> _loadPostStats() async {
    try {
      final realId = _currentPost['id'].toString();
      final row = await _sb
          .from('posts_with_counts_view')
          .select(
              'v_likes_count, v_comments_count, v_views_count, v_shares_count, v_saves_count, is_liked, is_saved, download_count')
          .eq('id', realId)
          .maybeSingle();

      if (row != null && _isMounted) {
        setState(() {
          _likes = row['v_likes_count'] ?? 0;
          _comments = row['v_comments_count'] ?? 0;
          _views = row['v_views_count'] ?? 0;
          _shares = row['v_shares_count'] ?? 0;
          _saves = row['v_saves_count'] ?? 0;
          _downloadCount = row['download_count'] ?? 0;
          _liked = row['is_liked'] ?? false;
          _saved = row['is_saved'] ?? false;
        });
      }
    } catch (e) {
      print('❌ Error loading stats: $e');
    }
  }

  // ✅ التحقق من حالة المتابعة
  Future<void> _checkSubscriptionStatus() async {
    final me = _sb.auth.currentUser?.id;
    final authorId = _currentPost['author_id'];
    if (me == null || authorId == null || me == authorId) return;

    try {
      final row = await _sb
          .from('subscriptions')
          .select('id')
          .eq('subscriber_id', me)
          .eq('creator_id', authorId)
          .maybeSingle();
      if (_isMounted) {
        setState(() => _isSubscribed = row != null);
      }
    } catch (e) {
      print('❌ Error checking subscription: $e');
    }
  }

  // ✅ تحميل عدد المتابعين
  Future<void> _loadSubscribersCount() async {
    final authorId = _currentPost['author_id'];
    if (authorId == null) return;

    try {
      final result = await _sb
          .from('subscriptions')
          .select('id')
          .eq('creator_id', authorId);
      
      final count = (result as List).length;
      if (_isMounted) {
        setState(() => _subscribersCount = count);
      }
    } catch (e) {
      print('❌ Error loading subscribers count: $e');
    }
  }

  // ✅ متابعة/إلغاء متابعة
  Future<void> _toggleSubscribe() async {
    final me = _sb.auth.currentUser?.id;
    final authorId = _currentPost['author_id'];
    if (me == null) {
      _snack('يلزم تسجيل الدخول للمتابعة');
      return;
    }
    if (me == authorId) return;

    setState(() => _isSubscribed = !_isSubscribed);

    try {
      if (_isSubscribed) {
        await _sb.from('subscriptions').insert({
          'subscriber_id': me,
          'creator_id': authorId,
          'created_at': DateTime.now().toIso8601String(),
        });
        setState(() => _subscribersCount++);
        _snack('تمت المتابعة');
      } else {
        await _sb
            .from('subscriptions')
            .delete()
            .eq('subscriber_id', me)
            .eq('creator_id', authorId);
        setState(() => _subscribersCount--);
        _snack('تم إلغاء المتابعة');
      }
    } catch (e) {
      setState(() => _isSubscribed = !_isSubscribed);
      _snack('تعذّر تغيير حالة المتابعة');
    }
  }

  // ✅ تبديل وضع عرض الفيديو (أفقي/رأسي) - فقط الفيديو يتغير وليس التطبيق
  void _toggleFullscreen() {
    setState(() {
      _isFullscreen = !_isFullscreen;
    });
  }

  // ✅ تشغيل/إيقاف الفيديو
  void _togglePlayPause() {
    setState(() {
      _isPlaying = !_isPlaying;
    });
  }

  // ✅ عرض قائمة الإعدادات
  void _showSettingsMenu() {
    showModalBottomSheet(
      context: context,
      backgroundColor: AppColors.bgSecondary,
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
                  'إعدادات الفيديو',
                  style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold),
                ),
              ),
              const Divider(color: Colors.white24),
              
              // ✅ جودة الفيديو
              ListTile(
                leading: const Icon(Icons.hd, color: AppColors.ambientBlue),
                title: const Text('جودة الفيديو', style: TextStyle(color: Colors.white)),
                subtitle: Text(
                  'الحالية: $_currentQuality',
                  style: const TextStyle(color: Colors.white54),
                ),
                onTap: () {
                  Navigator.pop(context);
                  _showQualitySelector();
                },
              ),
              
              // ✅ تعديل الفيديو (لصاحب المنشور فقط)
              if (_sb.auth.currentUser?.id == _currentPost['author_id'])
                ListTile(
                  leading: const Icon(Icons.edit, color: AppColors.ambientPurple),
                  title: const Text('تعديل الفيديو', style: TextStyle(color: Colors.white)),
                  onTap: () {
                    Navigator.pop(context);
                    _editVideo();
                  },
                ),
              
              // ✅ الترويج (للمستقبل)
              ListTile(
                leading: const Icon(Icons.ads_click, color: AppColors.ambientWarm),
                title: const Text('الترويج', style: TextStyle(color: Colors.white)),
                subtitle: const Text('قريباً...', style: TextStyle(color: Colors.white54)),
                onTap: () {
                  Navigator.pop(context);
                  _snack('ميزة الترويج ستتوفر قريباً');
                },
              ),
              
              const SizedBox(height: 16),
            ],
          ),
        );
      },
    );
  }

  // ✅ تعديل الفيديو
  Future<void> _editVideo() async {
    final newTitle = await showDialog<String>(
      context: context,
      builder: (_) => _EditVideoDialog(
        initialTitle: _currentPost['content'] ?? '',
        initialDescription: _currentPost['description'] ?? '',
      ),
    );
    
    if (newTitle != null && _isMounted) {
      try {
        await _sb
            .from('posts')
            .update({
              'content': newTitle,
              'updated_at': DateTime.now().toIso8601String(),
            })
            .eq('id', _currentPost['id']);
        
        setState(() {
          _currentPost['content'] = newTitle;
        });
        _snack('تم تحديث العنوان بنجاح');
      } catch (e) {
        _snack('فشل تحديث العنوان');
      }
    }
  }

  // ✅ عرض قائمة الجودة
  void _showQualitySelector() {
    showModalBottomSheet(
      context: context,
      backgroundColor: AppColors.bgSecondary,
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
                  leading: Icon(Icons.hd, color: _currentQuality == '480p' ? AppColors.ambientBlue : Colors.grey),
                  title: const Text('480p (عالية)', style: TextStyle(color: Colors.white)),
                  onTap: () {
                    _changeQuality('480p');
                    Navigator.pop(context);
                  },
                ),
              if (_videoUrl240p != null)
                ListTile(
                  leading: Icon(Icons.sd, color: _currentQuality == '240p' ? AppColors.ambientBlue : Colors.grey),
                  title: const Text('240p (منخفضة)', style: TextStyle(color: Colors.white)),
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

  void _changeQuality(String quality) {
    String? url;
    if (quality == '240p' && _videoUrl240p != null) {
      url = _videoUrl240p;
    } else if (quality == '480p' && _videoUrl480p != null) {
      url = _videoUrl480p;
    } else {
      return;
    }

    setState(() {
      _currentQuality = quality;
      _selectedVideoUrl = url;
      _videoPlayerKey = UniqueKey();
    });
  }

  void _toggleLike() async {
    final uid = _sb.auth.currentUser?.id;
    if (uid == null) {
      _snack('يلزم تسجيل الدخول');
      return;
    }

    final realId = _currentPost['id'].toString();
    final newLiked = !_liked;

    setState(() {
      _liked = newLiked;
      _likes += newLiked ? 1 : -1;
    });

    try {
      if (newLiked) {
        await _sb.from('likes').upsert(
          {'post_id': realId, 'user_id': uid},
          onConflict: 'post_id,user_id',
        );
      } else {
        await _sb.from('likes').delete().match({'post_id': realId, 'user_id': uid});
      }
    } catch (e) {
      setState(() {
        _liked = !newLiked;
        _likes += newLiked ? -1 : 1;
      });
      _snack('تعذّر تعديل الإعجاب');
    }
  }

  void _toggleSave() async {
    final uid = _sb.auth.currentUser?.id;
    if (uid == null) {
      _snack('يلزم تسجيل الدخول');
      return;
    }

    final realId = _currentPost['id'].toString();
    final newSaved = !_saved;

    setState(() {
      _saved = newSaved;
      _saves += newSaved ? 1 : -1;
    });

    try {
      if (newSaved) {
        await _sb.from('saves').upsert(
          {'post_id': realId, 'user_id': uid},
          onConflict: 'post_id,user_id',
        );
        await _sb.rpc('increment_saves_count', params: {'post_id': realId});
      } else {
        await _sb.from('saves').delete().match({'post_id': realId, 'user_id': uid});
        await _sb.rpc('decrement_saves_count', params: {'post_id': realId});
      }
    } catch (e) {
      setState(() {
        _saved = !newSaved;
        _saves += newSaved ? -1 : 1;
      });
      _snack('تعذّر تعديل الحفظ');
    }
  }

  void _openComments() {
    final realId = _currentPost['id'].toString();
    Navigator.pushNamed(
      context,
      '/posts/comments',
      arguments: {'postId': realId},
    ).catchError((_) {
      _snack('لم يتم العثور على صفحة التعليقات');
    });
  }

  void _sharePost() async {
    final shareText = 'شارك هذا المنشور من @${_currentPost['author_name'] ?? 'مستخدم'}';
    await Share.share('$shareText\n\nhttps://vinto.app/post/${_currentPost['id']}');
  }

  Future<void> _downloadVideo() async {
    final downloadUrl = _selectedVideoUrl;
    if (downloadUrl == null || downloadUrl.isEmpty) {
      _snack('❌ لا يوجد فيديو للتنزيل');
      return;
    }

    if (kIsWeb) {
      _snack('🌐 جاري فتح الرابط...');
      try {
        final Uri uri = Uri.parse(downloadUrl);
        if (await canLaunchUrl(uri)) {
          await launchUrl(uri, mode: LaunchMode.externalApplication);
          _snack('✅ تم فتح الرابط');
        } else {
          _snack('❌ لا يمكن فتح الرابط');
        }
      } catch (e) {
        _snack('❌ تعذر فتح الرابط');
      }
      setState(() => _isDownloading = false);
      return;
    }

    setState(() => _isDownloading = true);
    _snack('⏬ جاري التحميل...');

    try {
      final response = await http.get(Uri.parse(downloadUrl));
      if (response.statusCode != 200) throw Exception('فشل التحميل');

      final dir = await getTemporaryDirectory();
      final fileName = 'video_${DateTime.now().millisecondsSinceEpoch}.mp4';
      final file = File('${dir.path}/$fileName');
      await file.writeAsBytes(response.bodyBytes);

      await Gal.putVideo(file.path);
      try {
        await file.delete();
      } catch (_) {}

      _snack('✅ تم حفظ الفيديو');
    } catch (e) {
      _snack('❌ حدث خطأ في التحميل');
    } finally {
      if (_isMounted) setState(() => _isDownloading = false);
    }
  }

  void _navigateToVideo(Map<String, dynamic> video) {
    setState(() {
      _currentPost = video;
      _extractVideoUrls();
      _videoPlayerKey = UniqueKey();
      _isExpandedTitle = false;
      _isExpandedDescription = false;
      _loadPostStats();
      _checkSubscriptionStatus();
      _loadSubscribersCount();
      _isFullscreen = false;
    });

    _relatedVideos.clear();
    _currentPage = 0;
    _hasMore = true;
    _loadRelatedVideosSmart();
  }

  void _handleVideoTap() {
    setState(() {
      _showControls = true;
    });
    
    _controlsTimer?.cancel();
    _controlsTimer = Timer(const Duration(seconds: 3), () {
      if (_isMounted) {
        setState(() {
          _showControls = false;
        });
      }
    });
  }

  void _snack(String msg) {
    if (!_isMounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), duration: const Duration(seconds: 2)),
    );
  }

  Color _getQualityColor() {
    if (_currentQuality == '480p') return Colors.green;
    if (_currentQuality == '240p') return Colors.orange;
    return AppColors.ambientBlue;
  }

  String _formatCount(int count) {
    if (count >= 1000000) return '${(count / 1000000).toStringAsFixed(1)}M';
    if (count >= 1000) return '${(count / 1000).toStringAsFixed(1)}K';
    return count.toString();
  }

  String _relativeTime(DateTime? t) {
    if (t == null) return '';
    final now = DateTime.now();
    final d = now.difference(t);
    if (d.inSeconds < 45) return 'الآن';
    if (d.inMinutes < 1) return 'منذ ${d.inSeconds} ثانية';
    if (d.inMinutes == 1) return 'منذ دقيقة';
    if (d.inMinutes < 60) return 'منذ ${d.inMinutes} دقيقة';
    if (d.inHours == 1) return 'منذ ساعة';
    if (d.inHours < 24) return 'منذ ${d.inHours} ساعة';
    if (d.inDays == 1) return 'أمس';
    if (d.inDays < 7) return 'منذ ${d.inDays} يوم';
    if (d.inDays < 30) {
      final w = (d.inDays / 7).floor();
      return w == 1 ? 'منذ أسبوع' : 'منذ $w أسابيع';
    }
    if (d.inDays < 365) {
      final m = (d.inDays / 30).floor();
      return m == 1 ? 'منذ شهر' : 'منذ $m أشهر';
    }
    final y = (d.inDays / 365).floor();
    return y == 1 ? 'منذ سنة' : 'منذ $y سنوات';
  }

  String _formatDuration(Duration duration) {
    String twoDigits(int n) => n.toString().padLeft(2, '0');
    final minutes = twoDigits(duration.inMinutes.remainder(60));
    final seconds = twoDigits(duration.inSeconds.remainder(60));
    return '$minutes:$seconds';
  }

  Widget _buildProgressBar() {
    if (_totalDuration.inSeconds == 0) return const SizedBox.shrink();

    final progress = _totalDuration.inSeconds > 0
        ? _currentPosition.inSeconds / _totalDuration.inSeconds
        : 0.0;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          height: 3,
          width: double.infinity,
          color: Colors.white.withOpacity(0.3),
          child: Align(
            alignment: Alignment.centerLeft,
            child: FractionallySizedBox(
              widthFactor: progress.clamp(0.0, 1.0),
              child: Container(color: Colors.red, height: 3),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              Text(
                _formatDuration(_currentPosition),
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  shadows: [Shadow(blurRadius: 2, color: Colors.black)],
                ),
              ),
              const SizedBox(width: 4),
              Text(
                '/',
                style: const TextStyle(color: Colors.white70, fontSize: 12),
              ),
              const SizedBox(width: 4),
              Text(
                _formatDuration(_totalDuration),
                style: const TextStyle(
                  color: Colors.white70,
                  fontSize: 12,
                  shadows: [Shadow(blurRadius: 2, color: Colors.black)],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

// ✅ استعلام ذكي لجلب فيديوهات ذات صلة - من جدول posts مع استخدام media_urls
Future<void> _loadRelatedVideosSmart({bool loadMore = false}) async {
  if (_isLoadingRelated) return;
  if (loadMore && !_hasMore) return;

  setState(() => _isLoadingRelated = true);

  try {
    final currentId = _currentPost['id'].toString();
    final currentAuthorId = _currentPost['author_id'];

    // ✅ استعلام من جدول posts - استخدام media_urls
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
        .neq('id', currentId);

    // ✅ إعطاء أولوية لفيديوهات من نفس المؤلف
    dynamic orderedQuery;
    if (currentAuthorId != null) {
      orderedQuery = query.order('author_id', ascending: false);
    } else {
      orderedQuery = query;
    }
    orderedQuery = orderedQuery.order('created_at', ascending: false);

    if (loadMore) {
      final paginatedQuery = orderedQuery.range(
          _currentPage * _pageSize, (_currentPage + 1) * _pageSize - 1);
      final result = await paginatedQuery;

      if (result != null && result.isNotEmpty) {
        List<Map<String, dynamic>> newVideos = List<Map<String, dynamic>>.from(result).map((r) {
          List<String> mediaUrls = [];
          
          // ✅ استخراج روابط الفيديو من media_urls (jsonb)
          if (r['media_urls'] != null) {
            final urls = r['media_urls'] as List?;
            if (urls != null && urls.isNotEmpty) {
              for (final url in urls) {
                final urlStr = url.toString();
                // ✅ إضافة جميع الروابط (صورة مصغرة + فيديو)
                mediaUrls.add(urlStr);
              }
            }
          }
          
          // ✅ إذا لم نجد روابط في media_urls، استخدم thumbnail_url
          if (mediaUrls.isEmpty && r['thumbnail_url'] != null && r['thumbnail_url'].toString().isNotEmpty) {
            mediaUrls.add(r['thumbnail_url']);
          }
          
          // ✅ استخراج الصورة المصغرة للعرض
          String? thumbnail = r['thumbnail_url'];
          if (thumbnail == null && mediaUrls.isNotEmpty) {
            // محاولة استخراج الصورة المصغرة من أول رابط (عادةً أول رابط هو الصورة)
            final firstUrl = mediaUrls.first;
            if (!firstUrl.contains('.mp4') && !firstUrl.contains('video')) {
              thumbnail = firstUrl;
            }
          }

          return {
            'id': r['id'],
            'type': 'reel',
            'content': r['caption'] ?? r['content'] ?? '',
            'author_id': r['author_id'],
            'author_name': _currentPost['author_name'] ?? 'مستخدم',
            'author_avatar_url': _currentPost['author_avatar_url'] ?? '',
            'thumbnail_url': thumbnail,
            'media_urls': mediaUrls,
            'created_at': r['created_at'],
            'v_likes_count': r['likes_count'] ?? 0,
            'v_comments_count': r['comments_count'] ?? 0,
            'v_views_count': r['views_count'] ?? 0,
            'v_shares_count': r['shares_count'] ?? 0,
            'video_format': r['video_format'] ?? 'h264_baseline',
            'video_level': r['video_level'] ?? '3.0',
            'video_compatible': r['video_compatible'] ?? true,
          };
        }).toList();

        if (currentAuthorId != null) {
          newVideos.sort((a, b) {
            final aSameAuthor = a['author_id'] == currentAuthorId;
            final bSameAuthor = b['author_id'] == currentAuthorId;
            if (aSameAuthor && !bSameAuthor) return -1;
            if (!aSameAuthor && bSameAuthor) return 1;
            return 0;
          });
        }

        if (loadMore) {
          setState(() {
            _relatedVideos.addAll(newVideos);
          });
          _hasMore = newVideos.length >= _pageSize;
          _currentPage++;
        } else {
          setState(() {
            _relatedVideos = newVideos;
          });
          _hasMore = newVideos.length >= _pageSize;
          _currentPage = 1;
        }
      } else {
        if (!loadMore) {
          setState(() => _relatedVideos = []);
        }
        _hasMore = false;
      }
    } else {
      final limitedQuery = orderedQuery.limit(_pageSize);
      final result = await limitedQuery;

      if (result != null && result.isNotEmpty) {
        List<Map<String, dynamic>> newVideos = List<Map<String, dynamic>>.from(result).map((r) {
          List<String> mediaUrls = [];
          
          // ✅ استخراج روابط الفيديو من media_urls (jsonb)
          if (r['media_urls'] != null) {
            final urls = r['media_urls'] as List?;
            if (urls != null && urls.isNotEmpty) {
              for (final url in urls) {
                final urlStr = url.toString();
                mediaUrls.add(urlStr);
              }
            }
          }
          
          // ✅ إذا لم نجد روابط في media_urls، استخدم thumbnail_url
          if (mediaUrls.isEmpty && r['thumbnail_url'] != null && r['thumbnail_url'].toString().isNotEmpty) {
            mediaUrls.add(r['thumbnail_url']);
          }
          
          String? thumbnail = r['thumbnail_url'];
          if (thumbnail == null && mediaUrls.isNotEmpty) {
            final firstUrl = mediaUrls.first;
            if (!firstUrl.contains('.mp4') && !firstUrl.contains('video')) {
              thumbnail = firstUrl;
            }
          }

          return {
            'id': r['id'],
            'type': 'reel',
            'content': r['caption'] ?? r['content'] ?? '',
            'author_id': r['author_id'],
            'author_name': _currentPost['author_name'] ?? 'مستخدم',
            'author_avatar_url': _currentPost['author_avatar_url'] ?? '',
            'thumbnail_url': thumbnail,
            'media_urls': mediaUrls,
            'created_at': r['created_at'],
            'v_likes_count': r['likes_count'] ?? 0,
            'v_comments_count': r['comments_count'] ?? 0,
            'v_views_count': r['views_count'] ?? 0,
            'v_shares_count': r['shares_count'] ?? 0,
            'video_format': r['video_format'] ?? 'h264_baseline',
            'video_level': r['video_level'] ?? '3.0',
            'video_compatible': r['video_compatible'] ?? true,
          };
        }).toList();

        if (currentAuthorId != null) {
          newVideos.sort((a, b) {
            final aSameAuthor = a['author_id'] == currentAuthorId;
            final bSameAuthor = b['author_id'] == currentAuthorId;
            if (aSameAuthor && !bSameAuthor) return -1;
            if (!aSameAuthor && bSameAuthor) return 1;
            return 0;
          });
        }

        setState(() {
          _relatedVideos = newVideos;
        });
        _hasMore = newVideos.length >= _pageSize;
        _currentPage = 1;
      } else {
        setState(() => _relatedVideos = []);
        _hasMore = false;
      }
    }
  } catch (e) {
    print('❌ Error loading related videos: $e');
  } finally {
    if (_isMounted) {
      setState(() => _isLoadingRelated = false);
    }
  }
}

  void _onScroll() {
    if (_scrollController.position.pixels >=
        _scrollController.position.maxScrollExtent - 200) {
      if (_hasMore && !_isLoadingRelated) {
        _loadRelatedVideosSmart(loadMore: true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);

    final title = _currentPost['content'] ?? '';
    final description = _currentPost['description'] ?? _currentPost['content'] ?? '';
    final authorName = _currentPost['author_name'] ?? 'مستخدم';
    final authorAvatar = _currentPost['author_avatar_url'];
    final createdAt = _currentPost['created_at'] != null
        ? DateTime.tryParse(_currentPost['created_at'].toString())
        : null;
    final me = _sb.auth.currentUser?.id;
    final isAuthor = me != null && me == _currentPost['author_id'];

    return Scaffold(
      backgroundColor: Colors.black,
      body: CustomScrollView(
        controller: _scrollController,
        slivers: [
          SliverAppBar(
            expandedHeight: _isFullscreen
                ? MediaQuery.of(context).size.height
                : MediaQuery.of(context).size.height * 0.6,
            pinned: true,
            floating: true,
            backgroundColor: Colors.black,
            flexibleSpace: FlexibleSpaceBar(
              background: GestureDetector(
                onTap: _handleVideoTap,
                child: Stack(
                  children: [
                    ReelPlayer(
                      key: _videoPlayerKey,
                      reelId: _currentPost['id'].toString(),
                      videoUrl: _selectedVideoUrl ?? '',
                      thumbnailUrl: _currentPost['thumbnail_url'],
                      autoplay: true,
                      visible: true,
                      loop: false,
                      fit: _isFullscreen ? BoxFit.contain : BoxFit.cover,
                      videoFormat: _currentPost['video_format'],
                      videoLevel: _currentPost['video_level'],
                      videoCompatible: _currentPost['video_compatible'] ?? true,
                      onStateChanged: (isPlaying) {
                        if (_isMounted && _isPlaying != isPlaying) {
                          setState(() => _isPlaying = isPlaying);
                        }
                      },
                      onProgress: (position, duration) {
                        if (_isMounted) {
                          setState(() {
                            _currentPosition = position;
                            _totalDuration = duration;
                          });
                        }
                      },
                      onError: (error, url) {
                        setState(() {
                          _hasError = true;
                          _errorMessage = 'تعذر تشغيل الفيديو';
                        });
                      },
                      onTap: _handleVideoTap,
                    ),
                    
                    // ✅ شريط التقدم
                    Positioned(
                      bottom: 0,
                      left: 0,
                      right: 0,
                      child: _buildProgressBar(),
                    ),
                    
                    // ✅ زر الإعدادات (أقصى اليسار الأعلى)
                    Positioned(
                      top: 12,
                      left: 12,
                      child: AnimatedOpacity(
                        opacity: _showControls ? 1.0 : 0.0,
                        duration: const Duration(milliseconds: 200),
                        child: GestureDetector(
                          onTap: _showSettingsMenu,
                          child: Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: Colors.black.withOpacity(0.6),
                              borderRadius: BorderRadius.circular(30),
                            ),
                            child: const Icon(Icons.settings, color: Colors.white, size: 20),
                          ),
                        ),
                      ),
                    ),
                    
                    // ✅ زر الجودة (بجانب الإعدادات)
                    Positioned(
                      top: 12,
                      left: 60,
                      child: AnimatedOpacity(
                        opacity: _showControls ? 1.0 : 0.0,
                        duration: const Duration(milliseconds: 200),
                        child: GestureDetector(
                          onTap: _showQualitySelector,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                            decoration: BoxDecoration(
                              color: Colors.black.withOpacity(0.6),
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(color: _getQualityColor(), width: 1),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  _currentQuality == '480p' ? Icons.hd : Icons.sd,
                                  size: 14,
                                  color: _getQualityColor(),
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
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    
                    // ✅ زر التنزيل (أسفل اليسار)
                    Positioned(
                      bottom: 40,
                      left: 16,
                      child: AnimatedOpacity(
                        opacity: _showControls ? 1.0 : 0.0,
                        duration: const Duration(milliseconds: 200),
                        child: GestureDetector(
                          onTap: _downloadVideo,
                          child: Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: Colors.black.withOpacity(0.6),
                              borderRadius: BorderRadius.circular(30),
                            ),
                            child: _isDownloading
                                ? const SizedBox(
                                    width: 20,
                                    height: 20,
                                    child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                                  )
                                : const Icon(Icons.download, color: Colors.white, size: 20),
                          ),
                        ),
                      ),
                    ),
                    
                    // ✅ زر تكبير/تصغير (أقصى اليمين أسفل)
                    Positioned(
                      bottom: 40,
                      right: 16,
                      child: AnimatedOpacity(
                        opacity: _showControls ? 1.0 : 0.0,
                        duration: const Duration(milliseconds: 200),
                        child: GestureDetector(
                          onTap: _toggleFullscreen,
                          child: Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: Colors.black.withOpacity(0.6),
                              borderRadius: BorderRadius.circular(30),
                            ),
                            child: Icon(
                              _isFullscreen ? Icons.fullscreen_exit : Icons.fullscreen,
                              color: Colors.white,
                              size: 20,
                            ),
                          ),
                        ),
                      ),
                    ),
                    
                    // ✅ زر التشغيل/الإيقاف (في المنتصف)
                    if (_showControls)
                      Center(
                        child: GestureDetector(
                          onTap: _togglePlayPause,
                          child: Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: Colors.black.withOpacity(0.5),
                              shape: BoxShape.circle,
                            ),
                            child: Icon(
                              _isPlaying ? Icons.pause : Icons.play_arrow,
                              color: Colors.white,
                              size: 48,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),

          // ✅ محتوى أسفل الفيديو
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // ✅ العنوان والتاريخ والمشاهدات
                  Row(
                    children: [
                      Expanded(
                        child: GestureDetector(
                          onTap: () {
                            setState(() {
                              _isExpandedTitle = !_isExpandedTitle;
                            });
                          },
                          child: Text(
                            title,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                            ),
                            maxLines: _isExpandedTitle ? null : 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        _relativeTime(createdAt),
                        style: const TextStyle(
                          color: Colors.white54,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${_formatCount(_views)} مشاهدة',
                    style: const TextStyle(
                      color: Colors.white54,
                      fontSize: 12,
                    ),
                  ),
                  const SizedBox(height: 12),

                  // ✅ الوصف (قابل للنقر للتوسيع)
                  if (description.isNotEmpty && description != title)
                    GestureDetector(
                      onTap: () {
                        setState(() {
                          _isExpandedDescription = !_isExpandedDescription;
                        });
                      },
                      child: Text(
                        description,
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 14,
                          height: 1.4,
                        ),
                        maxLines: _isExpandedDescription ? null : 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  const SizedBox(height: 16),

                  // ✅ معلومات القناة + زر متابعة
                  Row(
                    children: [
                      GestureDetector(
                        onTap: () {
                          final authorId = _currentPost['author_id'];
                          if (authorId != null && authorId.isNotEmpty) {
                            Navigator.pushNamed(context, '/profile', arguments: authorId);
                          }
                        },
                        child: Container(
                          width: 48,
                          height: 48,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(color: AppColors.ambientBlue.withOpacity(0.5), width: 1.5),
                          ),
                          child: ClipOval(
                            child: (authorAvatar != null && authorAvatar.isNotEmpty)
                                ? CachedNetworkImage(
                                    imageUrl: authorAvatar,
                                    cacheManager: MediaCache.I.imagesCache,
                                    fit: BoxFit.cover,
                                    placeholder: (_, __) => Container(
                                      color: AppColors.bgSecondary,
                                      child: const Center(child: Icon(Icons.person, color: Colors.white, size: 24)),
                                    ),
                                    errorWidget: (_, __, ___) => Container(
                                      color: AppColors.bgSecondary,
                                      child: const Center(child: Icon(Icons.person, color: Colors.white, size: 24)),
                                    ),
                                  )
                                : Container(
                                    color: AppColors.bgSecondary,
                                    child: const Center(child: Icon(Icons.person, color: Colors.white, size: 24)),
                                  ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: GestureDetector(
                          onTap: () {
                            final authorId = _currentPost['author_id'];
                            if (authorId != null && authorId.isNotEmpty) {
                              Navigator.pushNamed(context, '/profile', arguments: authorId);
                            }
                          },
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                authorName,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 16,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              Text(
                                '${_formatCount(_subscribersCount)} متابع',
                                style: const TextStyle(
                                  color: Colors.white54,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (!isAuthor)
                        Container(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(
                              color: _isSubscribed ? AppColors.ambientBlue : AppColors.ambientPurple,
                              width: 1,
                            ),
                          ),
                          child: Material(
                            color: _isSubscribed ? Colors.transparent : AppColors.ambientBlue,
                            borderRadius: BorderRadius.circular(20),
                            child: InkWell(
                              onTap: _toggleSubscribe,
                              borderRadius: BorderRadius.circular(20),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                                child: Text(
                                  _isSubscribed ? 'متابَع' : 'متابعة',
                                  style: TextStyle(
                                    color: _isSubscribed ? Colors.white70 : Colors.white,
                                    fontSize: 14,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),

                  // ✅ أزرار التفاعل الأفقية
                  Container(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: [
                        _buildActionButton(
                          icon: _liked ? Icons.favorite : Icons.favorite_border,
                          color: _liked ? Colors.red : Colors.white,
                          count: _likes,
                          onTap: _toggleLike,
                        ),
                        _buildActionButton(
                          icon: Icons.mode_comment_outlined,
                          color: Colors.white,
                          count: _comments,
                          onTap: _openComments,
                        ),
                        _buildActionButton(
                          icon: Icons.send,
                          color: Colors.white,
                          count: _shares,
                          onTap: _sharePost,
                        ),
                        _buildActionButton(
                          icon: _saved ? Icons.bookmark : Icons.bookmark_border,
                          color: _saved ? Colors.amber : Colors.white,
                          count: _saves,
                          onTap: _toggleSave,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),

                  // ✅ عنوان الفيديوهات المقترحة
                  const Row(
                    children: [
                      Text(
                        'فيديوهات مقترحة',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      Spacer(),
                    ],
                  ),
                  const SizedBox(height: 12),
                ],
              ),
            ),
          ),

          // ✅ قائمة الفيديوهات المقترحة
          SliverList(
            delegate: SliverChildBuilderDelegate(
              (context, index) {
                if (index >= _relatedVideos.length) {
                  if (_isLoadingRelated) {
                    return const Center(
                      child: Padding(
                        padding: EdgeInsets.all(16),
                        child: CircularProgressIndicator(),
                      ),
                    );
                  }
                  return const SizedBox.shrink();
                }

                final video = _relatedVideos[index];
                return GestureDetector(
                  onTap: () => _navigateToVideo(video),
                  child: PostCard(
                    post: video,
                    isCompact: true,
                    openInPlayer: false,
                    pageVisible: true,
                    onChanged: (updated) {},
                  ),
                );
              },
              childCount: _relatedVideos.length + (_isLoadingRelated ? 1 : 0),
            ),
          ),

          const SliverToBoxAdapter(
            child: SizedBox(height: 80),
          ),
        ],
      ),
    );
  }

  Widget _buildActionButton({
    required IconData icon,
    required Color color,
    int? count,
    required VoidCallback? onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: Colors.white.withOpacity(0.1),
              shape: BoxShape.circle,
            ),
            child: Icon(icon, color: color, size: 24),
          ),
          if (count != null && count > 0) ...[
            const SizedBox(height: 4),
            Text(
              _formatCount(count),
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

// ✅ حوار تعديل الفيديو
class _EditVideoDialog extends StatefulWidget {
  final String initialTitle;
  final String initialDescription;

  const _EditVideoDialog({
    required this.initialTitle,
    required this.initialDescription,
  });

  @override
  State<_EditVideoDialog> createState() => _EditVideoDialogState();
}

class _EditVideoDialogState extends State<_EditVideoDialog> {
  late final TextEditingController _titleController;
  late final TextEditingController _descController;

  @override
  void initState() {
    super.initState();
    _titleController = TextEditingController(text: widget.initialTitle);
    _descController = TextEditingController(text: widget.initialDescription);
  }

  @override
  void dispose() {
    _titleController.dispose();
    _descController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: AlertDialog(
        title: const Text('تعديل الفيديو', style: TextStyle(color: Colors.white)),
        backgroundColor: AppColors.bgSecondary,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _titleController,
              decoration: const InputDecoration(
                labelText: 'العنوان',
                labelStyle: TextStyle(color: Colors.white70),
                border: OutlineInputBorder(),
              ),
              style: const TextStyle(color: Colors.white),
              maxLines: 2,
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _descController,
              decoration: const InputDecoration(
                labelText: 'الوصف (اختياري)',
                labelStyle: TextStyle(color: Colors.white70),
                border: OutlineInputBorder(),
              ),
              style: const TextStyle(color: Colors.white),
              maxLines: 3,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('إلغاء', style: TextStyle(color: Colors.white70)),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.ambientBlue,
            ),
            onPressed: () => Navigator.pop(context, _titleController.text.trim()),
            child: const Text('حفظ'),
          ),
        ],
      ),
    );
  }
}