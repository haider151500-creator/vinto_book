// lib/screens/posts/post_details_screen.dart
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:provider/provider.dart';

import '../../widgets/post_card.dart';
import '../../providers/posts_provider.dart' as pp;
import '../../services/media_cache.dart';

class PostDetailsScreen extends StatefulWidget {
  final String postId;
  
  const PostDetailsScreen({
    super.key,
    required this.postId,
  });

  @override
  State<PostDetailsScreen> createState() => _PostDetailsScreenState();
}

class _PostDetailsScreenState extends State<PostDetailsScreen> {
  final _sb = Supabase.instance.client;
  Map<String, dynamic>? _post;
  bool _loading = true;
  String? _error;
  bool _isLoadingComplete = false; // ✅ متغير جديد لمنع التحديثات المتكررة

  @override
  void initState() {
    super.initState();
    // ✅ استخدام addPostFrameCallback لتأجيل تحميل البيانات بعد اكتمال البناء
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadPost();
    });
  }

  Future<void> _loadPost() async {
    // ✅ التحقق من mounted قبل أي تحديث
    if (!mounted) return;
    
    // ✅ تحديث حالة التحميل مرة واحدة فقط
    setState(() {
      _loading = true;
      _error = null;
      _isLoadingComplete = false;
    });

    bool postFound = false;
    Map<String, dynamic>? loadedPost;

    // محاولة جلب المنشور من posts_with_counts_view أولاً
    if (!postFound) {
      try {
        final rows = await _sb
            .from('posts_with_counts_view')
            .select(r'''
              id, author_id, author_name, author_avatar_url,
              content, media_url, media_urls, image_url, created_at,
              v_likes_count, v_comments_count, v_saves_count, v_views_count, v_shares_count,
              is_liked, is_saved
            ''')
            .eq('id', widget.postId)
            .limit(1);

        if (rows is List && rows.isNotEmpty) {
          final post = Map<String, dynamic>.from(rows.first as Map);
          
          post['likes_count'] = post['v_likes_count'];
          post['comments_count'] = post['v_comments_count'];
          post['saves_count'] = post['v_saves_count'];
          post['views_count'] = post['v_views_count'];
          post['shares_count'] = post['v_shares_count'];
          
          post['type'] = _determinePostType(post);
          
          loadedPost = _normalizePostMap(post);
          postFound = true;
          
          _prefetchMediaFor(loadedPost);
        }
      } catch (e) {
        print('❌ Error loading from posts_with_counts_view: $e');
      }
    }

    // إذا فشل، جرب من جدول reels
    if (!postFound) {
      try {
        final rows = await _sb
            .from('reels')
            .select('*')
            .eq('id', widget.postId)
            .limit(1);

        if (rows is List && rows.isNotEmpty) {
          final reel = Map<String, dynamic>.from(rows.first as Map);
          
          final authorId = reel['author_id']?.toString() ?? '';
          if (authorId.isNotEmpty) {
            try {
              final authorRows = await _sb
                  .from('profiles')
                  .select('name, avatar_url')
                  .eq('id', authorId)
                  .limit(1);
              
              if (authorRows is List && authorRows.isNotEmpty) {
                final authorInfo = Map<String, dynamic>.from(authorRows.first as Map);
                reel['author_name'] = authorInfo['name']?.toString() ?? 'مستخدم';
                reel['author_avatar_url'] = authorInfo['avatar_url']?.toString();
              }
            } catch (_) {}
          }
          
          loadedPost = _normalizeReelMap(reel);
          postFound = true;
          
          _prefetchMediaFor(loadedPost);
        }
      } catch (e) {
        print('❌ Error loading from reels: $e');
      }
    }

    // إذا فشل أيضاً، جرب من جدول posts العادي
    if (!postFound) {
      try {
        final rows = await _sb
            .from('posts')
            .select('''
              id, 
              user_id,
              content,
              media_url,
              media_urls,
              image_url,
              created_at
            ''')
            .eq('id', widget.postId)
            .limit(1);

        if (rows is List && rows.isNotEmpty) {
          final post = Map<String, dynamic>.from(rows.first as Map);
          
          String authorName = 'مستخدم';
          String? authorAvatar;
          
          if (post['user_id'] != null) {
            try {
              final profileRows = await _sb
                  .from('profiles')
                  .select('name, avatar_url')
                  .eq('id', post['user_id'])
                  .limit(1);
              
              if (profileRows is List && profileRows.isNotEmpty) {
                final profile = Map<String, dynamic>.from(profileRows.first as Map);
                authorName = profile['name']?.toString() ?? 'مستخدم';
                authorAvatar = profile['avatar_url']?.toString();
              }
            } catch (e) {
              print('⚠️ Error loading profile: $e');
            }
          }
          
          final postType = _determinePostType(post);
          
          final postData = {
            'id': post['id'],
            'author_id': post['user_id'],
            'author_name': authorName,
            'author_avatar_url': authorAvatar,
            'content': post['content'],
            'media_url': post['media_url'],
            'media_urls': post['media_urls'],
            'image_url': post['image_url'],
            'created_at': post['created_at'],
            'type': postType,
            'likes_count': 0,
            'comments_count': 0,
            'views_count': 0,
            'shares_count': 0,
            'is_liked': false,
            'is_saved': false,
          };
          
          loadedPost = _normalizePostMap(postData);
          postFound = true;
          
          _prefetchMediaFor(loadedPost);
        }
      } catch (e) {
        print('❌ Error loading from posts: $e');
      }
    }

    // ✅ تحديث الحالة مرة واحدة فقط بعد انتهاء جميع المحاولات
    if (mounted) {
      setState(() {
        _post = loadedPost;
        _loading = false;
        _error = postFound ? null : 'المنشور غير موجود';
        _isLoadingComplete = true;
      });
    }
  }

  // دالة جديدة لتحديد نوع المنشور بناءً على المحتوى
  String _determinePostType(Map<String, dynamic> data) {
    final mediaUrls = _normalizeUrlsList(data['media_urls']);
    for (final url in mediaUrls) {
      if (_looksLikeVideo(url)) {
        return 'reel';
      }
    }
    
    if (_looksLikeVideo(data['media_url'])) {
      return 'reel';
    }
    
    if (_looksLikeVideo(data['image_url'])) {
      return 'reel';
    }
    
    return 'post';
  }

  // نسخ الدوال المساعدة من posts_screen.dart
  String _normalizeUrl(dynamic raw) {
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

  List<String> _normalizeUrlsList(dynamic raw) {
    if (raw == null) return const [];
    if (raw is List) {
      return raw.map((e) => _normalizeUrl(e)).where((s) => s.isNotEmpty).toList();
    }
    final s = raw.toString().trim();
    if (s.isEmpty) return const [];
    try {
      final d = jsonDecode(s);
      if (d is List) {
        return d.map((e) => _normalizeUrl(e)).where((x) => x.isNotEmpty).toList();
      }
      if (d is String) return [_normalizeUrl(d)];
    } catch (_) {
      return s.split(',').map((e) => _normalizeUrl(e)).where((x) => x.isNotEmpty).toList();
    }
    return const [];
  }

  bool _looksLikeVideo(String? url) {
    if (url == null || url.isEmpty) return false;
    final lcUrl = url.toLowerCase();
    return lcUrl.endsWith('.mp4') ||
           lcUrl.endsWith('.webm') ||
           lcUrl.endsWith('.m3u8') ||
           lcUrl.contains('/hls/') ||
           lcUrl.contains('videodelivery.net') ||
           lcUrl.contains('/video') ||
           lcUrl.contains('.mov');
  }

  Map<String, dynamic> _normalizePostMap(Map<String, dynamic> m) {
    final post = Map<String, dynamic>.from(m);
    
    int _safeInt(dynamic v) {
      if (v == null) return 0;
      if (v is int) return v;
      if (v is num) return v.toInt();
      final parsed = int.tryParse('$v');
      return parsed ?? 0;
    }

    post['likes_count'] = _safeInt(
      post['likes_count'] ?? 
      post['v_likes_count'] ?? 
      post['like_count'] ?? 
      0
    );
    
    post['comments_count'] = _safeInt(
      post['comments_count'] ?? 
      post['v_comments_count'] ?? 
      post['comment_count'] ?? 
      0
    );
    
    post['saves_count'] = _safeInt(
      post['saves_count'] ?? 
      post['v_saves_count'] ?? 
      post['save_count'] ?? 
      0
    );
    
    post['views_count'] = _safeInt(
      post['views_count'] ?? 
      post['v_views_count'] ?? 
      post['view_count'] ?? 
      0
    );
    
    post['shares_count'] = _safeInt(
      post['shares_count'] ?? 
      post['v_shares_count'] ?? 
      post['share_count'] ?? 
      0
    );

    post['media_url'] = _normalizeUrl(post['media_url'] ?? post['image_url']);
    
    final mediaUrls = _normalizeUrlsList(post['media_urls']);
    if (mediaUrls.isNotEmpty) {
      post['media_urls'] = mediaUrls;
      if ((post['media_url'] as String?)?.isEmpty ?? true) {
        post['media_url'] = mediaUrls.first;
      }
    } else if (post['media_url']?.toString().isNotEmpty ?? false) {
      post['media_urls'] = [post['media_url']];
    }

    final incomingType = (post['type'] ?? '').toString().toLowerCase();
    
    final mediaUrlsList = post['media_urls'] as List?;
    final hasVideoInMediaUrls = mediaUrlsList != null && 
        mediaUrlsList.isNotEmpty && 
        ((mediaUrlsList.length > 1 && _looksLikeVideo(mediaUrlsList[1].toString())) ||
         _looksLikeVideo(mediaUrlsList.first.toString()));
    
    if (incomingType == 'reel' || hasVideoInMediaUrls) {
      post['type'] = 'reel';
      post['is_reel_embed'] = true;
      
      post['poster_url'] = _normalizeUrl(
        (post['media_urls'] as List?)?.firstOrNull?.toString() ??
        post['poster_url'] ?? post['cover_url'] ?? post['thumbnail_url'] ?? 
        post['media_url'] ?? post['image_url']
      );
    } else {
      post['type'] = 'post';
      post['poster_url'] = _normalizeUrl(post['media_url'] ?? post['image_url']);
    }

    final content = (post['content'] ?? post['caption'] ?? '').toString();
    post['content'] = content;
    if ((post['caption'] ?? '').toString().isEmpty) {
      post['caption'] = content;
    }

    return post;
  }

  Map<String, dynamic> _normalizeReelMap(Map<String, dynamic> r) {
    final rid = (r['id'] ?? r['reel_id'] ?? '').toString();
    final created = (r['created_at'] ?? DateTime.now().toIso8601String()).toString();
    
    int _safeInt(dynamic v) {
      if (v == null) return 0;
      if (v is int) return v;
      if (v is num) return v.toInt();
      final parsed = int.tryParse('$v');
      return parsed ?? 0;
    }
    
    final mediaUrls = _normalizeUrlsList(r['media_urls']);
    
    String cover = '';
    if (mediaUrls.isNotEmpty) {
      cover = mediaUrls.first;
    } else {
      cover = _normalizeUrl(
        r['cover_url'] ?? 
        r['thumbnail_url'] ?? 
        r['poster_url'] ?? 
        r['image_url'] ?? 
        r['media_url'] ?? 
        ''
      );
    }
    
    final caption = (r['caption'] ?? r['content'] ?? '').toString();
    
    String video = '';
    if (mediaUrls.length > 1) {
      video = mediaUrls[1];
    } else if (_looksLikeVideo(cover)) {
      video = cover;
      cover = '';
    }

    final hasVideo = video.isNotEmpty;
    final contentType = hasVideo ? 'reel' : 'post';

    return {
      'id': 'reel:$rid',
      'type': contentType,
      'is_reel_embed': hasVideo,
      'reel_id': rid,
      'created_at': created,
      'author_id': (r['author_id'] ?? '').toString(),
      'author_name': (r['author_name'] ?? '').toString(),
      'author_avatar_url': (r['author_avatar_url'] ?? '').toString(),
      'caption': caption,
      'content': caption,
      'media_url': cover.isNotEmpty ? cover : video,
      'image_url': cover.isNotEmpty ? cover : video,
      'poster_url': cover.isNotEmpty ? cover : video,
      'video_url': video,
      'media_urls': mediaUrls.isNotEmpty ? mediaUrls : [cover, video].where((e) => e.isNotEmpty).toList(),
      
      'likes_count': _safeInt(r['like_count'] ?? r['likes_count'] ?? 0),
      'comments_count': _safeInt(r['comment_count'] ?? r['comments_count'] ?? 0),
      'saves_count': _safeInt(r['save_count'] ?? r['saves_count'] ?? 0),
      'views_count': _safeInt(r['view_count'] ?? r['views_count'] ?? 0),
      'shares_count': _safeInt(r['share_count'] ?? r['shares_count'] ?? 0),
      
      'is_liked': null,
      'is_saved': null,
      'media': const <String>[],
    };
  }

  Future<void> _prefetchMediaFor(Map<String, dynamic> m) async {
    final poster = (m['poster_url'] ?? m['media_url'] ?? m['image_url'] ?? '').toString();
    
    String? video;
    final mediaUrls = m['media_urls'];
    if (mediaUrls is List && mediaUrls.length > 1) {
      video = mediaUrls[1].toString().trim();
    } else if (mediaUrls is List && mediaUrls.isNotEmpty && _looksLikeVideo(mediaUrls.first.toString())) {
      video = mediaUrls.first.toString().trim();
    }
    
    try {
      if (poster.isNotEmpty && !_looksLikeVideo(poster)) { 
        await MediaCache.I.prefetchImage(poster); 
      }
    } catch (_) {}
    
    try {
      if (video != null && video.isNotEmpty) { 
        await MediaCache.I.prefetchVideo(video); 
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('المنشور'),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => Navigator.of(context).pop(),
        ),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.error_outline, size: 48, color: Colors.red[300]),
                      const SizedBox(height: 16),
                      Text(_error!),
                      const SizedBox(height: 16),
                      ElevatedButton(
                        onPressed: _loadPost,
                        child: const Text('إعادة المحاولة'),
                      ),
                    ],
                  ),
                )
              : _post == null
                  ? const Center(child: Text('المنشور غير موجود'))
                  : SingleChildScrollView(
                      child: PostCard(
                        post: _post!,
                        onChanged: (updated) {
                          if (mounted) {
                            setState(() {
                              _post = updated;
                            });
                          }
                        },
                        onDeleted: () {
                          if (mounted) {
                            Navigator.of(context).pop();
                          }
                        },
                        onRequireReloadAll: () async {
                          await _loadPost();
                        },
                      ),
                    ),
    );
  }
}