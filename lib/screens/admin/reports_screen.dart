import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../screens/profile_screen.dart';

class ReportsScreen extends StatefulWidget {
  const ReportsScreen({super.key});

  @override
  State<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends State<ReportsScreen> {
  final _sb = Supabase.instance.client;
  bool _loading = true;
  String? _error;

  List<Map<String, dynamic>> _rows = [];
  Map<String, Map<String, dynamic>> _profiles = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    try {
      final rs = await _sb
          .from('reports')
          .select('id, reporter_id, reported_id, reason, details, status, created_at, resolved_at')
          .order('created_at', ascending: false);

      final list = (rs as List).cast<Map<String, dynamic>>();
      _rows = list;

      // اجلب ملفات المبلِّغ والمبلّغ عنه
      final ids = <String>{};
      for (final r in _rows) {
        ids.add(r['reporter_id'] as String);
        ids.add(r['reported_id'] as String);
      }
      if (ids.isNotEmpty) {
        final quoted = ids.map((e) => '"$e"').join(',');
        final ps = await _sb
            .from('profiles')
            .select('id,name,avatar_url')
            .filter('id', 'in', '($quoted)');
        _profiles = {
          for (final p in (ps as List))
            (p['id'] as String): (p as Map<String, dynamic>)
        };
      }
    } catch (e) {
      _error = e.toString();
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _markResolved(String id) async {
    try {
      await _sb.from('reports').update({
        'status': 'resolved',
        'resolved_at': DateTime.now().toIso8601String(),
      }).eq('id', id);
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('تم وسم البلاغ كمُعالَج')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذّر التحديث: $e')),
        );
      }
    }
  }

  Future<void> _block(String userId) async {
    final me = _sb.auth.currentUser?.id;
    if (me == null) return;
    try {
      await _sb.from('blocks').insert({'blocker_id': me, 'blocked_id': userId});
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('تم الحظر')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذّر الحظر: $e')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('لوحة البلاغات'),
          actions: [
            IconButton(
              onPressed: _load,
              icon: const Icon(Icons.refresh),
              tooltip: 'تحديث',
            ),
          ],
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : _error != null
                ? Center(child: Text('خطأ: $_error'))
                : _rows.isEmpty
                    ? const Center(child: Text('لا توجد بلاغات'))
                    : ListView.separated(
                        padding: const EdgeInsets.all(16),
                        itemCount: _rows.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 8),
                        itemBuilder: (_, i) {
                          final r = _rows[i];
                          final reporter = _profiles[r['reporter_id']] ?? {};
                          final reported = _profiles[r['reported_id']] ?? {};
                          final status = (r['status'] as String?) ?? 'open';
                          return Card(
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      const Icon(Icons.flag_outlined, size: 18),
                                      const SizedBox(width: 6),
                                      Text(
                                        status == 'resolved' ? 'مُعالَج' : 'مفتوح',
                                        style: TextStyle(
                                          color: status == 'resolved'
                                              ? Colors.green
                                              : Colors.orange,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                      const Spacer(),
                                      Text(
                                        (r['created_at'] as String).split('.').first.replaceAll('T', ' '),
                                        style: Theme.of(context).textTheme.bodySmall,
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 8),
                                  Text('السبب: ${r['reason']}',
                                      style: Theme.of(context).textTheme.titleSmall),
                                  if ((r['details'] as String?)?.isNotEmpty == true) ...[
                                    const SizedBox(height: 4),
                                    Text(r['details'] as String),
                                  ],
                                  const Divider(height: 16),
                                  Row(
                                    children: [
                                      _UserChip(
                                        title: 'المُبلِّغ',
                                        id: reporter['id'] as String?,
                                        name: (reporter['name'] as String?) ?? 'مستخدم',
                                        avatarUrl: reporter['avatar_url'] as String?,
                                        onTap: () {
                                          final id = reporter['id'] as String?;
                                          if (id == null) return;
                                          Navigator.of(context).push(
                                            MaterialPageRoute(builder: (_) => ProfileScreen(profileUserId: id)),
                                          );
                                        },
                                      ),
                                      const SizedBox(width: 12),
                                      _UserChip(
                                        title: 'المبلّغ عنه',
                                        id: reported['id'] as String?,
                                        name: (reported['name'] as String?) ?? 'مستخدم',
                                        avatarUrl: reported['avatar_url'] as String?,
                                        onTap: () {
                                          final id = reported['id'] as String?;
                                          if (id == null) return;
                                          Navigator.of(context).push(
                                            MaterialPageRoute(builder: (_) => ProfileScreen(profileUserId: id)),
                                          );
                                        },
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 12),
                                  Wrap(
                                    spacing: 8,
                                    children: [
                                      if (status != 'resolved')
                                        FilledButton.icon(
                                          onPressed: () => _markResolved(r['id'] as String),
                                          icon: const Icon(Icons.check),
                                          label: const Text('وَسْم كمُعالَج'),
                                        ),
                                      OutlinedButton.icon(
                                        onPressed: () => _block(r['reported_id'] as String),
                                        icon: const Icon(Icons.block),
                                        label: const Text('حظر المبلّغ عنه'),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
      ),
    );
  }
}

class _UserChip extends StatelessWidget {
  final String title;
  final String? id;
  final String name;
  final String? avatarUrl;
  final VoidCallback onTap;

  const _UserChip({
    required this.title,
    required this.id,
    required this.name,
    required this.avatarUrl,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: InkWell(
        onTap: onTap,
        child: Row(
          children: [
            CircleAvatar(
              radius: 16,
              backgroundImage: (avatarUrl?.isNotEmpty ?? false) ? NetworkImage(avatarUrl!) : null,
              child: (avatarUrl?.isEmpty ?? true) ? const Icon(Icons.person, size: 16) : null,
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: Theme.of(context).textTheme.bodySmall),
                  Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
