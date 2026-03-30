// lib/providers/posts_provider.dart
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

class PostsProvider extends ChangeNotifier {
  final SupabaseClient sb = Supabase.instance.client;

  static const String _bucket = 'posts';

  // ✅ مفاتيح الكاش المحلي
  static const String _kPostsCache = 'cache.posts.v1';
  static const String _kStoriesCache = 'cache.stories.v1';

  List<Map<String, dynamic>> _posts = [];
  List<Map<String, dynamic>> _stories = [];
  bool _loadingPosts = false;
  bool _loadingStories = false;

  final Set<String> _friendIds = {};
  bool _friendIdsLoaded = false;
  String? _lastUid;

  RealtimeChannel? _postsCh;
  RealtimeChannel? _likesCh;
  RealtimeChannel? _commentsCh;

  StreamSubscription<dynamic>? _authSub;

  PostsProvider() {
    _lastUid = sb.auth.currentUser?.id;

    // ✅ اعرض الكاش فورًا على الإقلاع (لن تنتظر الشبكة)
    _hydrateFromCache();

    _authSub = sb.auth.onAuthStateChange.listen((data) {
      final newUid = data.session?.user.id;
      if (newUid != _lastUid) {
        _friendIds
          ..clear();
        _friendIdsLoaded = false;
        _lastUid = newUid;
      }
      if (data.event == AuthChangeEvent.signedOut ||
          data.event == AuthChangeEvent.userDeleted) {
        stopRealtimeFeed();
        _posts = [];
        _stories = [];
        notifyListeners();
      }
    });
  }

  List<Map<String, dynamic>> get posts => _posts;
  List<Map<String, dynamic>> get stories => _stories;
  bool get loadingPosts => _loadingPosts;
  bool get loadingStories => _loadingStories;

  // ========= كاش محلي =========
  Future<void> _hydrateFromCache() async {
    try {
      final sp = await SharedPreferences.getInstance();
      final pTxt = sp.getString(_kPostsCache);
      final sTxt = sp.getString(_kStoriesCache);

      if (pTxt != null && pTxt.isNotEmpty) {
        final arr = jsonDecode(pTxt);
        if (arr is List) {
          _posts = arr
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList();
        }
      }
      if (sTxt != null && sTxt.isNotEmpty) {
        final arr = jsonDecode(sTxt);
        if (arr is List) {
          _stories = arr
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList();
        }
      }
      if (_posts.isNotEmpty || _stories.isNotEmpty) {
        notifyListeners(); // يعرض البيانات مباشرة
      }
    } catch (_) {
      // تجاهل أخطاء الكاش
    }
  }

  Future<void> _savePostsCache() async {
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setString(_kPostsCache, jsonEncode(_posts));
    } catch (_) {}
  }

  Future<void> _saveStoriesCache() async {
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setString(_kStoriesCache, jsonEncode(_stories));
    } catch (_) {}
  }

  // ========= أدوات عامة =========
  List<String> _dedupeUrls(Iterable<String> urls) {
    final seen = <String>{};
    final out = <String>[];
    for (final u in urls) {
      final k = u.trim();
      if (k.isEmpty) continue;
      if (seen.add(k)) out.add(u);
    }
    return out;
  }

  String _bust(String url) => '$url?v=${DateTime.now().microsecondsSinceEpoch}';

  // === Helper: قراءة الخصوصية الافتراضية من البروفايل بأمان
  Future<String> _defaultPrivacyFor(String userId) async {
    try {
      final pr = await sb
          .from('profiles')
          .select('privacy')
          .eq('id', userId)
          .maybeSingle();

      final val = (pr != null ? pr['privacy']?.toString() : null);
      if (val == 'friends' || val == 'public' || val == 'private') {
        return val!;
      }
    } catch (_) {}
    return 'public';
  }

  // ======== تطبيع المنشور ========
  Map<String, dynamic> _normalizePost(Map<String, dynamic> raw) {
    final m = Map<String, dynamic>.from(raw);

    if ((m['user_id'] == null || '${m['user_id']}'.isEmpty) &&
        m['author_id'] != null &&
        '${m['author_id']}'.isNotEmpty) {
      m['user_id'] = m['author_id'];
    }

    final c = (m['content']?.toString() ?? '').trim();
    final b = (m['body']?.toString() ?? '').trim();
    final cap = (m['caption']?.toString() ?? '').trim();
    m['content'] = c.isNotEmpty ? c : (b.isNotEmpty ? b : cap);

    List<String> _asList(dynamic v) {
      if (v == null) return [];
      if (v is List) {
        return v
            .map((e) => e?.toString() ?? '')
            .where((e) => e.trim().isNotEmpty)
            .toList();
      }
      if (v is String) {
        final s = v.trim();
        if (s.isEmpty) return [];
        if (s.startsWith('[') && s.endsWith(']')) {
          try {
            final arr = jsonDecode(s);
            if (arr is List) {
              return arr
                  .map((e) => e?.toString() ?? '')
                  .where((e) => e.trim().isNotEmpty)
                  .toList();
            }
          } catch (_) {}
        }
        return [s];
      }
      return [];
    }

    var urls = <String>[];
    urls.addAll(_asList(m['media_urls']));
    urls.addAll(_asList(m['media']));
    urls.addAll(_asList(m['media_url']));
    urls = _dedupeUrls(urls);

    if (urls.isNotEmpty) {
      m['media_urls'] = urls;
      m['media_count'] = urls.length;
      final img = (m['image_url']?.toString() ?? '').trim();
      if (img.isEmpty) m['image_url'] = urls.first;
    }

    int _asInt(dynamic v) {
      if (v == null) return 0;
      if (v is int) return v;
      if (v is num) return v.toInt();
      return int.tryParse(v.toString()) ?? 0;
    }

    m['likes_count'] = _asInt(m['likes_count'] ?? m['v_likes_count']);
    m['comments_count'] = _asInt(m['comments_count'] ?? m['v_comments_count']);

    return m;
  }

  // ======== تحميل مُعرّفات الأصدقاء ========
  Future<void> _ensureFriendIds() async {
    final meNow = sb.auth.currentUser?.id;
    if (_friendIdsLoaded && meNow == _lastUid) return;

    final me = meNow;
    _friendIds.clear();
    _friendIdsLoaded = false;
    _lastUid = me;

    if (me == null) {
      _friendIdsLoaded = true;
      return;
    }
    try {
      final rows = await sb
          .from('friends')
          .select('user_a,user_b')
          .or('user_a.eq.$me,user_b.eq.$me');

      for (final r in (rows as List)) {
        final a = (r as Map)['user_a']?.toString();
        final b = r['user_b']?.toString();
        if (a != null && a != me) _friendIds.add(a);
        if (b != null && b != me) _friendIds.add(b);
      }
    } catch (e) {
      if (kDebugMode) {
        print('ensureFriendIds error: $e');
      }
      _friendIds.clear();
    } finally {
      _friendIdsLoaded = true;
    }
  }

  String _privacyOrFilter() {
    final me = sb.auth.currentUser?.id;
    final conds = <String>['privacy.eq.public'];
    if (me != null) {
      conds.add('user_id.eq.$me');
      if (_friendIds.isNotEmpty) {
        final list = _friendIds.map((e) => '"$e"').join(',');
        conds.add('and(privacy.eq.friends,user_id.in.($list))');
      }
    }
    return conds.join(',');
  }

  // ======== تحميل المنشورات (كاش أولًا) ========
  Future<void> reload({String? q}) async {
    _loadingPosts = true;
    notifyListeners();

    // ✅ أظهر الكاش فورًا (في حال تم النداء قبل الإقلاع)
    await _hydrateFromCache();

    try {
      await _ensureFriendIds();

      PostgrestFilterBuilder query = sb
          .from('posts')
          .select('''
            id, user_id, author_id, body, content, caption,
            image_url, media_url, media_urls, media_count,
            music_url, privacy, created_at, updated_at,
            likes_count, comments_count
          ''');

      query = query.or(_privacyOrFilter());

      if (q != null && q.trim().isNotEmpty) {
        final s = q.trim();
        query = query.or(
            'body.ilike.%$s%,content.ilike.%$s%,caption.ilike.%$s%');
      }

      final data = await query.order('created_at', ascending: false);
      _posts = (data as List)
          .map<Map<String, dynamic>>(
              (e) => _normalizePost(Map<String, dynamic>.from(e)))
          .toList();

      // ✅ خزّن الكاش بعد النجاح
      unawaited(_savePostsCache());
    } catch (e, st) {
      if (kDebugMode) {
        print('reload posts error: $e\n$st');
      }
      // ✅ فشل الشبكة: نبقى على الكاش الحالي (المعروض بالفعل)
    } finally {
      _loadingPosts = false;
      notifyListeners();
    }
  }

  Future<void> loadStories() async {
    _loadingStories = true;
    notifyListeners();

    // ✅ اعرض الكاش بسرعة
    await _hydrateFromCache();

    try {
      final nowIso = DateTime.now().toUtc().toIso8601String();
      final data = await sb
          .from('stories')
          .select('id, user_id, image_url, music_url, created_at, expires_at')
          .gt('expires_at', nowIso)
          .order('created_at', ascending: false);
      _stories = (data as List).cast<Map<String, dynamic>>();

      unawaited(_saveStoriesCache());
    } catch (e, st) {
      if (kDebugMode) print('load stories error: $e\n$st');
      // أبقِ الكاش المعروض
    } finally {
      _loadingStories = false;
      notifyListeners();
    }
  }

  // ============================
  //  النشر بعدّة صور
  // ============================
  Future<Map<String, dynamic>> createPostWithImages({
    required List<XFile> images,
    String? body,
    String? content,
    String? caption,
    String privacy = 'public',
    String? musicUrl,
  }) async {
    final bytesList = <Uint8List>[];
    for (final f in images) {
      bytesList.add(await f.readAsBytes());
    }
    return _createPostCore(
      imagesBytes: bytesList,
      body: body,
      content: content,
      caption: caption,
      privacy: privacy,
      musicUrl: musicUrl,
    );
  }

  Future<Map<String, dynamic>> createPostFromDraft(
      Map<String, dynamic> draft) async {
    if (draft['images'] is List<XFile>) {
      return createPostWithImages(
        images: (draft['images'] as List<XFile>),
        body: draft['body']?.toString(),
        content: draft['content']?.toString(),
        caption: draft['caption']?.toString(),
        privacy: (draft['privacy'] ?? 'public').toString(),
        musicUrl: draft['music_url']?.toString(),
      );
    }

    final bytesList = <Uint8List>[];
    if (draft['image_bytes_list'] is List) {
      bytesList
          .addAll((draft['image_bytes_list'] as List).whereType<Uint8List>());
    } else if (draft['image_bytes'] is Uint8List) {
      bytesList.add(draft['image_bytes'] as Uint8List);
    }

    return _createPostCore(
      imagesBytes: bytesList,
      body: draft['body']?.toString(),
      content: draft['content']?.toString(),
      caption: draft['caption']?.toString(),
      privacy: (draft['privacy'] ?? 'public').toString(),
      musicUrl: draft['music_url']?.toString(),
    );
  }

  bool _isRetryableUpdateError(Object e) {
    final s = e.toString().toLowerCase();
    return s.contains('pgrst204') ||
        s.contains('could not find') ||
        s.contains('does not exist') ||
        s.contains('schema cache') ||
        s.contains('invalid input syntax') ||
        s.contains('cannot extract elements from a scalar') ||
        s.contains('is of type');
  }

  Future<bool> _tryUpdateImages(
    String postId,
    List<String> urls, {
    String? content,
  }) async {
    Object? lastErr;

    Future<bool> _attempt(Map<String, dynamic> payload) async {
      try {
        await sb.from('posts').update(payload).eq('id', postId);
        return true;
      } catch (e) {
        lastErr = e;
        if (!_isRetryableUpdateError(e)) rethrow;
        return false;
      }
    }

    final mediaUrls = _dedupeUrls(urls);
    final first = mediaUrls.isNotEmpty ? mediaUrls.first : null;
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final jsonText = jsonEncode(mediaUrls);

    if (await _attempt({
      if (content != null && content.trim().isNotEmpty) 'content': content.trim(),
      'media_urls': mediaUrls,
      'media_count': mediaUrls.length,
      'image_url': first,
      'updated_at': nowIso,
    })) return true;

    if (await _attempt({
      if (content != null && content.trim().isNotEmpty) 'content': content.trim(),
      'media': mediaUrls,
      'media_count': mediaUrls.length,
      'image_url': first,
      'updated_at': nowIso,
    })) return true;

    if (await _attempt({
      if (content != null && content.trim().isNotEmpty) 'content': content.trim(),
      'media_url': mediaUrls,
      'media_count': mediaUrls.length,
      'image_url': first,
      'updated_at': nowIso,
    })) return true;

    if (await _attempt({
      if (content != null && content.trim().isNotEmpty) 'content': content.trim(),
      'media_url': jsonText,
      'image_url': first,
      'updated_at': nowIso,
    })) return true;

    if (await _attempt({
      if (content != null && content.trim().isNotEmpty) 'content': content.trim(),
      'image_url': jsonText,
      'updated_at': nowIso,
    })) return true;

    if (first != null) {
      if (await _attempt({
        if (content != null && content.trim().isNotEmpty)
          'content': content.trim(),
        'image_url': first,
        'media_count': 1,
        'updated_at': nowIso,
      })) return true;
    }

    if (kDebugMode) {
      print('update images failed: $lastErr');
    }
    return false;
  }

  Future<Map<String, dynamic>> _createPostCore({
    required List<Uint8List> imagesBytes,
    String? body,
    String? content,
    String? caption,
    String privacy = 'public',
    String? musicUrl,
  }) async {
    final uid = sb.auth.currentUser?.id;
    if (uid == null) throw 'لم يتم تسجيل الدخول';

    final now = DateTime.now().toUtc();
    final inserted = await sb
        .from('posts')
        .insert({
          'user_id': uid,
          'body': body ?? content ?? caption,
          'content': content ?? body ?? caption,
          'caption': caption ?? content ?? body,
          'privacy': privacy,
          'music_url': musicUrl,
          'created_at': now.toIso8601String(),
          'updated_at': now.toIso8601String(),
        })
        .select('id')
        .single();

    final postId = (inserted as Map)['id'].toString();

    final urls = <String>[];
    if (imagesBytes.isNotEmpty) {
      final storage = sb.storage.from(_bucket);
      final uuid = const Uuid();
      for (final b in imagesBytes) {
        final path = '$uid/$postId/${uuid.v4()}.jpg';
        await storage.uploadBinary(
          path,
          b,
          fileOptions:
              const FileOptions(contentType: 'image/jpeg', upsert: false),
        );
        final pub = storage.getPublicUrl(path);
        urls.add(_bust(pub));
      }
    }

    if (urls.isNotEmpty) {
      final ok = await _tryUpdateImages(postId, urls, content: content);
      if (!ok && kDebugMode) {
        print('Warning: post created without media_urls fallback applied.');
      }
    }

    await reload();

    final row = await sb
        .from('posts')
        .select(
            'id, user_id, author_id, body, content, caption, image_url, media_urls, media_count, music_url, privacy, created_at, updated_at, likes_count, comments_count')
        .eq('id', postId)
        .single();

    return _normalizePost(row as Map<String, dynamic>);
  }

  // ====== قصص ======
  Future<Map<String, dynamic>> createStory(
      {required XFile image, String? musicUrl}) async {
    final bytes = await image.readAsBytes();
    return createStoryFromBytes(bytes, musicUrl: musicUrl);
  }

  Future<Map<String, dynamic>> createStoryFromBytes(Uint8List bytes,
      {String? musicUrl}) async {
    final uid = sb.auth.currentUser?.id;
    if (uid == null) throw 'لم يتم تسجيل الدخول';

    final storage = sb.storage.from(_bucket);
    final path = 'stories/$uid/${const Uuid().v4()}.jpg';
    await storage.uploadBinary(
      path,
      bytes,
      fileOptions:
          const FileOptions(contentType: 'image/jpeg', upsert: false),
    );
    final url = _bust(storage.getPublicUrl(path));

    final now = DateTime.now().toUtc();
    final expires = now.add(const Duration(hours: 24));

    final row = await sb
        .from('stories')
        .insert({
          'user_id': uid,
          'image_url': url,
          'music_url': musicUrl,
          'created_at': now.toIso8601String(),
          'expires_at': expires.toIso8601String(),
        })
        .select('id, user_id, image_url, music_url, created_at, expires_at')
        .single();

    await loadStories();
    return row as Map<String, dynamic>;
  }

  // ====== منشورات تحديث الأفاتار/الغلاف ======
  Future<void> createAvatarUpdatePost(String imageUrl) async {
    final uid = sb.auth.currentUser?.id;
    if (uid == null) return;
    try {
      String displayName = 'المستخدم';
      final p = await sb
          .from('profiles')
          .select('name')
          .eq('id', uid)
          .maybeSingle();
      if (p != null && (p['name'] as String?)?.trim().isNotEmpty == true) {
        displayName = (p['name'] as String).trim();
      }

      final privacy = await _defaultPrivacyFor(uid);
      final text = 'قام $displayName بتحديث صورة ملفه الشخصي';

      await sb.from('posts').insert({
        'user_id': uid,
        'content': text,
        'image_url': imageUrl,
        'media_urls': [imageUrl],
        'privacy': privacy,
        'created_at': DateTime.now().toUtc().toIso8601String(),
      });

      await reload();
    } catch (e) {
      if (kDebugMode) print('createAvatarUpdatePost error: $e');
    }
  }

  Future<void> createCoverUpdatePost(String imageUrl) async {
    final uid = sb.auth.currentUser?.id;
    if (uid == null) return;
    try {
      String displayName = 'المستخدم';
      final p = await sb
          .from('profiles')
          .select('name')
          .eq('id', uid)
          .maybeSingle();
      if (p != null && (p['name'] as String?)?.trim().isNotEmpty == true) {
        displayName = (p['name'] as String).trim();
      }

      final privacy = await _defaultPrivacyFor(uid);
      final text = 'قام $displayName بتحديث صورة الغلاف';

      await sb.from('posts').insert({
        'user_id': uid,
        'content': text,
        'image_url': imageUrl,
        'media_urls': [imageUrl],
        'privacy': privacy,
        'created_at': DateTime.now().toUtc().toIso8601String(),
      });

      await reload();
    } catch (e) {
      if (kDebugMode) print('createCoverUpdatePost error: $e');
    }
  }

  // ====== Realtime للخيط العام ======
  void startRealtimeFeed() {
    if (_postsCh == null) {
      _postsCh = sb.channel('posts_feed');
      _postsCh!
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'posts',
            callback: (payload) async {
              try {
                await _ensureFriendIds();
                final evt = payload.eventType;
                final newRow =
                    (payload.newRecord as Map?)?.cast<String, dynamic>();
                final oldRow =
                    (payload.oldRecord as Map?)?.cast<String, dynamic>();

                bool visible(Map<String, dynamic> m) {
                  final author =
                      (m['user_id'] ?? m['author_id'])?.toString();
                  final privacy = (m['privacy'] ?? 'public').toString();
                  final me = sb.auth.currentUser?.id;
                  if (privacy == 'public') return true;
                  if (me != null && author == me) return true;
                  if (privacy == 'friends' &&
                      author != null &&
                      _friendIds.contains(author)) {
                    return true;
                  }
                  return false;
                }

                if (evt == PostgresChangeEvent.insert &&
                    newRow != null &&
                    visible(newRow)) {
                  final n = _normalizePost(newRow);
                  _posts.insert(0, n);
                  notifyListeners();
                  unawaited(_savePostsCache());
                } else if (evt == PostgresChangeEvent.update &&
                    newRow != null) {
                  final n = _normalizePost(newRow);
                  final idx = _posts.indexWhere((p) => p['id'] == n['id']);
                  if (idx != -1) {
                    if (visible(n)) {
                      _posts[idx] = n;
                    } else {
                      _posts.removeAt(idx);
                    }
                    notifyListeners();
                    unawaited(_savePostsCache());
                  } else if (visible(n)) {
                    _posts.insert(0, n);
                    notifyListeners();
                    unawaited(_savePostsCache());
                  }
                } else if (evt == PostgresChangeEvent.delete &&
                    oldRow != null) {
                  _posts.removeWhere((p) => p['id'] == oldRow['id']);
                  notifyListeners();
                  unawaited(_savePostsCache());
                }
              } catch (e) {
                if (kDebugMode) print('realtime posts error: $e');
              }
            },
          )
          .subscribe();
    }

    if (_likesCh == null) {
      _likesCh = sb.channel('posts_likes');
      _likesCh!
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'likes',
            callback: (payload) {
              try {
                final evt = payload.eventType;
                final mNew =
                    (payload.newRecord as Map?)?.cast<String, dynamic>();
                final mOld =
                    (payload.oldRecord as Map?)?.cast<String, dynamic>();

                String? _extractPostId(Map<String, dynamic>? m) {
                  if (m == null) return null;
                  for (final k in const [
                    'post_id',
                    'postId',
                    'pid',
                    'post'
                  ]) {
                    final v = m[k];
                    if (v != null) return v.toString();
                  }
                  return null;
                }

                if (evt == PostgresChangeEvent.insert) {
                  final pid = _extractPostId(mNew);
                  if (pid != null) applyLocalLike(pid, 1);
                } else if (evt == PostgresChangeEvent.delete) {
                  final pid = _extractPostId(mOld);
                  if (pid != null) applyLocalLike(pid, -1);
                } else if (evt == PostgresChangeEvent.update) {
                  final p1 = _extractPostId(mOld);
                  final p2 = _extractPostId(mNew);
                  if (p1 != null && p1 != p2) {
                    refreshOne(p1);
                  }
                  if (p2 != null) {
                    refreshOne(p2);
                  }
                }
              } catch (e) {
                if (kDebugMode) print('realtime likes error: $e');
              }
            },
          )
          .subscribe();
    }

    if (_commentsCh == null) {
      _commentsCh = sb.channel('posts_comments');
      _commentsCh!
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'comments',
            callback: (payload) {
              try {
                final evt = payload.eventType;
                final mNew =
                    (payload.newRecord as Map?)?.cast<String, dynamic>();
                final mOld =
                    (payload.oldRecord as Map?)?.cast<String, dynamic>();

                String? _extractPostId(Map<String, dynamic>? m) {
                  if (m == null) return null;
                  for (final k in const [
                    'post_id',
                    'postId',
                    'pid',
                    'post'
                  ]) {
                    final v = m[k];
                    if (v != null) return v.toString();
                  }
                  return null;
                }

                if (evt == PostgresChangeEvent.insert) {
                  final pid = _extractPostId(mNew);
                  if (pid != null) applyLocalComment(pid, 1);
                } else if (evt == PostgresChangeEvent.delete) {
                  final pid = _extractPostId(mOld);
                  if (pid != null) applyLocalComment(pid, -1);
                } else if (evt == PostgresChangeEvent.update) {
                  final p2 =
                      _extractPostId(mNew) ?? _extractPostId(mOld);
                  if (p2 != null) refreshOne(p2);
                }
              } catch (e) {
                if (kDebugMode) print('realtime comments error: $e');
              }
            },
          )
          .subscribe();
    }
  }

  void stopRealtimeFeed() {
    if (_postsCh != null) {
      sb.removeChannel(_postsCh!);
      _postsCh = null;
    }
    if (_likesCh != null) {
      sb.removeChannel(_likesCh!);
      _likesCh = null;
    }
    if (_commentsCh != null) {
      sb.removeChannel(_commentsCh!);
      _commentsCh = null;
    }
  }

  Future<void> refreshOne(String postId) async {
    try {
      final row = await sb
          .from('posts')
          .select('''
            id, user_id, author_id, body, content, caption,
            image_url, media_url, media_urls, media_count,
            music_url, privacy, created_at, updated_at,
            likes_count, comments_count
          ''')
          .eq('id', postId)
          .maybeSingle();

      if (row != null) {
        final n = _normalizePost(row as Map<String, dynamic>);
        final idx = _posts.indexWhere((p) => p['id'] == postId);
        if (idx != -1) {
          _posts[idx] = n;
        } else {
          _posts.insert(0, n);
        }
        notifyListeners();
        unawaited(_savePostsCache());
      }
    } catch (e) {
      if (kDebugMode) print('refreshOne error: $e');
    }
  }

  void applyLocalLike(String postId, int delta) {
    final idx = _posts.indexWhere((p) => p['id'] == postId);
    if (idx == -1) return;
    final m = Map<String, dynamic>.from(_posts[idx]);
    final cur =
        (m['likes_count'] is num) ? (m['likes_count'] as num).toInt() : 0;
    final next = (cur + delta).clamp(0, 1 << 31);
    m['likes_count'] = next;
    _posts[idx] = m;
    notifyListeners();
    unawaited(_savePostsCache());
  }

  void applyLocalComment(String postId, int delta) {
    final idx = _posts.indexWhere((p) => p['id'] == postId);
    if (idx == -1) return;
    final m = Map<String, dynamic>.from(_posts[idx]);
    final cur = (m['comments_count'] is num)
        ? (m['comments_count'] as num).toInt()
        : 0;
    final next = (cur + delta).clamp(0, 1 << 31);
    m['comments_count'] = next;
    _posts[idx] = m;
    notifyListeners();
    unawaited(_savePostsCache());
  }

  void applyLocalCounters(String postId, {int? likes, int? comments}) {
    final idx = _posts.indexWhere((p) => p['id'] == postId);
    if (idx == -1) return;
    final m = Map<String, dynamic>.from(_posts[idx]);
    if (likes != null) m['likes_count'] = likes;
    if (comments != null) m['comments_count'] = comments;
    _posts[idx] = m;
    notifyListeners();
    unawaited(_savePostsCache());
  }

  @override
  void dispose() {
    stopRealtimeFeed();
    _authSub?.cancel();
    super.dispose();
  }
}
