// lib/screens/notifications_screen.dart
//
// شاشة الإشعارات — متوافقة مع NotificationsProvider.
// - سحب للتحديث + تحميل تلقائي للأقدم عند الوصول لأسفل.
// - "تحديد الكل كمقروء" يستدعي markAllRead.
// - فتح إشعار يعلّم مقروء (markRead) مع fallback لـ markOneRead إن وُجدت.
// - سحب على الإشعار لحذفه (Dismissible -> deleteNotification).
// - أيقونة ملوّنة بالـ trailing حسب النوع، وتبرز عند عدم القراءة.
// - ✅ معالجة خاصة لإشعار الرسائل: نفتح نفس خيط المحادثة بدقّة عبر MessageProvider.

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/notifications_provider.dart';
// ✅ لفتح نفس الخيط دائمًا بدل إنشاء خيط جديد بالخطأ
import '../providers/message_provider.dart';

class NotificationsScreen extends StatelessWidget {
  const NotificationsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.watch<NotificationsProvider>();
    final hasUnread = p.unreadCount > 0;

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('الإشعارات'),
          actions: [
            IconButton(
              tooltip: 'تحديد الكل كمقروء',
              onPressed: hasUnread
                  ? () async {
                      await context.read<NotificationsProvider>().markAllRead();
                      await context.read<NotificationsProvider>().refresh();
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).hideCurrentSnackBar();
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('تم تحديد جميع الإشعارات كمقروءة')),
                        );
                      }
                    }
                  : null,
              icon: const Icon(Icons.done_all),
            ),
          ],
        ),
        body: const _Body(),
      ),
    );
  }
}

class _Body extends StatefulWidget {
  const _Body();

  @override
  State<_Body> createState() => _BodyState();
}

class _BodyState extends State<_Body> {
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    final max = _scroll.position.maxScrollExtent;
    final offset = _scroll.position.pixels;
    // عندما نقترب 300px من النهاية نحمّل الأقدم
    if (max - offset < 300) {
      final p = context.read<NotificationsProvider>();
      if (p.hasMoreOlder) {
        p.fetchOlder();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.watch<NotificationsProvider>();

    if (p.loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (p.error != null) {
      return Center(child: Text('خطأ: ${p.error}'));
    }
    if (p.items.isEmpty) {
      return RefreshIndicator(
        onRefresh: () => context.read<NotificationsProvider>().refresh(),
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          children: const [
            SizedBox(height: 160),
            Center(child: Text('لا توجد إشعارات بعد')),
          ],
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: () => context.read<NotificationsProvider>().refresh(),
      child: ListView.separated(
        controller: _scroll,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(8),
        itemBuilder: (ctx, i) {
          final pRead = context.read<NotificationsProvider>();
          final isLoaderRow = i == p.items.length;
          if (isLoaderRow) {
            return _OlderLoader(hasMore: p.hasMoreOlder);
          }

          final dynamic n = p.items[i];

          final String type = _getString(n, ['type']) ?? 'unknown';
          final bool isUnread =
              _getBool(n, ['isUnread', 'unread', 'is_unread']) ??
              (_getDateTime(n, ['readAt', 'read_at']) == null);
          final DateTime created =
              _getDateTime(n, ['createdAt', 'created_at']) ?? DateTime.now();

          final ts =
              '${created.year}-${created.month.toString().padLeft(2, '0')}-${created.day.toString().padLeft(2, '0')}'
              ' ${created.hour.toString().padLeft(2, '0')}:${created.minute.toString().padLeft(2, '0')}';

          final Map<String, dynamic> data =
              _getMap(n, ['extra', 'data', 'payload']) ?? const {};
          final String actorId = _getString(n, ['actorId', 'actor_id']) ??
                  _pickFirstString(
                      data, ['actor_id', 'from_id', 'sender_id', 'user_id']) ??
              '';
          final String actorName =
              (_getString(n, ['actorName', 'actor_name']) ??
                      _pickFirstString(data, ['from_name', 'actor_name']) ??
                      'مستخدم')
                  .trim();
          final String? actorAvatar =
              _getString(n, ['actorAvatarUrl', 'actorAvatar', 'actor_avatar', 'avatar']) ??
                  _pickFirstString(data, ['actor_avatar', 'avatar', 'avatar_url']);

          final String actionText = _actionFor(type);
          final IconData actionIcon = _iconFor(type);
          final Color actionColor = _iconColorFor(type);
          final int? nid = _getInt(n, ['id']);

          return Dismissible(
            key: ValueKey('notif_${nid ?? i}'),
            direction: DismissDirection.endToStart,
            background: const _DismissBg(color: Colors.red, icon: Icons.delete),
            confirmDismiss: (dir) async {
              if (nid == null) return false;
              await pRead.deleteNotification(nid);
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('تم حذف الإشعار')),
                );
              }
              return false; // قمنا بالتحديث يدويًا
            },
            child: ListTile(
              leading: _Avatar(
                avatarUrl: actorAvatar,
                // لا تنقّل هنا لأننا لا نعرف مسار بروفايل الطرف الآخر
                onTap: (actorId.isNotEmpty) ? null : null,
              ),
              title: GestureDetector(
                onTap: () => _openTarget(context, n),
                child: Text(
                  '${actorName.isEmpty ? 'مستخدم' : actorName} $actionText',
                  style: TextStyle(
                    fontWeight: isUnread ? FontWeight.bold : FontWeight.w400,
                  ),
                ),
              ),
              subtitle: Text('${_subtitleFor(type, data)}\n$ts'),
              isThreeLine: true,
              tileColor: isUnread
                  ? Theme.of(context).colorScheme.surfaceVariant
                  : null,
              onTap: () => _openTarget(context, n),
              trailing: Icon(
                actionIcon,
                size: isUnread ? 24 : 20,
                color: isUnread ? actionColor : actionColor.withOpacity(0.5),
              ),
            ),
          );
        },
        separatorBuilder: (ctx, i) =>
            i == context.read<NotificationsProvider>().items.length
                ? const SizedBox.shrink()
                : const Divider(height: 0),
        // +1 لصف مؤشر التحميل/المزيد
        itemCount: p.items.length + 1,
      ),
    );
  }

  // === أيقونات لكل نوع إشعار ===
  IconData _iconFor(String type) {
    switch (type) {
      case 'friend_request':
        return Icons.person_add_alt;
      case 'friend_accept':
        return Icons.handshake;
      case 'like':
        return Icons.favorite;
      case 'comment':
        return Icons.comment;
      case 'mention':
        return Icons.alternate_email;
      case 'message':
      case 'dm':
      case 'dm_message':
      case 'chat_message':
      case 'thread_message':
        return Icons.message;
      case 'share':
        return Icons.share;
      case 'save':
        return Icons.bookmark;
      default:
        return Icons.notifications;
    }
  }

  // === ألوان لكل أيقونة ===
  Color _iconColorFor(String type) {
    switch (type) {
      case 'like':
        return Colors.red;
      case 'comment':
        return Colors.lightBlue;
      case 'mention':
        return Colors.purple;
      case 'message':
      case 'dm':
      case 'dm_message':
      case 'chat_message':
      case 'thread_message':
        return Colors.green;
      case 'share':
        return Colors.blue;
      case 'save':
        return Colors.orange;
      case 'friend_request':
        return Colors.grey.shade700;
      case 'friend_accept':
        return Colors.green.shade800;
      default:
        return Colors.grey;
    }
  }

  // === النصوص لكل نوع ===
  String _actionFor(String type) {
    switch (type) {
      case 'friend_request':
        return 'أرسل لك طلب صداقة';
      case 'friend_accept':
        return 'قبل طلب صداقتك';
      case 'like':
        return 'أُعجب بمنشورك';
      case 'comment':
        return 'علّق على منشورك';
      case 'mention':
        return 'ذكرك في تعليق';
      case 'message':
      case 'dm':
      case 'dm_message':
      case 'chat_message':
      case 'thread_message':
        return 'أرسل لك رسالة';
      case 'share':
        return 'شارك منشورك';
      case 'save':
        return 'حفظ منشورك';
      default:
        return 'أرسل إشعارًا';
    }
  }

  String _subtitleFor(String type, Map<String, dynamic> data) {
    if (type == 'like' ||
        type == 'comment' ||
        type == 'mention' ||
        type == 'share' ||
        type == 'save') {
      return (data['post_snippet'] as String?) ?? '';
    }
    if (type == 'message' ||
        type == 'dm' ||
        type == 'dm_message' ||
        type == 'chat_message' ||
        type == 'thread_message') {
      return (data['text'] as String?) ?? '';
    }
    return '';
  }

  Future<void> _openTarget(BuildContext context, dynamic n) async {
    // علّم كمقروء أولًا
    final int? nid = _getInt(n, ['id']);
    if (nid != null) {
      try {
        await context.read<NotificationsProvider>().markRead(nid);
        // لا نعمل refresh كامل هنا حتى لا نكسر التنقّل
      } catch (_) {
        try {
          final p = context.read<NotificationsProvider>();
          (p as dynamic).markOneRead(nid);
        } catch (_) {}
      }
    }

    // بيانات الهدف
    final Map<String, dynamic> d =
        _getMap(n, ['extra', 'data', 'payload']) ?? const {};
    final String? postId =
        _pickFirstString(d, ['post_id', 'postId', 'target_post_id', 'pid', 'item_id']);
    final String? threadId =
        _pickFirstString(d, ['thread_id', 'threadId', 'room_id', 'chat_id', 'dm_thread_id']);
    final String? actorId = _getString(n, ['actorId', 'actor_id']) ??
        _pickFirstString(d, ['actor_id', 'from_id', 'sender_id', 'user_id']);
    final String type = _getString(n, ['type']) ?? 'unknown';

    switch (type) {
      // منشورات
      case 'like':
      case 'comment':
      case 'mention':
      case 'share':
      case 'save':
        if (postId != null && postId.isNotEmpty) {
          // الحفاظ على التناسق مع onGenerateRoute: يسمح String أو Map
          Navigator.of(context).pushNamed('/posts/comments', arguments: postId);
          return;
        }
        break;

      // رسائل (DM/Thread)
      case 'message':
      case 'dm':
      case 'dm_message':
      case 'chat_message':
      case 'thread_message':
        try {
          if (threadId != null && threadId.isNotEmpty) {
            // لدينا threadId صريح — افتحه مباشرة
            Navigator.of(context).pushNamed(
              '/messages/thread',
              arguments: {
                'threadId': threadId,
                if (actorId != null && actorId.isNotEmpty) 'otherUserId': actorId,
              },
            );
            return;
          }

          if (actorId != null && actorId.isNotEmpty) {
            // ✅ لا يوجد threadId في الإشعار: افتح/أنشئ الخيط الصحيح عبر المزوّد
            final prov = context.read<MessageProvider>();
            final String tId = await prov.openOrCreateDmWith(actorId);

            Navigator.of(context).pushNamed(
              '/messages/thread',
              arguments: {
                'threadId': tId,
                'otherUserId': actorId,
              },
            );
            return;
          }

          // Fallback: افتح صندوق الرسائل
          Navigator.of(context).pushNamed('/messages_ps');
          return;
        } catch (_) {
          // في حال أي خطأ غير متوقع، افتح صندوق الرسائل
          Navigator.of(context).pushNamed('/messages_ps');
          return;
        }
    }

    // افتراضيًا
    Navigator.of(context).pushNamed('/posts');
  }

  // === Helpers ===
  static String? _pickFirstString(Map<String, dynamic> m, List<String> keys) {
    for (final k in keys) {
      final v = m[k];
      if (v == null) continue;
      final s = v.toString();
      if (s.trim().isNotEmpty) return s;
    }
    return null;
  }

  static String? _getString(dynamic obj, List<String> keys) {
    try {
      for (final k in keys) {
        final v = _tryGetField(obj, k);
        if (v is String) return v;
        if (v != null) return v.toString();
      }
    } catch (_) {}
    return null;
  }

  static int? _getInt(dynamic obj, List<String> keys) {
    try {
      for (final k in keys) {
        final v = _tryGetField(obj, k);
        if (v is int) return v;
        if (v is String) {
          final parsed = int.tryParse(v);
          if (parsed != null) return parsed;
        }
      }
    } catch (_) {}
    return null;
  }

  static bool? _getBool(dynamic obj, List<String> keys) {
    try {
      for (final k in keys) {
        final v = _tryGetField(obj, k);
        if (v is bool) return v;
        if (v is num) return v != 0;
        if (v is String) return v.toLowerCase() == 'true' || v == '1';
      }
    } catch (_) {}
    return null;
  }

  static DateTime? _getDateTime(dynamic obj, List<String> keys) {
    try {
      for (final k in keys) {
        final v = _tryGetField(obj, k);
        if (v is DateTime) return v;
        if (v is String) {
          return DateTime.tryParse(v);
        }
        if (v is int) {
          return DateTime.fromMillisecondsSinceEpoch(v);
        }
      }
    } catch (_) {}
    return null;
  }

  static Map<String, dynamic>? _getMap(dynamic obj, List<String> keys) {
    try {
      for (final k in keys) {
        final v = _tryGetField(obj, k);
        if (v is Map<String, dynamic>) return v;
        if (v is Map) return Map<String, dynamic>.from(v as Map);
      }
    } catch (_) {}
    return null;
  }

  static dynamic _tryGetField(dynamic obj, String key) {
    if (obj == null) return null;
    if (obj is Map) return obj[key];
    try {
      switch (key) {
        case 'id':
          return obj.id;
        case 'type':
          return obj.type;
        case 'isUnread':
          return obj.isUnread;
        case 'unread':
          return obj.unread;
        case 'is_unread':
          return obj.is_unread;
        case 'createdAt':
          return obj.createdAt;
        case 'created_at':
          return obj.created_at;
        case 'readAt':
          return obj.readAt;
        case 'read_at':
          return obj.read_at;
        case 'extra':
          return obj.extra;
        case 'data':
          return obj.data;
        case 'payload':
          return obj.payload;
        case 'actorId':
          return obj.actorId;
        case 'actor_id':
          return obj.actor_id;
        case 'actorName':
          return obj.actorName;
        case 'actor_name':
          return obj.actor_name;
        case 'actorAvatarUrl':
          return obj.actorAvatarUrl;
        case 'actorAvatar':
          return obj.actorAvatar;
        case 'actor_avatar':
          return obj.actor_avatar;
        case 'avatar':
          return obj.avatar;
        default:
          return null;
      }
    } catch (_) {
      return null;
    }
  }
}

class _Avatar extends StatelessWidget {
  final String? avatarUrl;
  final VoidCallback? onTap;
  const _Avatar({required this.avatarUrl, this.onTap});

  @override
  Widget build(BuildContext context) {
    final avatar = CircleAvatar(
      radius: 22,
      backgroundColor: Colors.grey.shade200,
      backgroundImage:
          (avatarUrl != null && avatarUrl!.isNotEmpty) ? NetworkImage(avatarUrl!) : null,
      child: (avatarUrl == null || avatarUrl!.isEmpty)
          ? const Icon(Icons.person)
          : null,
    );
    if (onTap == null) return avatar;
    return InkWell(onTap: onTap, borderRadius: BorderRadius.circular(100), child: avatar);
  }
}

class _DismissBg extends StatelessWidget {
  final Color color;
  final IconData icon;
  const _DismissBg({required this.color, required this.icon});

  @override
  Widget build(BuildContext context) {
    return Container(
      alignment: Alignment.centerLeft,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(8)),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          Icon(icon, color: Colors.white),
        ],
      ),
    );
  }
}

class _OlderLoader extends StatelessWidget {
  final bool hasMore;
  const _OlderLoader({required this.hasMore});

  @override
  Widget build(BuildContext context) {
    if (!hasMore) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Center(
          child: Text(
            'لا مزيد من الإشعارات',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
      );
    }
    return const Padding(
      padding: EdgeInsets.symmetric(vertical: 16),
      child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
    );
  }
}
