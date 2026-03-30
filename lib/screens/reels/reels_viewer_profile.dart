// lib/screens/reels/reels_viewer_profile.dart
// ReelsViewerProfile — عارض ريلز بملء الشاشة لمحتوى مستخدم واحد فقط.
// - يبدأ من الريل الذي ضغطت عليه (initialReelId).
// - تمرير عمودي لعرض بقية ريلز صاحب الملف الشخصي فقط.
// - لا نضيف عمود أزرار جانبي؛ الشكل بسيط مثل صفحة "المنشورات".
// ✅ تم تحديث منطق استخراج الفيديو ليتوافق مع هيكل media_urls [صورة, فيديو]
// ✅ دعم video_json للفيديوهات المحسنة

import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../widgets/reel_player.dart';
import '../../services/media_cache.dart';

class ReelsViewerProfileArgs {
  final String ownerId;        // صاحب الملف الشخصي الذي نعرض ريلزاته
  final String initialReelId;  // الريل الذي سنبدأ منه
  const ReelsViewerProfileArgs({
    required this.ownerId,
    required this.initialReelId,
  });
}

class ReelsViewerProfile extends StatefulWidget {
  final ReelsViewerProfileArgs args;
  const ReelsViewerProfile({super.key, required this.args});

  @override
  State<ReelsViewerProfile> createState() => _ReelsViewerProfileState();
}

class _ReelsViewerProfileState extends State<ReelsViewerProfile>
    with WidgetsBindingObserver {
  final _client = Supabase.instance.client;
  final _pageController = PageController();
  List<Map<String, dynamic>> _reels = [];
  int _initialPage = 0;
  bool _loading = true;
  bool _jumped = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadReels();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _pageController.dispose();
    super.dispose();
  }

  // ✅ دالة لاستخراج رابط الفيديو من المنشور (مطابقة لمنطق post_card.dart)
  String? _extractVideoUrl(Map<String, dynamic> post) {
    // 1) من video_url مباشرة
    if (post['video_url'] != null) {
      final videoUrl = post['video_url'].toString().trim();
      if (videoUrl.isNotEmpty && _looksLikeVideo(videoUrl)) {
        return videoUrl;
      }
    }

    // 2) من video_240p / video_480p / video_720p / video_auto
    final videoQualities = [
      post['video_240p'],
      post['video_480p'],
      post['video_720p'],
      post['video_auto'],
    ];
    
    for (final quality in videoQualities) {
      if (quality != null) {
        final url = quality.toString().trim();
        if (url.isNotEmpty && _looksLikeVideo(url)) {
          return url;
        }
      }
    }

    // 3) من video_json (للريلز المحسنة)
    if (post['video_json'] != null) {
      try {
        final videoJson = post['video_json'];
        Map<String, dynamic> jsonData;
        
        if (videoJson is String) {
          jsonData = jsonDecode(videoJson);
        } else if (videoJson is Map) {
          jsonData = Map<String, dynamic>.from(videoJson);
        } else {
          jsonData = {};
        }
        
        // البحث عن روابط الفيديو في JSON
        final jsonUrls = [
          jsonData['video_240p'],
          jsonData['video_480p'],
          jsonData['video_720p'],
          jsonData['video_auto'],
          jsonData['video_url'],
          jsonData['url'],
        ];
        
        for (final url in jsonUrls) {
          if (url != null) {
            final urlStr = url.toString().trim();
            if (urlStr.isNotEmpty && _looksLikeVideo(urlStr)) {
              return urlStr;
            }
          }
        }
      } catch (_) {}
    }

    // 4) من media_urls (المصفوفة [صورة, فيديو])
    final mediaUrls = post['media_urls'];
    if (mediaUrls != null) {
      try {
        List<dynamic> urlsList = [];
        
        if (mediaUrls is List) {
          urlsList = mediaUrls;
        } else if (mediaUrls is String) {
          final trimmed = mediaUrls.trim();
          if (trimmed.startsWith('[')) {
            urlsList = jsonDecode(trimmed);
          } else {
            // محاولة تقسيم النص
            urlsList = trimmed.split(',').map((e) => e.trim()).toList();
          }
        }
        
        // البحث عن أول رابط فيديو في القائمة (عادة الثاني)
        for (final url in urlsList) {
          final urlStr = url.toString().trim();
          if (_looksLikeVideo(urlStr)) {
            return urlStr;
          }
        }
        
        // إذا لم نجد فيديو، جرب أول رابط قد يكون فيديو
        if (urlsList.isNotEmpty) {
          final firstUrl = urlsList.first.toString().trim();
          if (_looksLikeVideo(firstUrl)) {
            return firstUrl;
          }
        }
      } catch (_) {}
    }

    // 5) من media_url (كحل أخير)
    if (post['media_url'] != null) {
      final mediaUrl = post['media_url'].toString().trim();
      if (_looksLikeVideo(mediaUrl)) {
        return mediaUrl;
      }
    }

    return null;
  }

  // ✅ دالة لاستخراج الصورة المصغرة (للتخزين المؤقت)
  String? _extractThumbnailUrl(Map<String, dynamic> post) {
    // 1) من thumbnail_url مباشرة
    if (post['thumbnail_url'] != null) {
      final thumb = post['thumbnail_url'].toString().trim();
      if (thumb.isNotEmpty) return thumb;
    }

    // 2) من video_thumb
    if (post['video_thumb'] != null) {
      final thumb = post['video_thumb'].toString().trim();
      if (thumb.isNotEmpty) return thumb;
    }

    // 3) من cover_url
    if (post['cover_url'] != null) {
      final thumb = post['cover_url'].toString().trim();
      if (thumb.isNotEmpty) return thumb;
    }

    // 4) من poster_url
    if (post['poster_url'] != null) {
      final thumb = post['poster_url'].toString().trim();
      if (thumb.isNotEmpty) return thumb;
    }

    // 5) من media_urls (أول رابط غير فيديو)
    final mediaUrls = post['media_urls'];
    if (mediaUrls != null) {
      try {
        List<dynamic> urlsList = [];
        
        if (mediaUrls is List) {
          urlsList = mediaUrls;
        } else if (mediaUrls is String) {
          final trimmed = mediaUrls.trim();
          if (trimmed.startsWith('[')) {
            urlsList = jsonDecode(trimmed);
          }
        }
        
        for (final url in urlsList) {
          final urlStr = url.toString().trim();
          if (!_looksLikeVideo(urlStr) && urlStr.isNotEmpty) {
            return urlStr;
          }
        }
      } catch (_) {}
    }

    // 6) من image_url
    if (post['image_url'] != null) {
      final thumb = post['image_url'].toString().trim();
      if (thumb.isNotEmpty) return thumb;
    }

    // 7) من media_url (إذا كان صورة)
    if (post['media_url'] != null) {
      final mediaUrl = post['media_url'].toString().trim();
      if (!_looksLikeVideo(mediaUrl) && mediaUrl.isNotEmpty) {
        return mediaUrl;
      }
    }

    return null;
  }

  // ✅ دالة التحميل المحسنة
  Future<void> _loadReels() async {
    try {
      // ✅ استعلام محسن يشمل كل حقول الفيديو
      final res = await _client
          .from('posts')
          .select('''
            id, 
            author_id, 
            video_url,
            video_240p,
            video_480p,
            video_720p,
            video_auto,
            video_json,
            video_thumb,
            media_urls,
            media_url,
            image_url,
            thumbnail_url,
            cover_url,
            poster_url,
            caption, 
            content,
            created_at, 
            post_type,
            type
          ''')
          .eq('author_id', widget.args.ownerId)
          .or('post_type.eq.reel,type.eq.reel') // ✅ البحث في كلا الحقلين
          .order('created_at', ascending: false);

      final List<Map<String, dynamic>> list = List<Map<String, dynamic>>.from(res);
      
      // ✅ معالجة البيانات وتوحيدها
      final processedList = list.map((post) {
        final processed = Map<String, dynamic>.from(post);
        
        // تحديد نوع المنشور
        final postType = (post['post_type'] ?? post['type'] ?? '').toString().toLowerCase();
        processed['type'] = postType == 'reel' ? 'reel' : 'post';
        
        // استخراج الصورة المصغرة
        final thumb = _extractThumbnailUrl(post);
        if (thumb != null) {
          processed['thumbnail_url'] = thumb;
          processed['poster_url'] = thumb;
        }
        
        // Prefetch الصورة المصغرة
        if (thumb != null && thumb.isNotEmpty) {
          MediaCache.I.prefetchImage(thumb);
        }
        
        return processed;
      }).toList();

      // ✅ البحث عن الفهرس الابتدائي
      final startIndex = processedList.indexWhere((e) {
        final id = (e['id'] ?? '').toString();
        return id == widget.args.initialReelId;
      });

      if (mounted) {
        setState(() {
          _reels = processedList;
          _initialPage = startIndex >= 0 ? startIndex : 0;
          _loading = false;
        });
      }

      // ✅ Prefetch لأول فيديو
      if (processedList.isNotEmpty) {
        final firstVideoUrl = _extractVideoUrl(processedList[_initialPage]);
        if (firstVideoUrl != null) {
          MediaCache.I.prefetchVideo(firstVideoUrl);
        }
      }

      // ✅ القفز إلى الصفحة الابتدائية بعد أول build
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_jumped) {
          _pageController.jumpToPage(_initialPage);
          _jumped = true;
        }
      });
      
    } catch (e) {
      print('❌ Error loading reels: $e');
      if (mounted) {
        setState(() {
          _reels = const [];
          _loading = false;
        });
      }
    }
  }

  bool _looksLikeVideo(String s) {
    if (s.isEmpty) return false;
    final ls = s.toLowerCase();
    return ls.endsWith('.mp4') ||
        ls.endsWith('.m3u8') ||
        ls.endsWith('.webm') ||
        ls.endsWith('.mov') ||
        ls.contains('/hls/') ||
        ls.contains('videodelivery.net') ||
        ls.contains('/video') ||
        ls.contains('/v/');
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(
        backgroundColor: Colors.black,
        body: Center(child: CircularProgressIndicator()),
      );
    }

    if (_reels.isEmpty) {
      return Scaffold(
        backgroundColor: Colors.black,
        body: SafeArea(
          child: Stack(
            children: [
              const Center(
                child: Text(
                  'لا توجد ريلز لعرضها',
                  style: TextStyle(color: Colors.white),
                ),
              ),
              _buildBackButton(),
            ],
          ),
        ),
      );
    }

    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        top: false,
        bottom: false,
        child: Stack(
          children: [
            PageView.builder(
              controller: _pageController,
              scrollDirection: Axis.vertical,
              itemCount: _reels.length,
              onPageChanged: (index) {
                // Prefetch الفيديو التالي عند التمرير
                if (index + 1 < _reels.length) {
                  final nextVideoUrl = _extractVideoUrl(_reels[index + 1]);
                  if (nextVideoUrl != null) {
                    MediaCache.I.prefetchVideo(nextVideoUrl);
                  }
                }
              },
              itemBuilder: (context, index) {
                final p = _reels[index];
                final String? videoUrl = _extractVideoUrl(p);
                final String? thumbnailUrl = p['thumbnail_url'] ?? p['poster_url'];
                
                return Stack(
                  children: [
                    // فيديو بملء الشاشة (مثل تيك توك)
                    Positioned.fill(
                      child: ReelPlayer(
                        reelId: (p['id'] ?? '').toString(),
                        videoUrl: videoUrl ?? '', // ✅ منع تمرير nullable
                        thumbnailUrl: thumbnailUrl,
                        visible: true,
                      ),
                    ),
                    // شريط علوي بسيط + رجوع
                    Positioned(
                      top: MediaQuery.of(context).padding.top + 8,
                      left: 8,
                      right: 8,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          _BackCircle(onTap: () => Navigator.of(context).pop()),
                          // يمكن إضافة معلومات إضافية هنا إذا أردت
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 16),
                              child: Text(
                                p['caption'] ?? p['content'] ?? '',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 14,
                                  shadows: [
                                    Shadow(color: Colors.black45, blurRadius: 4),
                                  ],
                                ),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.center,
                              ),
                            ),
                          ),
                          const SizedBox(width: 40), // للحفاظ على التوازن
                        ],
                      ),
                    ),
                  ],
                );
              },
            ),
            _buildBackButton(), // زر رجوع احتياطي في أعلى اليسار
          ],
        ),
      ),
    );
  }

  Widget _buildBackButton() {
    return Positioned(
      top: MediaQuery.of(context).padding.top + 8,
      left: 8,
      child: _BackCircle(onTap: () => Navigator.of(context).pop()),
    );
  }
}

class _BackCircle extends StatelessWidget {
  final VoidCallback onTap;
  const _BackCircle({required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.black54,
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: const Padding(
          padding: EdgeInsets.all(10),
          child: Icon(Icons.arrow_back, color: Colors.white),
        ),
      ),
    );
  }
}