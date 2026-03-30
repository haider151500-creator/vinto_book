// lib/widgets/error_boundary.dart
import 'package:flutter/material.dart';

/// 📦 ErrorBoundary - يعزل الأخطاء ويمنع انهيار الواجهة بالكامل
/// 
/// الاستخدام:
/// ```dart
/// ErrorBoundary(
///   child: ReelPlayer(reel: reel),
///   fallback: Container(color: Colors.black),
/// )
/// ```
class ErrorBoundary extends StatefulWidget {
  /// الواجهة الأصلية المراد عزلها
  final Widget child;
  
  /// ✅ واجهة بديلة تظهر عند حدوث خطأ (اختياري)
  final Widget? fallback;
  
  /// 🎯 callback عند حدوث خطأ (للتتبع)
  final void Function(Object error, StackTrace stackTrace)? onError;

  const ErrorBoundary({
    super.key,
    required this.child,
    this.fallback,
    this.onError,
  });

  @override
  State<ErrorBoundary> createState() => _ErrorBoundaryState();
}

class _ErrorBoundaryState extends State<ErrorBoundary> {
  bool _hasError = false;
  Object? _error;
  StackTrace? _stackTrace;

  @override
  void initState() {
    super.initState();
    
    // ✅ تسجيل معالج الأخطاء العام (اختياري)
    FlutterError.onError = (FlutterErrorDetails details) {
      if (mounted && !_hasError) {
        setState(() {
          _hasError = true;
          _error = details.exception;
          _stackTrace = details.stack;
        });
        
        widget.onError?.call(details.exception, details.stack ?? StackTrace.empty);
      }
    };
  }

  @override
  Widget build(BuildContext context) {
    if (_hasError) {
      // ✅ عرض الـ fallback عند حدوث خطأ
      return widget.fallback ?? _defaultFallback();
    }
    
    // ✅ استخدام GestureDetector لإعادة المحاولة عند النقر
    return GestureDetector(
      onTap: () {
        if (_hasError) {
          setState(() {
            _hasError = false;
            _error = null;
            _stackTrace = null;
          });
        }
      },
      child: widget.child,
    );
  }
  
  /// 🎨 واجهة بديلة افتراضية
  Widget _defaultFallback() {
    return Container(
      color: Colors.black,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.error_outline,
              color: Colors.white70,
              size: 48,
            ),
            const SizedBox(height: 8),
            const Text(
              'فشل تحميل المحتوى',
              style: TextStyle(
                color: Colors.white70,
                fontSize: 14,
              ),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: () {
                setState(() {
                  _hasError = false;
                  _error = null;
                  _stackTrace = null;
                });
              },
              icon: const Icon(Icons.refresh, size: 16),
              label: const Text('إعادة المحاولة'),
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.white,
                side: const BorderSide(color: Colors.white30),
              ),
            ),
          ],
        ),
      ),
    );
  }
  
  @override
  void dispose() {
    // ✅ إعادة تعيين معالج الأخطاء (اختياري)
    FlutterError.onError = FlutterError.dumpErrorToConsole;
    super.dispose();
  }
}

/// 📦 ErrorBoundary للقوائم (ListView.builder)
class ListErrorBoundary extends StatelessWidget {
  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final Widget? fallback;
  final void Function(Object error, StackTrace stackTrace, int index)? onItemError;

  const ListErrorBoundary({
    super.key,
    required this.itemCount,
    required this.itemBuilder,
    this.fallback,
    this.onItemError,
  });

  @override
  Widget build(BuildContext context) {
    return ListView.builder(
      itemCount: itemCount,
      itemBuilder: (context, index) {
        return ErrorBoundary(
          fallback: fallback ?? _defaultItemFallback(index),
          onError: (error, stack) {
            onItemError?.call(error, stack, index);
          },
          child: itemBuilder(context, index),
        );
      },
    );
  }

  Widget _defaultItemFallback(int index) {
    return Container(
      height: 100,
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.grey.shade900,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Center(
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(
              Icons.error_outline,
              color: Colors.white54,
              size: 20,
            ),
            const SizedBox(width: 8),
            Text(
              'فشل تحميل العنصر رقم $index',
              style: const TextStyle(
                color: Colors.white54,
                fontSize: 12,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 📦 ErrorBoundary للشبكات (GridView.builder)
class GridErrorBoundary extends StatelessWidget {
  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final SliverGridDelegate gridDelegate;
  final Widget? fallback;
  final void Function(Object error, StackTrace stackTrace, int index)? onItemError;

  const GridErrorBoundary({
    super.key,
    required this.itemCount,
    required this.itemBuilder,
    required this.gridDelegate,
    this.fallback,
    this.onItemError,
  });

  @override
  Widget build(BuildContext context) {
    return GridView.builder(
      gridDelegate: gridDelegate,
      itemCount: itemCount,
      itemBuilder: (context, index) {
        return ErrorBoundary(
          fallback: fallback ?? _defaultItemFallback(),
          onError: (error, stack) {
            onItemError?.call(error, stack, index);
          },
          child: itemBuilder(context, index),
        );
      },
    );
  }

  Widget _defaultItemFallback() {
    return Container(
      color: Colors.grey.shade900,
      child: const Center(
        child: Icon(
          Icons.error_outline,
          color: Colors.white54,
          size: 24,
        ),
      ),
    );
  }
}

/// 📦 نسخة مبسطة للاستخدام السريع
class SafeWidget extends StatelessWidget {
  final Widget child;
  final Widget? fallback;

  const SafeWidget({
    super.key,
    required this.child,
    this.fallback,
  });

  @override
  Widget build(BuildContext context) {
    return ErrorBoundary(
      fallback: fallback,
      child: child,
    );
  }
}

/// ✅ تصدير سهل
final errorBoundary = ErrorBoundary.new;
final safeWidget = SafeWidget.new;