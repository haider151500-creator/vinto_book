import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// شريط قصص أفقي:
/// - يجلب قصص المستخدمين غير المنتهية (expires_at > now())
/// - يظهر خاتم/إطار أخضر حول الصورة للدلالة على "قصة فعّالة"
/// - النقر يفتح StoryViewer مع تمرير userId + userName
class StoriesBar extends StatefulWidget {
  const StoriesBar({super.key});

  @override
  State<StoriesBar> createState() => _StoriesBarState();
}

class _StoriesBarState extends State<StoriesBar> {
  final _sb = Supabase.instance.client;
  bool _loading = false;
  String? _error;

  // عنصر واحد لكل مستخدم يملك قصة فعّالة
  // [{ user_id, name, avatar_url, latest_created_at }]
  List<Map<String, dynamic>> _usersWithStory = [];

  @override
  void initState() {
    super.initState();
    _fetch();
  }

  Future<void> _fetch() async {
    setState(() {
      _loading = true;
      _error = null;
    });

    try {
  // نجلب القصص غير المنتهية مرتبة تنازليًا (الأحدث أولاً)
  final rows = await _sb
      .from('stories')
      .select('user_id, media_url, created_at, expires_at, profiles!stories_user_id_fkey(id, name, avatar_url)')
      .gt('expires_at', DateTime.now().toIso8601String())
      .order('created_at', ascending: false);

  final list = List<Map<String, dynamic>>.from(rows as List);

  // نُبقِي سجلًا واحدًا لكل user_id (الأحدث)
  final seen = <String>{};
  final users = <Map<String, dynamic>>[];
  for (final r in list) {
        final prof = Map<String, dynamic>.from(r['profiles']);
        final uid = prof['id'] as String;
        if (seen.contains(uid)) continue;
        seen.add(uid);
        users.add({
          'user_id': uid,
          'name': (prof['name'] as String?)?.trim().isNotEmpty == true ? prof['name'] : 'مستخدم',
          'avatar_url': prof['avatar_url'] as String?,
          'latest_created_at': r['created_at'] as String,
        });
      }

      setState(() => _usersWithStory = users);
    } on PostgrestException catch (e) {
  final msg = (e.message ?? '').toLowerCase();
  final noRel = (e.code == 'PGRST200') || msg.contains('could not find a relationship');
  if (!noRel) {
    setState(() => _error = e.message);
  } else {
    try {
      final rows = await _sb
          .from('stories')
          .select('user_id, media_url, created_at, expires_at')
          .gt('expires_at', DateTime.now().toIso8601String())
          .order('created_at', ascending: false);

      final stories = List<Map<String, dynamic>>.from(rows as List);
      final userIds = stories.map((m) => m['user_id']).whereType<String>().toSet().toList();

      Map<String, Map<String, dynamic>> profById = {};
      if (userIds.isNotEmpty) {
        final profs = await _sb
            .from('profiles')
            .select('id, name, avatar_url')
            .filter('id', 'in', '(${userIds.join(",")})');
        for (final p in (profs as List)) {
          final mp = Map<String, dynamic>.from(p as Map);
          final id = (mp['id'] as String?) ?? '';
          if (id.isNotEmpty) profById[id] = mp;
        }
      }

      final list = stories.map((s) {
        final uid = s['user_id'] as String?;
        final prof = (uid != null) ? profById[uid] : null;
        return {
          'user_id': uid,
          'media_url': s['media_url'],
          'created_at': s['created_at'],
          'expires_at': s['expires_at'],
          'profiles': prof,
        };
      }).toList();

      final seen = <String>{};
      final users = <Map<String, dynamic>>[];
      for (final r in list) {
        final uid = r['user_id'] as String?;
        if (uid == null || seen.contains(uid)) continue;
        seen.add(uid);
        final prof = Map<String, dynamic>.from((r['profiles'] as Map?) ?? {});
        users.add({
          'user_id': uid,
          'name': (prof['name'] as String?)?.trim().isNotEmpty == true ? prof['name'] : 'مستخدم',
          'avatar_url': prof['avatar_url'] as String?,
          'latest_created_at': r['created_at'] as String,
        });
      }

      setState(() => _usersWithStory = users);
    } catch (err) {
      setState(() => _error = err.toString());
    }
  }
} catch (e) {
  setState(() => _error = e.toString());
} finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _openUserStories(Map<String, dynamic> item) {
    Navigator.of(context).pushNamed('/story_viewer', arguments: {
      'userId': item['user_id'],
      'userName': item['name'],
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return SizedBox(
        height: 90,
        child: ListView.separated(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          scrollDirection: Axis.horizontal,
          itemBuilder: (_, __) => Container(
            width: 62,
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surfaceVariant,
              borderRadius: BorderRadius.circular(16),
            ),
          ),
          separatorBuilder: (_, __) => const SizedBox(width: 12),
          itemCount: 6,
        ),
      );
    }

    if (_error != null) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Text('خطأ في تحميل القصص: $_error'),
      );
    }

    if (_usersWithStory.isEmpty) {
      // إن لم توجد قصص، نُظهر مساحة صغيرة بدون شيء
      return const SizedBox.shrink();
    }

    return SizedBox(
      height: 102,
      child: RefreshIndicator(
        onRefresh: _fetch,
        child: ListView.separated(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          scrollDirection: Axis.horizontal,
          itemBuilder: (_, i) {
            final it = _usersWithStory[i];
            final name = it['name'] as String;
            final avatar = it['avatar_url'] as String?;
            final createdAt = DateTime.tryParse(it['latest_created_at'] as String) ?? DateTime.now();
            final isFresh = DateTime.now().difference(createdAt) < const Duration(hours: 24);

            return InkWell(
              onTap: () => _openUserStories(it),
              borderRadius: BorderRadius.circular(16),
              child: Column(
                children: [
                  // إطار أخضر نحيف فقط حول الحواف عند وجود قصة جديدة
                  Container(
                    padding: const EdgeInsets.all(3), // سماكة الإطار
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: isFresh ? Colors.green : Colors.transparent,
                        width: 3,
                      ),
                    ),
                    child: CircleAvatar(
                      radius: 30,
                      backgroundImage: (avatar != null && avatar.isNotEmpty) ? NetworkImage(avatar) : null,
                      child: (avatar == null || avatar.isEmpty)
                          ? const Icon(Icons.person, size: 30)
                          : null,
                    ),
                  ),
                  const SizedBox(height: 6),
                  SizedBox(
                    width: 70,
                    child: Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                ],
              ),
            );
          },
          separatorBuilder: (_, __) => const SizedBox(width: 12),
          itemCount: _usersWithStory.length,
        ),
      ),
    );
  }
}
