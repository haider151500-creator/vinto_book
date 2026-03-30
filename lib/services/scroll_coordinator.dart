// ✅ lib/services/scroll_coordinator.dart
//
// ScrollCoordinator — منسّق تمرير وتشغيل موحّد بين الشاشات.
// ✅ يجمع بين:
//   1. إدارة ScrollController (للتمرير).
//   2. إدارة الإيقاف والاستئناف (للفيديوهات والمحتوى النشط).
//
// - يُستخدم في الصفحات: profile_screen, reels_page.
// - آمن لجميع المنصات.
// - لا يعتمد على مكتبات خارجية.

import 'package:flutter/material.dart';

typedef ScrollCoordinatorCallback = void Function(bool paused);

class ScrollCoordinator {
  // ===========================
  // 🔹 الجزء الأول: التمرير (Scrolling)
  // ===========================
  static final Map<String, ScrollController> _controllers = {};

  /// تسجيل ScrollController لاسم محدد (مثل "posts" أو "profile")
  static void register(String name, ScrollController controller) {
    _controllers[name] = controller;
  }

  /// إزالة التسجيل
  static void unregister(String name, ScrollController controller) {
    final c = _controllers[name];
    if (c == controller) {
      _controllers.remove(name);
    }
  }

  /// جلب الكنترولر المسجل بالاسم
  static ScrollController? get(String name) => _controllers[name];

  /// تمرير بمقدار (بالبكسل) خلال مدة معينة
  static Future<void> scrollBy(
    String name, {
    required double delta,
    Duration duration = const Duration(milliseconds: 400),
    Curve curve = Curves.easeOutCubic,
  }) async {
    final c = _controllers[name];
    if (c == null || !c.hasClients) return;

    final current = c.offset;
    final max = c.position.maxScrollExtent;
    final target = (current + delta).clamp(0.0, max);
    if ((target - current).abs() < 1) return;

    await c.animateTo(target, duration: duration, curve: curve);
  }

  /// تمرير صفحة للأعلى أو الأسفل بحجم viewport
  static Future<void> page(
    String name, {
    required bool down,
    Duration duration = const Duration(milliseconds: 350),
    Curve curve = Curves.easeOut,
  }) async {
    final c = _controllers[name];
    if (c == null || !c.hasClients) return;

    final viewport = c.position.viewportDimension;
    final delta = (down ? 1 : -1) * (viewport * 0.90);
    await scrollBy(name, delta: delta, duration: duration, curve: curve);
  }

  /// تمرير لأعلى الصفحة
  static Future<void> scrollToTop(
    String name, {
    Duration duration = const Duration(milliseconds: 400),
    Curve curve = Curves.easeOutCubic,
  }) async {
    final c = _controllers[name];
    if (c == null || !c.hasClients) return;
    await c.animateTo(0, duration: duration, curve: curve);
  }

  // ===========================
  // 🔹 الجزء الثاني: التشغيل والإيقاف العام (pause/resume)
  // ===========================

  static final Map<String, ScrollCoordinatorCallback> _callbacks = {};

  /// تسجيل كولباك صفحة (مثل profile / reels)
  static void registerLifecycle(String key, ScrollCoordinatorCallback callback) {
    _callbacks[key] = callback;
  }

  /// إزالة تسجيل الصفحة عند التخلص منها
  static void unregisterLifecycle(String key) {
    _callbacks.remove(key);
  }

  /// استئناف صفحة معينة وإيقاف الباقي
  static void resume(String key) {
    for (final entry in _callbacks.entries) {
      entry.value(entry.key != key); // false = نشط, true = متوقف
    }
  }

  /// إيقاف الجميع (مثلاً عند مغادرة التطبيق أو التبديل بين الصفحات)
  static void pauseAll([String? reason]) {
    for (final cb in _callbacks.values) {
      cb(true);
    }
  }
}
