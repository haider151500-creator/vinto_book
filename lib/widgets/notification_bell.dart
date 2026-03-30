// lib/widgets/notification_bell.dart
//
// أيقونة جرس الإشعارات مع Badge للعدد + انتقال إلى شاشة الإشعارات.
// - تعتمد على NotificationsProvider (Realtime).
// - تعرض عدد الإشعارات غير المقروءة لحظيًا.
// - عند الضغط، تُحدِّث الأحدث fetchNewer() أولًا ثم تفتح NotificationsScreen.
// - بعد العودة من الشاشة، تُعيد مزامنة البيانات عبر loadLatest().
// - الشارة تُظهر 99+ عند تجاوز 99.

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/notifications_provider.dart';
import '../screens/notifications_screen.dart';

class NotificationBell extends StatefulWidget {
  final String? currentUserId;
  const NotificationBell({super.key, required this.currentUserId});

  @override
  State<NotificationBell> createState() => _NotificationBellState();
}

class _NotificationBellState extends State<NotificationBell> {
  bool _initialized = false;

  @override
  void initState() {
    super.initState();
    // نضمن تهيئة NotificationsProvider (تحميل + Realtime)
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final p = context.read<NotificationsProvider>();
      if (!_initialized) {
        _initialized = true;
        p.init(); // آمنة حتى لو سبق تهيئته
      }
    });
  }

  Future<void> _openNotifications() async {
    final p = context.read<NotificationsProvider>();

    // تحديث سريع لالتقاط أي إشعارات أحدث
    try {
      await p.fetchNewer();
    } catch (_) {}

    // افتح شاشة الإشعارات
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const NotificationsScreen()),
    );

    // بعد العودة، أعِد مزامنة القائمة تحسّبًا للتغييرات
    if (!mounted) return;
    await p.loadLatest();
  }

  @override
  Widget build(BuildContext context) {
    // إن لم يكن المستخدم مسجّلًا، أعرض الجرس فقط
    if (widget.currentUserId == null || widget.currentUserId!.isEmpty) {
      return IconButton(
        tooltip: 'الإشعارات',
        onPressed: _openNotifications,
        icon: const Icon(Icons.notifications, size: 28),
      );
    }

    // نستخدم الأكبر بين العدّاد المحلي وعدّاد الخادم لموثوقية أعلى
    final p = context.watch<NotificationsProvider>();
    final int count =
        (p.unreadServerCount >= p.unreadCount) ? p.unreadServerCount : p.unreadCount;

    final String badgeText = count > 99 ? '99+' : '$count';

    return IconButton(
      tooltip: 'الإشعارات',
      onPressed: _openNotifications,
      icon: Stack(
        clipBehavior: Clip.none,
        children: [
          const Icon(Icons.notifications, size: 28),
          if (count > 0)
            Positioned(
              right: -2,
              top: -2,
              child: Container(
                padding: const EdgeInsets.all(4),
                decoration: const BoxDecoration(
                  color: Colors.red,
                  shape: BoxShape.circle,
                ),
                constraints: const BoxConstraints(minWidth: 20, minHeight: 20),
                child: Center(
                  child: Text(
                    badgeText,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                      height: 1.0,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
