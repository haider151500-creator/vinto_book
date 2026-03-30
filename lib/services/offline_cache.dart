// lib/services/offline_cache.dart
//
// كاش خفيف للأوفلاين (SharedPreferences):
// - تخزين بروفايل مصغّر لكل مستخدم: id, name, avatar_url.
// - كاش قائمة الخيوط "الرسائل": thread_id, other_user_id, last_text, last_ts.
// - ربط الخيط بالمستخدم: thread_id -> other_user_id لعرض الاسم/الصورة أوفلاين.
// - getThreadHeader(threadId): يعيد userId + name + avatarUrl من الكاش إن وُجد.
// - نظام التخزين الكامل للميديا: فيديوهات وصور كاملة للأوفلاين

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:http/http.dart' as http;
import 'media_cache.dart';

// ================== نماذج ==================

class ProfileMini {
  final String id;
  final String name;
  final String? avatarUrl;
  final int updatedAt; // epoch ms

  ProfileMini({
    required this.id,
    required this.name,
    required this.avatarUrl,
    required this.updatedAt,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'avatar_url': avatarUrl,
        'updated_at': updatedAt,
      };

  static ProfileMini fromJson(Map<String, dynamic> m) => ProfileMini(
        id: (m['id'] ?? '').toString(),
        name: (m['name'] ?? 'مستخدم').toString(),
        avatarUrl: (m['avatar_url'] as String?),
        updatedAt: (m['updated_at'] as num?)?.toInt() ?? 0,
      );
}

class ThreadMini {
  final String threadId;
  final String otherUserId;
  final String? lastText;
  final int lastTs; // epoch ms

  ThreadMini({
    required this.threadId,
    required this.otherUserId,
    required this.lastText,
    required this.lastTs,
  });

  Map<String, dynamic> toJson() => {
        'thread_id': threadId,
        'other_user_id': otherUserId,
        'last_text': lastText,
        'last_ts': lastTs,
      };

  static ThreadMini fromJson(Map<String, dynamic> m) => ThreadMini(
        threadId: (m['thread_id'] ?? '').toString(),
        otherUserId: (m['other_user_id'] ?? '').toString(),
        lastText: (m['last_text'] as String?),
        lastTs: (m['last_ts'] as num?)?.toInt() ?? 0,
      );
}

/// هيكل جاهز لقراءة هيدر خيط أوفلاين (name/avatar)
class ThreadHeader {
  final String? userId;
  final String? name;
  final String? avatarUrl;

  const ThreadHeader({this.userId, this.name, this.avatarUrl});
}

// ================== نظام التخزين الكامل للميديا ==================

class MediaStorage {
  MediaStorage._();
  static final MediaStorage I = MediaStorage._();

  static const _mediaCacheKey = 'media_storage_v1';
  static const _maxCacheSize = 500 * 1024 * 1024; // 500 MB
  static const _cleanupThreshold = 400 * 1024 * 1024; // 400 MB

  Directory? _cacheDir;
  final Map<String, String> _urlToPath = {}; // URL -> مسار الملف المحلي
  final Map<String, int> _urlToSize = {}; // URL -> حجم الملف
  final Map<String, int> _urlToLastAccess = {}; // URL -> وقت آخر وصول
  bool _initialized = false;

  // ✅ للويب: استخدام SharedPreferences كبديل
  SharedPreferences? _webPrefs;
  final Map<String, String> _webMemoryCache = {}; // كاش مؤقت للويب

  Future<void> _ensureInitialized() async {
    if (_initialized) return;
    
    // ✅ التحقق من منصة الويب
    if (kIsWeb) {
      _webPrefs = await SharedPreferences.getInstance();
      await _loadWebIndex();
      _initialized = true;
      return;
    }
    
    // للموبايل
    try {
      final appDir = await getApplicationDocumentsDirectory();
      _cacheDir = Directory(p.join(appDir.path, 'media_cache'));
      if (!await _cacheDir!.exists()) {
        await _cacheDir!.create(recursive: true);
      }
    } catch (e) {
      print('⚠️ Could not create cache directory: $e');
    }

    await _loadIndex();
    _initialized = true;
  }

  Future<void> _loadWebIndex() async {
    if (_webPrefs == null) return;
    
    final raw = _webPrefs!.getString(_mediaCacheKey);
    if (raw == null || raw.isEmpty) return;

    try {
      final Map<String, dynamic> index = jsonDecode(raw);
      _webMemoryCache.clear();
      
      for (final entry in index.entries) {
        final url = entry.key;
        final data = entry.value;
        
        if (data is Map) {
          final path = data['path'] as String?;
          if (path != null) {
            _webMemoryCache[url] = path;
          }
        }
      }
    } catch (_) {
      _webMemoryCache.clear();
    }
  }

  Future<void> _saveWebIndex() async {
    if (_webPrefs == null) return;
    
    final Map<String, dynamic> index = {};
    
    for (final url in _webMemoryCache.keys) {
      index[url] = {
        'path': _webMemoryCache[url],
        'size': 0,
        'last_access': DateTime.now().millisecondsSinceEpoch,
      };
    }

    await _webPrefs!.setString(_mediaCacheKey, jsonEncode(index));
  }

  Future<void> _loadIndex() async {
    if (kIsWeb) return;
    
    final sp = await SharedPreferences.getInstance();
    final raw = sp.getString(_mediaCacheKey);
    if (raw == null || raw.isEmpty) return;

    try {
      final Map<String, dynamic> index = jsonDecode(raw);
      _urlToPath.clear();
      _urlToSize.clear();
      _urlToLastAccess.clear();

      for (final entry in index.entries) {
        final url = entry.key;
        final data = entry.value;
        
        if (data is Map) {
          final path = data['path'] as String?;
          final size = data['size'] as int? ?? 0;
          final lastAccess = data['last_access'] as int? ?? 0;
          
          if (path != null) {
            final file = File(path);
            try {
              if (await file.exists()) {
                _urlToPath[url] = path;
                _urlToSize[url] = size;
                _urlToLastAccess[url] = lastAccess;
              }
            } catch (_) {}
          }
        }
      }
    } catch (_) {
      _urlToPath.clear();
      _urlToSize.clear();
      _urlToLastAccess.clear();
    }
  }

  Future<void> _saveIndex() async {
    if (kIsWeb) return;
    
    final Map<String, dynamic> index = {};
    
    for (final url in _urlToPath.keys) {
      index[url] = {
        'path': _urlToPath[url],
        'size': _urlToSize[url] ?? 0,
        'last_access': _urlToLastAccess[url] ?? 0,
      };
    }

    final sp = await SharedPreferences.getInstance();
    await sp.setString(_mediaCacheKey, jsonEncode(index));
  }

  String _generateFilename(String url) {
    final hash = md5.convert(utf8.encode(url)).toString();
    final extension = p.extension(url).split('?').first;
    if (extension.isEmpty) return hash;
    return '$hash$extension';
  }

  Future<void> _cleanupIfNeeded() async {
    if (kIsWeb) return; // ✅ الويب لا يحتاج تنظيف
    
    await _ensureInitialized();
    
    int totalSize = 0;
    for (final size in _urlToSize.values) {
      totalSize += size;
    }

    if (totalSize <= _maxCacheSize) return;

    // فرز الملفات حسب آخر وصول (الأقدم أولاً)
    final sortedUrls = _urlToLastAccess.keys.toList()
      ..sort((a, b) => (_urlToLastAccess[a] ?? 0).compareTo(_urlToLastAccess[b] ?? 0));

    // حذف الملفات القديمة حتى نصل تحت الحد الأدنى
    for (final url in sortedUrls) {
      final filePath = _urlToPath[url];
      if (filePath != null) {
        final file = File(filePath);
        try {
          if (await file.exists()) {
            final size = _urlToSize[url] ?? 0;
            totalSize -= size;
            
            await file.delete();
            _urlToPath.remove(url);
            _urlToSize.remove(url);
            _urlToLastAccess.remove(url);
          }
        } catch (_) {}
      }

      if (totalSize <= _cleanupThreshold) break;
    }

    await _saveIndex();
  }

  /// تنزيل وتخزين ميديا كاملة للأوفلاين
  Future<void> storeMedia(String url) async {
    await _ensureInitialized();
    
    // ✅ للويب: استخدم SharedPreferences
    if (kIsWeb) {
      _webMemoryCache[url] = url;
      await _saveWebIndex();
      print('✅ Web media cached: ${url.split('/').last}');
      return;
    }
    
    // للموبايل
    if (_cacheDir == null) return;
    
    // إذا كان الملف مخزناً بالفعل، فقط حدث وقت الوصول
    if (_urlToPath.containsKey(url)) {
      _urlToLastAccess[url] = DateTime.now().millisecondsSinceEpoch;
      await _saveIndex();
      return;
    }

    try {
      final response = await http.get(Uri.parse(url));
      if (response.statusCode != 200) return;

      final bytes = response.bodyBytes;
      final filename = _generateFilename(url);
      final file = File(p.join(_cacheDir!.path, filename));
      
      await file.writeAsBytes(bytes);

      _urlToPath[url] = file.path;
      _urlToSize[url] = bytes.length;
      _urlToLastAccess[url] = DateTime.now().millisecondsSinceEpoch;

      await _saveIndex();
      unawaited(_cleanupIfNeeded());
      
      print('✅ Media stored offline: ${p.basename(filename)} (${bytes.length ~/ 1024} KB)');
    } catch (e) {
      print('❌ Failed to store media: $e');
    }
  }

  /// الحصول على رابط محلي للميديا (إذا كانت مخزنة) أو الرابط الأصلي
  Future<String> getLocalUrl(String url) async {
    await _ensureInitialized();
    
    // ✅ للويب
    if (kIsWeb) {
      if (_webMemoryCache.containsKey(url)) {
        return _webMemoryCache[url]!;
      }
      return url;
    }
    
    // للموبايل
    if (_urlToPath.containsKey(url)) {
      final filePath = _urlToPath[url];
      if (filePath != null) {
        final file = File(filePath);
        try {
          if (await file.exists()) {
            _urlToLastAccess[url] = DateTime.now().millisecondsSinceEpoch;
            await _saveIndex();
            return 'file://$filePath';
          }
        } catch (_) {}
      }
    }
    
    return url;
  }

  /// التحقق إذا كانت الميديا مخزنة محلياً
  Future<bool> isMediaCached(String url) async {
    await _ensureInitialized();
    
    // ✅ للويب
    if (kIsWeb) {
      return _webMemoryCache.containsKey(url);
    }
    
    // للموبايل
    if (_urlToPath.containsKey(url)) {
      final filePath = _urlToPath[url];
      if (filePath != null) {
        final file = File(filePath);
        try {
          return await file.exists();
        } catch (_) {
          return false;
        }
      }
    }
    
    return false;
  }

  /// مسح ميديا معينة من التخزين
  Future<void> removeMedia(String url) async {
    await _ensureInitialized();
    
    // ✅ للويب
    if (kIsWeb) {
      _webMemoryCache.remove(url);
      await _saveWebIndex();
      return;
    }
    
    // للموبايل
    final filePath = _urlToPath[url];
    if (filePath != null) {
      final file = File(filePath);
      try {
        if (await file.exists()) {
          await file.delete();
        }
      } catch (_) {}
    }
    
    _urlToPath.remove(url);
    _urlToSize.remove(url);
    _urlToLastAccess.remove(url);
    
    await _saveIndex();
  }

  /// الحصول على حجم التخزين الكلي
  Future<int> getTotalCacheSize() async {
    await _ensureInitialized();
    
    // ✅ للويب: حجم تقريبي
    if (kIsWeb) {
      return _webMemoryCache.length * 1024 * 1024; // تقريبي 1MB لكل عنصر
    }
    
    // للموبايل
    int total = 0;
    for (final size in _urlToSize.values) {
      total += size;
    }
    return total;
  }

  /// مسح كل الميديا المخزنة
  Future<void> clearAllMedia() async {
    await _ensureInitialized();
    
    // ✅ للويب
    if (kIsWeb) {
      _webMemoryCache.clear();
      await _saveWebIndex();
      print('✅ All web media cleared');
      return;
    }
    
    // للموبايل
    for (final filePath in _urlToPath.values) {
      try {
        final file = File(filePath);
        if (await file.exists()) {
          await file.delete();
        }
      } catch (_) {}
    }
    
    _urlToPath.clear();
    _urlToSize.clear();
    _urlToLastAccess.clear();
    
    await _saveIndex();
    print('✅ All offline media cleared');
  }
}

// ================== الكاش الأصلي ==================

class OfflineCache {
  OfflineCache._();
  static final OfflineCache I = OfflineCache._();

  static const _profilesKey = 'offline_profiles_v1';
  static const _threadsKey = 'offline_threads_v1';
  static const _threadPeersKey = 'offline_thread_peers_v1';

  // كاش بالذاكرة لقراءات فورية ومتزامنة
  bool _hydrated = false;
  final Map<String, ProfileMini> _memProfiles = {};
  final Map<String, String> _memThreadPeers = {}; // threadId -> otherUserId
  final List<ThreadMini> _memThreads = [];

  // ---------- تهيئة ----------
  Future<void> hydrate() async {
    if (_hydrated) return;
    
    try {
      final sp = await SharedPreferences.getInstance();

      // Profiles
      try {
        final raw = sp.getString(_profilesKey);
        if (raw != null && raw.isNotEmpty) {
          final Map<String, dynamic> all =
              Map<String, dynamic>.from(jsonDecode(raw) as Map);
          _memProfiles.clear();
          all.forEach((k, v) {
            try {
              _memProfiles[k] =
                  ProfileMini.fromJson(Map<String, dynamic>.from(v as Map));
            } catch (_) {}
          });
        }
      } catch (_) {}

      // Threads
      try {
        final raw = sp.getString(_threadsKey);
        _memThreads.clear();
        if (raw != null && raw.isNotEmpty) {
          final List l = jsonDecode(raw) as List;
          for (final e in l) {
            try {
              _memThreads.add(
                  ThreadMini.fromJson(Map<String, dynamic>.from(e as Map)));
            } catch (_) {}
          }
          _memThreads.sort((a, b) => b.lastTs.compareTo(a.lastTs));
        }
      } catch (_) {}

      // Thread peers
      try {
        final raw = sp.getString(_threadPeersKey);
        _memThreadPeers.clear();
        if (raw != null && raw.isNotEmpty) {
          final Map<String, dynamic> peers =
              Map<String, dynamic>.from(jsonDecode(raw) as Map);
          peers.forEach((k, v) {
            final id = (v ?? '').toString();
            if (id.isNotEmpty) _memThreadPeers[k] = id;
          });
        }
      } catch (_) {}
    } catch (e) {
      print('⚠️ Error hydrating OfflineCache: $e');
    }

    _hydrated = true;
  }

  // ---------- قراءات سريعة (متزامنة) ----------
  /// اسم العرض من الذاكرة (أوفلاين) وإلا fallback.
  String displayName(String userId, {String fallback = ''}) {
    final p = _memProfiles[userId];
    return (p?.name.trim().isNotEmpty ?? false) ? p!.name.trim() : fallback;
  }

  /// رابط الأفاتار من الذاكرة أو null.
  String? avatarUrl(String userId) {
    final p = _memProfiles[userId];
    final u = (p?.avatarUrl ?? '').trim();
    return u.isEmpty ? null : u;
  }

  /// بحث سريع عن userId بالاسم المطابق تمامًا (غير حساس لحالة الأحرف)
  String? findUserIdByExactName(String name) {
    final q = name.trim().toLowerCase();
    if (q.isEmpty) return null;
    for (final p in _memProfiles.values) {
      if (p.name.trim().toLowerCase() == q) return p.id;
    }
    return null;
  }

  // ---------- Profiles (أساسي) ----------
  Future<ProfileMini?> getProfile(String userId) async {
    // جرّب الذاكرة أولًا
    final inMem = _memProfiles[userId];
    if (inMem != null) return inMem;

    // ثم من التخزين
    try {
      final sp = await SharedPreferences.getInstance();
      final raw = sp.getString(_profilesKey);
      if (raw == null || raw.isEmpty) return null;
      
      final Map<String, dynamic> all =
          Map<String, dynamic>.from(jsonDecode(raw) as Map);
      final v = all[userId];
      if (v == null) return null;
      final p = ProfileMini.fromJson(Map<String, dynamic>.from(v as Map));
      // خزّن بالذاكرة
      _memProfiles[userId] = p;
      return p;
    } catch (_) {
      return null;
    }
  }

  Future<void> upsertProfile({
    required String userId,
    required String name,
    String? avatarUrl,
    bool prefetchAvatar = true,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final profile = ProfileMini(
      id: userId,
      name: name.trim().isEmpty ? 'مستخدم' : name.trim(),
      avatarUrl: (avatarUrl ?? '').isEmpty ? null : avatarUrl,
      updatedAt: now,
    );

    // حدّث الذاكرة
    _memProfiles[userId] = profile;

    // اكتب إلى SharedPreferences
    try {
      final sp = await SharedPreferences.getInstance();
      Map<String, dynamic> all = {};
      final raw = sp.getString(_profilesKey);
      if (raw != null && raw.isNotEmpty) {
        try {
          all = Map<String, dynamic>.from(jsonDecode(raw) as Map);
        } catch (_) {}
      }
      all[userId] = profile.toJson();
      await sp.setString(_profilesKey, jsonEncode(all));
    } catch (e) {
      print('⚠️ Error saving profile: $e');
    }

    // Prefetch مع التخزين الكامل للأوفلاين
    final u = (avatarUrl ?? '').trim();
    if (u.isNotEmpty && prefetchAvatar) {
      unawaited(MediaCache.I.prefetchImage(u));
    }
  }

  /// استدعاء مريح لتحديث البروفايل من Map مرن.
  Future<void> rememberProfile(Map<String, dynamic> m,
      {bool prefetchAvatar = true}) async {
    final id = (m['id'] ?? '').toString();
    if (id.isEmpty) return;
    final name = (m['name'] ?? '').toString();
    final avatar = (m['avatar_url'] as String?) ?? (m['avatar'] as String?);
    await upsertProfile(
      userId: id,
      name: name,
      avatarUrl: avatar,
      prefetchAvatar: prefetchAvatar,
    );
  }

  // ---------- Thread Peers (thread_id -> other_user_id) ----------
  Future<void> setThreadPeer({
    required String threadId,
    required String otherUserId,
  }) async {
    if (threadId.isEmpty || otherUserId.isEmpty) return;

    // حدّث الذاكرة
    _memThreadPeers[threadId] = otherUserId;

    // اكتب إلى SharedPreferences
    try {
      final sp = await SharedPreferences.getInstance();
      Map<String, dynamic> peers = {};
      final raw = sp.getString(_threadPeersKey);
      if (raw != null && raw.isNotEmpty) {
        try {
          peers = Map<String, dynamic>.from(jsonDecode(raw) as Map);
        } catch (_) {}
      }
      peers[threadId] = otherUserId;
      await sp.setString(_threadPeersKey, jsonEncode(peers));
    } catch (e) {
      print('⚠️ Error saving thread peer: $e');
    }
  }

  Future<String?> getOtherUserIdForThread(String threadId) async {
    // من الذاكرة أولًا
    final inMem = _memThreadPeers[threadId];
    if (inMem != null && inMem.isNotEmpty) return inMem;

    // من SharedPreferences
    try {
      final sp = await SharedPreferences.getInstance();
      final raw = sp.getString(_threadPeersKey);
      if (raw == null || raw.isEmpty) return null;
      
      final Map<String, dynamic> peers =
          Map<String, dynamic>.from(jsonDecode(raw) as Map);
      final v = (peers[threadId] ?? '').toString();
      if (v.isNotEmpty) {
        _memThreadPeers[threadId] = v; // خزّن بالذاكرة
        return v;
      }
    } catch (_) {}
    return null;
  }

  /// حفظ الهيدر بعد جلب ناجح (اسم/صورة + ربط الخيط بالمستخدم)
  Future<void> rememberThreadHeader({
    required String threadId,
    required String otherUserId,
    required String name,
    String? avatarUrl,
    bool prefetchAvatar = true,
  }) async {
    await upsertProfile(
      userId: otherUserId,
      name: name,
      avatarUrl: avatarUrl,
      prefetchAvatar: prefetchAvatar,
    );
    await setThreadPeer(threadId: threadId, otherUserId: otherUserId);
  }

  Future<ThreadHeader?> getThreadHeader(String threadId) async {
    final userId = await getOtherUserIdForThread(threadId);
    if (userId == null) return null;
    final p = await getProfile(userId);
    if (p == null) {
      return ThreadHeader(userId: userId, name: null, avatarUrl: null);
    }
    return ThreadHeader(userId: userId, name: p.name, avatarUrl: p.avatarUrl);
  }

  // ---------- Threads list ----------
  Future<void> setThreads(List<ThreadMini> list) async {
    // حدّث الذاكرة
    _memThreads
      ..clear()
      ..addAll(list);
    _memThreads.sort((a, b) => b.lastTs.compareTo(a.lastTs));

    // اكتب إلى SharedPreferences
    try {
      final sp = await SharedPreferences.getInstance();
      final arr = list.map((e) => e.toJson()).toList();
      await sp.setString(_threadsKey, jsonEncode(arr));
    } catch (e) {
      print('⚠️ Error saving threads: $e');
    }
  }

  Future<List<ThreadMini>> getThreads() async {
    // إن كان لدينا ذاكرة، أعدها فورًا
    if (_memThreads.isNotEmpty) return List<ThreadMini>.from(_memThreads);

    // وإلا حمّل من SharedPreferences
    try {
      final sp = await SharedPreferences.getInstance();
      final raw = sp.getString(_threadsKey);
      if (raw == null || raw.isEmpty) return const [];
      
      final List l = jsonDecode(raw) as List;
      final out = l
          .map((e) => ThreadMini.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
      out.sort((a, b) => b.lastTs.compareTo(a.lastTs));
      // خزّن بالذاكرة
      _memThreads
        ..clear()
        ..addAll(out);
      return out;
    } catch (_) {
      return const [];
    }
  }

  Future<void> upsertThread(ThreadMini t) async {
    // عدّل الذاكرة
    final idx = _memThreads.indexWhere((e) => e.threadId == t.threadId);
    if (idx >= 0) {
      _memThreads[idx] = t;
    } else {
      _memThreads.add(t);
    }
    _memThreads.sort((a, b) => b.lastTs.compareTo(a.lastTs));

    // اكتب القائمة كلها
    await setThreads(_memThreads);

    // وأيضًا اربط الخيط بالمستخدم (كي يعمل الهيدر أوفلاين دائمًا)
    if (t.otherUserId.isNotEmpty) {
      await setThreadPeer(threadId: t.threadId, otherUserId: t.otherUserId);
    }
  }

  /// استدعاء مريح لتحديث ملخّص خيط واحد.
  Future<void> rememberThread({
    required String threadId,
    required String otherUserId,
    String? lastText,
    DateTime? lastAt,
  }) async {
    final t = ThreadMini(
      threadId: threadId,
      otherUserId: otherUserId,
      lastText: lastText,
      lastTs: (lastAt ?? DateTime.now()).millisecondsSinceEpoch,
    );
    await upsertThread(t);
  }

  // ========================= ✅ دالة getPreferredQuality (تمت الإضافة) =========================
  
  /// ✅ دالة للحصول على الجودة المفضلة المخزنة
  Future<String?> getPreferredQuality() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final quality = prefs.getString('preferred_quality');
      
      if (quality != null) {
        print('🎬 OfflineCache: Retrieved preferred quality: $quality');
      }
      
      return quality;
    } catch (e) {
      print('⚠️ Error getting preferred quality: $e');
      return null;
    }
  }

  // ========================= وظائف نظام التخزين الكامل للميديا =========================
  
  /// تنزيل وتخزين فيديو كامل للأوفلاين
  Future<void> storeVideo(String url) async {
    await MediaStorage.I.storeMedia(url);
  }
  
  /// تنزيل وتخزين صورة كاملة للأوفلاين
  Future<void> storeImage(String url) async {
    await MediaStorage.I.storeMedia(url);
  }
  
  /// الحصول على رابط محلي للفيديو (إذا كان مخزناً) أو الرابط الأصلي
  Future<String> getLocalVideoUrl(String url) async {
    return await MediaStorage.I.getLocalUrl(url);
  }
  
  /// الحصول على رابط محلي للصورة (إذا كانت مخزنة) أو الرابط الأصلي
  Future<String> getLocalImageUrl(String url) async {
    return await MediaStorage.I.getLocalUrl(url);
  }
  
  /// التحقق إذا كان الفيديو مخزناً محلياً
  Future<bool> isVideoCached(String url) async {
    return await MediaStorage.I.isMediaCached(url);
  }
  
  /// التحقق إذا كانت الصورة مخزنة محلياً
  Future<bool> isImageCached(String url) async {
    return await MediaStorage.I.isMediaCached(url);
  }
  
  /// الحصول على حجم التخزين الكلي للميديا
  Future<int> getTotalMediaCacheSize() async {
    return await MediaStorage.I.getTotalCacheSize();
  }
  
  /// مسح كل الميديا المخزنة
  Future<void> clearAllMedia() async {
    await MediaStorage.I.clearAllMedia();
  }
  
  // ========================= ✅ دالة init() المطلوبة =========================
  
  /// ✅ دالة التهيئة المطلوبة من main.dart
  Future<void> init() async {
    print('🚀 Initializing OfflineCache...');
    
    try {
      // تهيئة SharedPreferences وتحميل البيانات
      await hydrate();
      
      // ✅ تهيئة MediaStorage
      if (!kIsWeb) {
        try {
          await MediaStorage.I.getTotalCacheSize(); // اختبار بسيط
        } catch (e) {
          print('⚠️ MediaStorage test: $e');
        }
      }
      
      print('✅ OfflineCache initialized successfully');
    } catch (e) {
      print('❌ Error initializing OfflineCache: $e');
    }
  }
}