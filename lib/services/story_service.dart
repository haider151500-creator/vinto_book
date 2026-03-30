// lib/services/story_service.dart
//
// خدمة إدارة "الستوري" (القصص):
// - إنشاء قصة من Bytes ورفعها إلى Supabase Storage (bucket: posts -> stories/<uid>/<uuid>.jpg)
// - جلب قصص مستخدم، أو خلاصة القصص للمشاهد مع احترام الخصوصية (عام/أصدقاء) + استثناء المنتهية
// - وضع "شوهد" (story_views) ومنع التكرار
// - حساب حالة الحلقة حول الصورة (عام/أصدقاء)
// - حذف القصص المنتهية
// - اشتراك Realtime لتحديث الواجهة فورًا
//
// تتكامل مع PrivacyService عند الحاجة لتوسيع سياسات الرؤية لاحقًا.

import 'dart:typed_data';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:realtime_client/realtime_client.dart' as rt; // أنواع Realtime
import 'package:uuid/uuid.dart';

import 'privacy_service.dart';

final SupabaseClient _sb = Supabase.instance.client;

class Story {
  final String id;
  final String userId;
  final String imageUrl;
  final String? musicUrl;
  final String privacy; // 'public' | 'friends'
  final DateTime createdAt;
  final DateTime expiresAt;

  Story({
    required this.id,
    required this.userId,
    required this.imageUrl,
    required this.privacy,
    required this.createdAt,
    required this.expiresAt,
    this.musicUrl,
  });

  factory Story.fromMap(Map<String, dynamic> m) => Story(
        id: m['id'] as String,
        userId: m['user_id'] as String,
        imageUrl: m['image_url'] as String,
        musicUrl: m['music_url'] as String?,
        privacy: (m['privacy'] ?? 'public').toString(),
        createdAt: DateTime.parse(m['created_at'] as String).toLocal(),
        expiresAt: DateTime.parse(m['expires_at'] as String).toLocal(),
      );

  Map<String, dynamic> toMap() => {
        'id': id,
        'user_id': userId,
        'image_url': imageUrl,
        'music_url': musicUrl,
        'privacy': privacy,
        'created_at': createdAt.toUtc().toIso8601String(),
        'expires_at': expiresAt.toUtc().toIso8601String(),
      };
}

class StoryService {
  static const String _bucket = 'posts'; // متوافق مع PostsProvider
  final PrivacyService _privacy;

  StoryService({PrivacyService? privacy}) : _privacy = privacy ?? PrivacyService();

  String _bust(String url) => '$url?v=${DateTime.now().microsecondsSinceEpoch}';

  // ============ إنشاء قصة ============
  Future<Story> addStoryFromBytes(
    Uint8List bytes, {
    String? musicUrl,
    String privacy = 'public', // 'public' | 'friends'
    Duration ttl = const Duration(hours: 24),
  }) async {
    final uid = _sb.auth.currentUser?.id;
    if (uid == null) {
      throw Exception('لم يتم تسجيل الدخول.');
    }

    // ارفع إلى التخزين: posts/stories/<uid>/<uuid>.jpg
    final storage = _sb.storage.from(_bucket);
    final path = 'stories/$uid/${const Uuid().v4()}.jpg';

    await storage.uploadBinary(
      path,
      bytes,
      fileOptions: const FileOptions(contentType: 'image/jpeg', upsert: false),
    );

    final url = _bust(storage.getPublicUrl(path));
    final now = DateTime.now().toUtc();
    final expires = now.add(ttl);

    final inserted = await _sb
        .from('stories')
        .insert({
          'user_id': uid,
          'image_url': url,
          'music_url': musicUrl,
          'privacy': privacy,
          'created_at': now.toIso8601String(),
          'expires_at': expires.toIso8601String(),
        })
        .select('id, user_id, image_url, music_url, privacy, created_at, expires_at')
        .single() as Map<String, dynamic>;

    return Story.fromMap(Map<String, dynamic>.from(inserted));
  }

  // ============ جلب قصص مستخدم ============
  Future<List<Story>> fetchUserStories(
    String userId, {
    bool includeExpired = false,
  }) async {
    PostgrestFilterBuilder q = _sb
        .from('stories')
        .select('id, user_id, image_url, music_url, privacy, created_at, expires_at')
        .eq('user_id', userId);

    if (!includeExpired) {
      q = q.gt('expires_at', DateTime.now().toUtc().toIso8601String());
    }

    final rows = await q.order('created_at', ascending: false);
    return (rows as List)
        .map((e) => Story.fromMap(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  // ============ حساب أصدقاء المشاهد ============
  Future<Set<String>> _friendIdsOf(String viewerId) async {
    final rows = await _sb
        .from('friends')
        .select('user_a, user_b')
        .or('user_a.eq.$viewerId,user_b.eq.$viewerId');

    final friends = <String>{};
    for (final r in (rows as List)) {
      final a = r['user_a']?.toString();
      final b = r['user_b']?.toString();
      if (a == viewerId && b != null) friends.add(b);
      if (b == viewerId && a != null) friends.add(a);
    }
    return friends;
  }

  // ============ خلاصة القصص للمشاهد ============
  Future<Map<String, List<Story>>> feedForViewer(String viewerId) async {
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final friends = await _friendIdsOf(viewerId);

    final rows = await _sb
        .from('stories')
        .select('id, user_id, image_url, music_url, privacy, created_at, expires_at')
        .gt('expires_at', nowIso)
        .order('created_at', ascending: false);

    final list = (rows as List)
        .map((e) => Story.fromMap(Map<String, dynamic>.from(e as Map)))
        .toList();

    final out = <String, List<Story>>{};
    for (final s in list) {
      final isMine = s.userId == viewerId;
      final isPublic = s.privacy.toLowerCase() != 'friends';
      final isFriend = friends.contains(s.userId);

      if (isMine || isPublic || isFriend) {
        out.putIfAbsent(s.userId, () => []).add(s);
      }
    }
    return out;
  }

  // ============ حالة الحلقة حول الصورة ============
  Future<(bool hasPublic, bool hasFriendsOnly)> storyRingFlags(String userId) async {
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final rows = await _sb
        .from('stories')
        .select('privacy, expires_at')
        .eq('user_id', userId)
        .gt('expires_at', nowIso)
        .order('created_at', ascending: false);

    bool hasPublic = false;
    bool hasFriends = false;

    for (final r in (rows as List)) {
      final pr = (r['privacy'] ?? 'public').toString().toLowerCase();
      if (pr == 'friends' || pr == 'friends_only') {
        hasFriends = true;
      } else {
        hasPublic = true;
      }
    }
    return (hasPublic, !hasPublic && hasFriends);
  }

  // ============ وضع "شوهد" ============
  Future<void> markSeen(String storyId, {String? viewerId}) async {
    final uid = viewerId ?? _sb.auth.currentUser?.id;
    if (uid == null) return;
    try {
      final existing = await _sb
          .from('story_views')
          .select('story_id')
          .eq('story_id', storyId)
          .eq('viewer_id', uid)
          .maybeSingle();

      if (existing == null) {
        await _sb.from('story_views').insert({
          'story_id': storyId,
          'viewer_id': uid,
          'viewed_at': DateTime.now().toUtc().toIso8601String(),
        });
      }
    } catch (_) {
      // غير حرج
    }
  }

  // ============ حذف قصة ============
  Future<void> deleteStory(String storyId) async {
    await _sb.from('stories').delete().eq('id', storyId);
  }

  // ============ تنظيف القصص المنتهية ============
  Future<int> deleteExpiredStories() async {
    try {
      final nowIso = DateTime.now().toUtc().toIso8601String();
      final res = await _sb
          .from('stories')
          .delete()
          .lt('expires_at', nowIso)
          .select('id');
      return (res as List).length;
    } catch (_) {
      return 0;
    }
  }

  // ============ Realtime لمستخدم معيّن ============
  // يستدعي onEvent عند INSERT/UPDATE/DELETE على stories للمستخدم المحدد
  RealtimeChannel watchUserStories({
    required String userId,
    required void Function(rt.PostgresChangePayload payload) onEvent,
  }) {
    final ch = _sb.channel('stories_user_$userId');
    ch
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'stories',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'user_id',
            value: userId,
          ),
          callback: onEvent,
        )
        .subscribe();
    return ch;
  }
}
