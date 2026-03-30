// lib/screens/friends/friends_list_screen.dart
//
// MODIFIED: يعرض عدد "الأصدقاء المشتركين" تحت الاسم بدل المعرّف.
// يدمج VoiceAssistant + اقتراحات "قد تعرفهم" (أصدقاء الأصدقاء) + اقتراح صفحات + اقتراح مجموعات.
// الأوامر الصوتية (كما هي):
//   - "أضف صديق {الاسم}"       → onAddFriendByName
//   - "احذف صداقة {الاسم}"      → onRemoveFriendByName
//   - "احظر {الاسم}"            → onBlockByName   (اختياري)
//   - "ألغِ حظر {الاسم}"        → onUnblockByName (اختياري)
//   - "افتح حساب {الاسم}"       → onOpenProfileByName
//   - "ابحث عن {الاسم}"         → onSearch
//
// يعتمد على:
//   - friends(user_a, user_b, created_at)
//   - profiles(id, name, avatar_url)
//   - (اختياري) pages(id, name, avatar_url, followers_count)
//   - (اختياري) page_follows(user_id, page_id)
//   - (اختياري) groups(id, name, avatar_url, members_count)
//   - (اختياري) group_members(user_id, group_id)

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../profile_screen.dart';
import '../../services/voice_assistant.dart';

class FriendsListScreen extends StatefulWidget {
  const FriendsListScreen({super.key});

  @override
  State<FriendsListScreen> createState() => _FriendsListScreenState();
}

class _FriendsListScreenState extends State<FriendsListScreen> {
  final _sb = Supabase.instance.client;

  bool _loading = true;
  String? _error;

  // أصدقائي الحاليون
  List<_FriendItem> _items = [];

  // اقتراحات
  bool _loadingSuggestions = false;
  List<_FriendSuggestion> _suggestedFoF = []; // أصدقاء الأصدقاء
  List<_PageItem> _suggestedPages = [];
  List<_GroupItem> _suggestedGroups = [];

  String? get _uid => _sb.auth.currentUser?.id;

  @override
  void initState() {
    super.initState();
    _wireVoiceAssistant();
    _load();
  }

  void _wireVoiceAssistant() {
    VoiceAssistant.I.updateContext(
      onAddFriendByName: (name) async {
        final ok = await _addFriendByName(name);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(ok ? 'أُضيف $name إلى أصدقائك' : 'تعذّر إضافة $name')),
          );
        }
      },
      onRemoveFriendByName: (name) async {
        final ok = await _removeFriendByName(name);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(ok ? 'أُزيلت صداقة $name' : 'تعذّر إزالة صداقة $name')),
          );
        }
      },
      onBlockByName: (name) async {
        final ok = await _blockByName(name);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(ok ? 'تم حظر $name' : 'تعذّر حظر $name')),
          );
        }
      },
      onUnblockByName: (name) async {
        final ok = await _unblockByName(name);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(ok ? 'أُلغي حظر $name' : 'تعذّر إلغاء حظر $name')),
          );
        }
      },
      onOpenProfileByName: (name) async {
        final id = await _findUserIdByName(name);
        if (id != null && mounted) _openProfile(id);
      },
      onSearch: (q) async {
        final id = await _findUserIdByName(q);
        if (id != null && mounted) _openProfile(id);
      },
    );
  }

  Future<void> _load() async {
    final uid = _uid;
    if (uid == null) return;
    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      // 1) اجلب علاقات الأصدقاء حيث أنا طرف
      final pairs = await _sb
          .from('friends')
          .select('user_a,user_b,created_at')
          .or('user_a.eq.$uid,user_b.eq.$uid')
          .order('created_at', ascending: false);

      final list = (pairs as List).cast<Map<String, dynamic>>();
      final friendIds = <String>[];
      for (final p in list) {
        final a = p['user_a'] as String?;
        final b = p['user_b'] as String?;
        if (a == null || b == null) continue;
        final other = (a == uid) ? b : a;
        if (other != null) friendIds.add(other);
      }

      // 2) معلومات بروفايل الأصدقاء
      Map<String, Map<String, dynamic>> profs = {};
      if (friendIds.isNotEmpty) {
        final quoted = friendIds.map((e) => '"$e"').join(',');
        final rows = await _sb
            .from('profiles')
            .select('id, name, avatar_url')
            .filter('id', 'in', '($quoted)');
        for (final r in (rows as List)) {
          final m = (r as Map).cast<String, dynamic>();
          profs[m['id'] as String] = m;
        }
      }

      // 3) احسب عدد الأصدقاء المشتركين لكل صديق
      final myFriendsSet = friendIds.toSet();
      final mutualCounts = <String, int>{ for (final id in friendIds) id: 0 };

      if (friendIds.isNotEmpty) {
        final quotedF = friendIds.map((e) => '"$e"').join(',');
        final fofRows = await _sb
            .from('friends')
            .select('user_a,user_b')
            .or('user_a.in.($quotedF),user_b.in.($quotedF)');

        for (final r in (fofRows as List)) {
          final a = (r['user_a'] ?? '').toString();
          final b = (r['user_b'] ?? '').toString();

          // إذا كان A من أصدقائي، فصديقه B يُحتسب مشتركًا مع A إن كان B أيضًا صديقي
          if (myFriendsSet.contains(a) && myFriendsSet.contains(b)) {
            // B صديق لي ولـ A → mutual لـ A
            mutualCounts[a] = (mutualCounts[a] ?? 0) + 1;
            // A صديق لي ولـ B → mutual لـ B
            mutualCounts[b] = (mutualCounts[b] ?? 0) + 1;
          }
        }
      }

      // 4) ابنِ العناصر
      _items = friendIds.map((fid) {
        final p = profs[fid];
        return _FriendItem(
          id: fid,
          name: (p?['name'] as String?)?.trim().isNotEmpty == true
              ? p!['name'] as String
              : 'مستخدم',
          avatarUrl: p?['avatar_url'] as String?,
          mutualCount: mutualCounts[fid] ?? 0,
        );
      }).toList();

      // 5) الاقتراحات
      _loadSuggestions(friendIds: friendIds);
    } catch (e) {
      _error = e.toString();
      _loading = false;
      if (mounted) setState(() {});
      return;
    }

    if (mounted) setState(() => _loading = false);
  }

  Future<void> _loadSuggestions({required List<String> friendIds}) async {
    final uid = _uid;
    if (uid == null) return;

    setState(() {
      _loadingSuggestions = true;
      _suggestedFoF = [];
      _suggestedPages = [];
      _suggestedGroups = [];
    });

    // -------- اقتراح "قد تعرفهم" (أصدقاء الأصدقاء) --------
    try {
      final meAndMyFriends = <String>{uid, ...friendIds};
      final mutualsCount = <String, int>{};

      if (friendIds.isNotEmpty) {
        final quoted = friendIds.map((e) => '"$e"').join(',');
        final fofPairs = await _sb
            .from('friends')
            .select('user_a,user_b')
            .or('user_a.in.($quoted),user_b.in.($quoted)');

        for (final r in (fofPairs as List)) {
          final a = r['user_a']?.toString();
          final b = r['user_b']?.toString();
          if (a == null || b == null) continue;

          void bump(String? f, String? other) {
            if (f == null || other == null) return;
            if (meAndMyFriends.contains(other)) return;
            mutualsCount[other] = (mutualsCount[other] ?? 0) + 1;
          }

          if (friendIds.contains(a)) bump(a, b);
          if (friendIds.contains(b)) bump(b, a);
        }

        if (mutualsCount.isNotEmpty) {
          final candidates = mutualsCount.keys.toList();
          final quotedC = candidates.map((e) => '"$e"').join(',');
          final rows = await _sb
              .from('profiles')
              .select('id,name,avatar_url')
              .filter('id', 'in', '($quotedC)');

          final profiles = <String, Map<String, dynamic>>{};
          for (final r in (rows as List)) {
            final m = (r as Map).cast<String, dynamic>();
            profiles[m['id'] as String] = m;
          }

          final items = <_FriendSuggestion>[];
          for (final id in candidates) {
            final p = profiles[id];
            if (p == null) continue;
            items.add(_FriendSuggestion(
              id: id,
              name: (p['name'] as String?)?.trim().isNotEmpty == true ? p['name'] as String : 'مستخدم',
              avatarUrl: p['avatar_url'] as String?,
              mutualCount: mutualsCount[id] ?? 0,
            ));
          }

          items.sort((a, b) => (b.mutualCount).compareTo(a.mutualCount));
          _suggestedFoF = items.take(20).toList();
        }
      }
    } catch (_) {
      // تجاهل أخطاء الاقتراحات حتى لا تعطل الشاشة
    }

    // -------- اقتراح صفحات --------
    try {
      final myFollows = <String>{};
      try {
        final rows = await _sb
            .from('page_follows')
            .select('page_id')
            .eq('user_id', uid);
        for (final r in (rows as List)) {
          final pid = r['page_id']?.toString();
          if (pid != null && pid.isNotEmpty) myFollows.add(pid);
        }
      } catch (_) {}

      final pages = await _sb
          .from('pages')
          .select('id,name,avatar_url,followers_count')
          .order('followers_count', ascending: false)
          .limit(30);

      final list = <_PageItem>[];
      for (final r in (pages as List)) {
        final id = r['id']?.toString() ?? '';
        if (id.isEmpty || myFollows.contains(id)) continue;
        list.add(_PageItem(
          id: id,
          name: (r['name'] as String?)?.trim().isNotEmpty == true ? r['name'] as String : 'صفحة',
          avatarUrl: r['avatar_url'] as String?,
          followersCount: (r['followers_count'] ?? 0) as int,
        ));
      }
      _suggestedPages = list.take(12).toList();
    } catch (_) {
      // تجاهل لو الجدول غير موجود
    }

    // -------- اقتراح مجموعات --------
    try {
      final myGroups = <String>{};
      try {
        final rows = await _sb
            .from('group_members')
            .select('group_id')
            .eq('user_id', uid);
        for (final r in (rows as List)) {
          final gid = r['group_id']?.toString();
          if (gid != null && gid.isNotEmpty) myGroups.add(gid);
        }
      } catch (_) {}

      final groups = await _sb
          .from('groups')
          .select('id,name,avatar_url,members_count')
          .order('members_count', ascending: false)
          .limit(30);

      final list = <_GroupItem>[];
      for (final r in (groups as List)) {
        final id = r['id']?.toString() ?? '';
        if (id.isEmpty || myGroups.contains(id)) continue;
        list.add(_GroupItem(
          id: id,
          name: (r['name'] as String?)?.trim().isNotEmpty == true ? r['name'] as String : 'مجموعة',
          avatarUrl: r['avatar_url'] as String?,
          membersCount: (r['members_count'] ?? 0) as int,
        ));
      }
      _suggestedGroups = list.take(12).toList();
    } catch (_) {
      // تجاهل لو الجدول غير موجود
    }

    if (mounted) setState(() => _loadingSuggestions = false);
  }

  // ===== Helpers (Voice + UI) =====

  Future<String?> _findUserIdByName(String name) async {
    final n = name.trim();
    if (n.isEmpty) return null;

    final rows = await _sb
        .from('profiles')
        .select('id,name')
        .ilike('name', '%$n%')
        .limit(1);

    if (rows is List && rows.isNotEmpty) {
      final id = (rows.first['id'] ?? '').toString();
      return id.isEmpty ? null : id;
    }
    return null;
  }

  Future<bool> _addFriendPair(String otherId) async {
    final uid = _uid;
    if (uid == null || otherId.isEmpty || otherId == uid) return false;

    final exists = await _sb
        .from('friends')
        .select('user_a,user_b')
        .or('(user_a.eq.$uid.and(user_b.eq.$otherId)),(user_b.eq.$uid.and(user_a.eq.$otherId))')
        .limit(1);

    if (exists is List && exists.isNotEmpty) return true;

    final nowIso = DateTime.now().toUtc().toIso8601String();
    await _sb.from('friends').insert({
      'user_a': uid,
      'user_b': otherId,
      'created_at': nowIso,
    });
    return true;
  }

  Future<bool> _removeFriendPair(String otherId) async {
    final uid = _uid;
    if (uid == null || otherId.isEmpty || otherId == uid) return false;

    await _sb
        .from('friends')
        .delete()
        .or('(user_a.eq.$uid.and(user_b.eq.$otherId)),(user_b.eq.$uid.and(user_a.eq.$otherId))');

    return true;
  }

  Future<bool> _addFriendByName(String name) async {
    try {
      final id = await _findUserIdByName(name);
      if (id == null) return false;
      final ok = await _addFriendPair(id);
      if (ok) await _load();
      return ok;
    } catch (_) {
      return false;
    }
  }

  Future<bool> _removeFriendByName(String name) async {
    try {
      final id = await _findUserIdByName(name);
      if (id == null) return false;
      final ok = await _removeFriendPair(id);
      if (ok) await _load();
      return ok;
    } catch (_) {
      return false;
    }
  }

  // ===== حظر/إلغاء حظر (اختياري — نحاول جداول/RPC شائعة) =====
  Future<bool> _blockByName(String name) async {
    try {
      final id = await _findUserIdByName(name);
      if (id == null) return false;
      final uid = _uid;
      if (uid == null || id == uid) return false;

      try {
        await _sb.from('blocks').insert({'blocker_id': uid, 'blocked_id': id});
        await _removeFriendPair(id);
        await _load();
        return true;
      } catch (_) {}

      try {
        await _sb.from('blocked_users').insert({'user_id': uid, 'blocked_user_id': id});
        await _removeFriendPair(id);
        await _load();
        return true;
      } catch (_) {}

      try {
        await _sb.rpc('block_user', params: {'other': id});
        await _removeFriendPair(id);
        await _load();
        return true;
      } catch (_) {}

      return false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> _unblockByName(String name) async {
    try {
      final id = await _findUserIdByName(name);
      if (id == null) return false;
      final uid = _uid;
      if (uid == null || id == uid) return false;

      try {
        await _sb.from('blocks').delete().match({'blocker_id': uid, 'blocked_id': id});
        return true;
      } catch (_) {}

      try {
        await _sb.from('blocked_users').delete().match({'user_id': uid, 'blocked_user_id': id});
        return true;
      } catch (_) {}

      try {
        await _sb.rpc('unblock_user', params: {'other': id});
        return true;
      } catch (_) {}

      return false;
    } catch (_) {
      return false;
    }
  }

  // ===== صفحات ومجموعات: متابعة/انضمام (اختياري) =====

  Future<void> _followPage(String pageId) async {
    final uid = _uid;
    if (uid == null || pageId.isEmpty) return;
    try {
      await _sb.from('page_follows').insert({'user_id': uid, 'page_id': pageId});
      if (mounted) {
        setState(() => _suggestedPages.removeWhere((e) => e.id == pageId));
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تمت المتابعة')));
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذّرت المتابعة: $e')));
    }
  }

  Future<void> _joinGroup(String groupId) async {
    final uid = _uid;
    if (uid == null || groupId.isEmpty) return;
    try {
      await _sb.from('group_members').insert({'user_id': uid, 'group_id': groupId});
      if (mounted) {
        setState(() => _suggestedGroups.removeWhere((e) => e.id == groupId));
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم الانضمام')));
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذّر الانضمام: $e')));
    }
  }

  void _openProfile(String userId) {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => ProfileScreen(profileUserId: userId)),
    );
  }

  // ===== واجهة المستخدم =====

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(title: const Text('الأصدقاء')),
        body: RefreshIndicator(
          onRefresh: _load,
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              // الأصدقاء الحاليون
              if (_loading)
                const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator()))
              else if (_error != null)
                Center(child: Text('خطأ: $_error'))
              else if (_items.isEmpty)
                const Center(child: Padding(padding: EdgeInsets.all(12), child: Text('لا يوجد أصدقاء بعد')))
              else
                ..._items.map((it) => Card(
                      child: ListTile(
                        leading: CircleAvatar(
                          backgroundImage: (it.avatarUrl?.isNotEmpty ?? false) ? NetworkImage(it.avatarUrl!) : null,
                          child: (it.avatarUrl?.isEmpty ?? true) ? const Icon(Icons.person) : null,
                        ),
                        title: Text(it.name),
                        subtitle: Text('${it.mutualCount} صديق مشترك', style: Theme.of(context).textTheme.bodySmall),
                        trailing: PopupMenuButton<String>(
                          onSelected: (v) async {
                            if (v == 'open') {
                              _openProfile(it.id);
                            } else if (v == 'remove') {
                              await _removeFriendPair(it.id);
                              if (mounted) await _load();
                            } else if (v == 'block') {
                              await _blockByName(it.name);
                            }
                          },
                          itemBuilder: (ctx) => const [
                            PopupMenuItem(value: 'open', child: Text('فتح الحساب')),
                            PopupMenuItem(value: 'remove', child: Text('إزالة الصداقة')),
                            PopupMenuItem(value: 'block', child: Text('حظر')),
                          ],
                        ),
                        onTap: () => _openProfile(it.id),
                      ),
                    )),

              const SizedBox(height: 16),

              // اقتراحات — قد تعرفهم (أصدقاء الأصدقاء)
              if (_loadingSuggestions && _suggestedFoF.isEmpty && _suggestedPages.isEmpty && _suggestedGroups.isEmpty)
                const Center(child: CircularProgressIndicator())
              else ...[
                if (_suggestedFoF.isNotEmpty) ...[
                  Text('قد تعرفهم', style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 8),
                  _horizontalPeople(
                    context: context,
                    people: _suggestedFoF,
                    onAdd: (id) async {
                      final ok = await _addFriendPair(id);
                      if (ok && mounted) {
                        setState(() => _suggestedFoF.removeWhere((e) => e.id == id));
                        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تمت الإضافة')));
                        await _load(); // لتحديث قائمة الأصدقاء
                      }
                    },
                    onOpen: _openProfile,
                  ),
                  const SizedBox(height: 16),
                ],

                // اقتراح صفحات
                if (_suggestedPages.isNotEmpty) ...[
                  Text('صفحات مقترحة', style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 8),
                  _horizontalPages(
                    context: context,
                    pages: _suggestedPages,
                    onFollow: _followPage,
                  ),
                  const SizedBox(height: 16),
                ],

                // اقتراح مجموعات
                if (_suggestedGroups.isNotEmpty) ...[
                  Text('مجموعات مقترحة', style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 8),
                  _horizontalGroups(
                    context: context,
                    groups: _suggestedGroups,
                    onJoin: _joinGroup,
                  ),
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }

  // ===== Widgets صغرى للأقسام الأفقية =====

  Widget _horizontalPeople({
    required BuildContext context,
    required List<_FriendSuggestion> people,
    required Future<void> Function(String id) onAdd,
    required void Function(String id) onOpen,
  }) {
    return SizedBox(
      height: 120,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: people.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (_, i) {
          final p = people[i];
          return Container(
            width: 220,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Theme.of(context).dividerColor),
            ),
            child: Row(
              children: [
                CircleAvatar(
                  radius: 26,
                  backgroundImage: (p.avatarUrl?.isNotEmpty ?? false) ? NetworkImage(p.avatarUrl!) : null,
                  child: (p.avatarUrl?.isEmpty ?? true) ? const Icon(Icons.person) : null,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: InkWell(
                    onTap: () => onOpen(p.id),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
                        const SizedBox(height: 4),
                        Text('${p.mutualCount} صديق مشترك', style: Theme.of(context).textTheme.bodySmall),
                        const Spacer(),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: ElevatedButton(
                            onPressed: () => onAdd(p.id),
                            child: const Text('إضافة'),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _horizontalPages({
    required BuildContext context,
    required List<_PageItem> pages,
    required Future<void> Function(String id) onFollow,
  }) {
    return SizedBox(
      height: 112,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: pages.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (_, i) {
          final p = pages[i];
          return Container(
            width: 220,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Theme.of(context).dividerColor),
            ),
            child: Row(
              children: [
                CircleAvatar(
                  radius: 24,
                  backgroundImage: (p.avatarUrl?.isNotEmpty ?? false) ? NetworkImage(p.avatarUrl!) : null,
                  child: (p.avatarUrl?.isEmpty ?? true) ? const Icon(Icons.pages) : null,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
                      const SizedBox(height: 4),
                      Text('${p.followersCount} متابع', style: Theme.of(context).textTheme.bodySmall),
                      const Spacer(),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: OutlinedButton(
                          onPressed: () => onFollow(p.id),
                          child: const Text('متابعة'),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _horizontalGroups({
    required BuildContext context,
    required List<_GroupItem> groups,
    required Future<void> Function(String id) onJoin,
  }) {
    return SizedBox(
      height: 112,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: groups.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (_, i) {
          final g = groups[i];
          return Container(
            width: 220,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Theme.of(context).dividerColor),
            ),
            child: Row(
              children: [
                CircleAvatar(
                  radius: 24,
                  backgroundImage: (g.avatarUrl?.isNotEmpty ?? false) ? NetworkImage(g.avatarUrl!) : null,
                  child: (g.avatarUrl?.isEmpty ?? true) ? const Icon(Icons.groups) : null,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(g.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
                      const SizedBox(height: 4),
                      Text('${g.membersCount} عضو', style: Theme.of(context).textTheme.bodySmall),
                      const Spacer(),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: OutlinedButton(
                          onPressed: () => onJoin(g.id),
                          child: const Text('انضمام'),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _FriendItem {
  final String id;
  final String name;
  final String? avatarUrl;
  final int mutualCount;
  _FriendItem({
    required this.id,
    required this.name,
    this.avatarUrl,
    required this.mutualCount,
  });
}

class _FriendSuggestion {
  final String id;
  final String name;
  final String? avatarUrl;
  final int mutualCount;
  _FriendSuggestion({
    required this.id,
    required this.name,
    required this.avatarUrl,
    required this.mutualCount,
  });
}

class _PageItem {
  final String id;
  final String name;
  final String? avatarUrl;
  final int followersCount;
  _PageItem({
    required this.id,
    required this.name,
    required this.avatarUrl,
    required this.followersCount,
  });
}

class _GroupItem {
  final String id;
  final String name;
  final String? avatarUrl;
  final int membersCount;
  _GroupItem({
    required this.id,
    required this.name,
    required this.avatarUrl,
    required this.membersCount,
  });
}
