// screens/friends/pending_requests_screen.dart
//
// شاشة "الطلبات المعلّقة" — تعرض الطلبات التي أرسلتُها (status = pending)
// - لا تُظهر أي مُعرّف (ID) في الواجهة.
// - زر "إلغاء الإرسال" لكل طلب.
// - سحب للتحديث + تحميل متدرّج.
// - تزامن فوري مع FriendsProvider (Realtime يعدّل العدّادات، والشاشة تعيد التحميل عند اللزوم).

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../providers/friends_provider.dart';

class PendingRequestsScreen extends StatefulWidget {
  static const routeName = '/friends/pending'; // أضِف هذا الـ route في main.dart إن رغبت

  const PendingRequestsScreen({super.key});

  @override
  State<PendingRequestsScreen> createState() => _PendingRequestsScreenState();
}

class _PendingRequestsScreenState extends State<PendingRequestsScreen> {
  final _supabase = Supabase.instance.client;

  final _items = <_PendingItem>[];
  bool _loading = false;
  bool _initialLoaded = false;
  bool _hasMore = true;
  int _pageSize = 30;
  int _offset = 0;

  // لمراقبة تغيّر العدّادات من المزود وإعادة التحميل
  late VoidCallback _friendsListener;

  @override
  void initState() {
    super.initState();
    _friendsListener = () {
      // عند تغيّر العدّادات من Realtime (وارد/مرسل)، نعيد التحميل بلطف إن كنا على الشاشة
      if (mounted && _initialLoaded) {
        _softRefreshSoon();
      }
    };
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<FriendsProvider>().addListener(_friendsListener);
      _refresh(reset: true);
    });
  }

  @override
  void dispose() {
    context.read<FriendsProvider>().removeListener(_friendsListener);
    super.dispose();
  }

  Future<void> _softRefreshSoon() async {
    // منع التحميل المتكرر بسرعة
    if (_loading) return;
    await _refresh(reset: true);
  }

  Future<void> _refresh({bool reset = false}) async {
    if (_loading) return;
    setState(() => _loading = true);

    if (reset) {
      _items.clear();
      _offset = 0;
      _hasMore = true;
    }

    try {
      final provider = context.read<FriendsProvider>();
      final rows = await provider.fetchPendingSentRequests(limit: _pageSize, offset: _offset);

      // نبني قائمة receiverIds لجلب بياناتهم دفعة واحدة
      final receiverIds = <String>{
        for (final r in rows) (r['receiver_id'] ?? '').toString(),
      }..removeWhere((e) => e.isEmpty);

      final profiles = await _fetchProfiles(receiverIds.toList());
      final profById = {for (final p in profiles) p['id'] as String: p};

      final newItems = <_PendingItem>[];
      for (final r in rows) {
        final rid = (r['receiver_id'] ?? '').toString();
        final createdAtIso = (r['created_at'] ?? '').toString();
        final prof = profById[rid];
        newItems.add(_PendingItem(
          requestId: (r['id'] ?? '').toString(), // لا نعرضه
          receiverId: rid, // لا نعرضه
          receiverName: (prof?['name'] ?? 'حساب بدون اسم').toString(),
          receiverAvatar: (prof?['avatar_url'] ?? '').toString(),
          createdAt: DateTime.tryParse(createdAtIso)?.toLocal(),
        ));
      }

      _items.addAll(newItems);
      _offset += rows.length;
      _hasMore = rows.length == _pageSize;
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('حدث خطأ أثناء جلب الطلبات المعلّقة: $e')),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _loading = false;
          _initialLoaded = true;
        });
      }
    }
  }

  Future<List<Map<String, dynamic>>> _fetchProfiles(List<String> ids) async {
    if (ids.isEmpty) return [];
    try {
      final rows = await _supabase
          .from('profiles')
          .select('id, name, avatar_url')
          .inFilter('id', ids);
      return (rows as List).cast<Map<String, dynamic>>();
    } catch (_) {
      return [];
    }
  }

  Future<void> _onCancel(String receiverId) async {
    try {
      await context.read<FriendsProvider>().cancelFriendRequest(receiverId);
      // احذف العنصر محليًا
      final idx = _items.indexWhere((e) => e.receiverId == receiverId);
      if (idx != -1 && mounted) {
        setState(() {
          _items.removeAt(idx);
        });
      }
      // ملاحظة: Realtime في FriendsProvider سيحدّث العدّادات تلقائيًا
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('تعذّر إلغاء الطلب: $e')),
      );
    }
  }

  String _sinceText(DateTime? t) {
    if (t == null) return '';
    final now = DateTime.now();
    final diff = now.difference(t);
    if (diff.inMinutes < 1) return 'الآن';
    if (diff.inMinutes < 60) return 'منذ ${diff.inMinutes} د';
    if (diff.inHours < 24) return 'منذ ${diff.inHours} س';
    return 'منذ ${diff.inDays} يوم';
  }

  Future<void> _onRefresh() async {
    await _refresh(reset: true);
  }

  void _onScrollEnd(ScrollNotification n) {
    if (!_hasMore || _loading) return;
    if (n.metrics.pixels >= n.metrics.maxScrollExtent - 100) {
      _refresh();
    }
  }

  @override
  Widget build(BuildContext context) {
    final outgoingCount = context.watch<FriendsProvider>().pendingOutgoingCount;

    return Scaffold(
      appBar: AppBar(
        title: const Text('الطلبات المعلّقة'), // لا IDs أبداً
        centerTitle: true,
        actions: [
          // شارة رقمية بسيطة للعدد — اختيارية
          if (outgoingCount > 0)
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 12, top: 12, bottom: 12),
              child: _Badge(value: outgoingCount),
            ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _onRefresh,
        child: NotificationListener<ScrollNotification>(
          onNotification: (n) {
            _onScrollEnd(n);
            return false;
          },
          child: _buildList(context),
        ),
      ),
    );
  }

  Widget _buildList(BuildContext context) {
    if (_items.isEmpty && _loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_items.isEmpty) {
      return ListView(
        children: const [
          SizedBox(height: 120),
          Icon(Icons.hourglass_empty, size: 48),
          SizedBox(height: 12),
          Center(child: Text('لا توجد طلبات معلّقة')),
          SizedBox(height: 24),
        ],
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.symmetric(vertical: 8),
      itemCount: _items.length + (_hasMore ? 1 : 0),
      separatorBuilder: (_, __) => const Divider(height: 1),
      itemBuilder: (context, i) {
        if (i >= _items.length) {
          // مؤشر تحميل أسفل القائمة
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: 16),
            child: Center(child: CircularProgressIndicator()),
          );
        }

        final it = _items[i];
        return ListTile(
          leading: _Avatar(url: it.receiverAvatar),
          title: Text(it.receiverName.isNotEmpty ? it.receiverName : 'حساب بدون اسم'),
          subtitle: Text('بانتظار القبول • ${_sinceText(it.createdAt)}'),
          // لا نعرض أي مُعرّفات هنا
          trailing: TextButton.icon(
            onPressed: () => _onCancel(it.receiverId),
            icon: const Icon(Icons.undo),
            label: const Text('إلغاء الإرسال'),
          ),
        );
      },
    );
  }
}

/// عنصر قائمة داخلي (لا IDs في الواجهة)
class _PendingItem {
  final String requestId;    // لا يُعرض
  final String receiverId;   // لا يُعرض
  final String receiverName;
  final String receiverAvatar;
  final DateTime? createdAt;

  _PendingItem({
    required this.requestId,
    required this.receiverId,
    required this.receiverName,
    required this.receiverAvatar,
    required this.createdAt,
  });
}

class _Avatar extends StatelessWidget {
  final String url;
  const _Avatar({required this.url});

  @override
  Widget build(BuildContext context) {
    final img = (url.isNotEmpty)
        ? CircleAvatar(backgroundImage: NetworkImage(url))
        : const CircleAvatar(child: Icon(Icons.person));
    return SizedBox(width: 44, height: 44, child: img);
  }
}

class _Badge extends StatelessWidget {
  final int value;
  const _Badge({required this.value});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.primaryContainer,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        value.toString(),
        style: Theme.of(context).textTheme.labelLarge,
      ),
    );
  }
}
