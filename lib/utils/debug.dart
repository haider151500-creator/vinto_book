// lib/utils/debug.dart
// ✅ ملف Debug مع أدوات للتحكم في الـ logs وتحسين الأداء

import 'dart:async';
import 'package:flutter/foundation.dart';

enum LogLevel { debug, info, warning, error, none }

class AppLogger {
  static LogLevel _currentLevel = kDebugMode ? LogLevel.debug : LogLevel.error;
  
  static bool get isDebugMode {
    bool inDebug = false;
    assert(inDebug = true);
    return inDebug;
  }

  static void setLogLevel(LogLevel level) {
    _currentLevel = level;
  }

  static void log(String message, {String? tag, LogLevel level = LogLevel.debug}) {
    if (_currentLevel.index > level.index) return;
    if (isDebugMode) {
      debugPrint('${tag ?? 'APP'}: $message');
    }
  }

  static void info(String message, {String? tag}) {
    log(message, tag: tag, level: LogLevel.info);
  }

  static void warning(String message, {String? tag}) {
    log(message, tag: tag, level: LogLevel.warning);
  }

  static void error(String message, {dynamic error, StackTrace? stackTrace, String? tag}) {
    if (_currentLevel.index > LogLevel.error.index) return;
    if (isDebugMode) {
      debugPrint('❌ ERROR: ${tag ?? 'APP'}: $message');
      if (error != null) debugPrint('   Error: $error');
      if (stackTrace != null) debugPrint('   Stack: $stackTrace');
    }
  }
}

class Debouncer {
  final Duration duration;
  Timer? _timer;
  
  Debouncer({required this.duration});
  
  void run(void Function() action) {
    _timer?.cancel();
    _timer = Timer(duration, action);
  }
  
  void dispose() {
    _timer?.cancel();
    _timer = null;
  }
}

class Throttler {
  final Duration duration;
  Timer? _timer;
  DateTime? _lastRun;
  
  Throttler({required this.duration});
  
  void run(void Function() action) {
    final now = DateTime.now();
    if (_lastRun == null || now.difference(_lastRun!) > duration) {
      _lastRun = now;
      action();
    } else if (_timer == null) {
      _timer = Timer(duration, () {
        _lastRun = DateTime.now();
        _timer = null;
        action();
      });
    }
  }
  
  void dispose() {
    _timer?.cancel();
    _timer = null;
    _lastRun = null;
  }
}

class PerformanceTracker {
  static final Map<String, DateTime> _startTimes = {};
  static final Map<String, List<Duration>> _measurements = {};
  
  static void start(String operation) {
    if (!kDebugMode) return;
    _startTimes[operation] = DateTime.now();
  }
  
  static void end(String operation) {
    if (!kDebugMode) return;
    final start = _startTimes[operation];
    if (start != null) {
      final duration = DateTime.now().difference(start);
      _measurements.putIfAbsent(operation, () => []).add(duration);
      debugPrint('⏱️ $operation took: ${duration.inMilliseconds}ms');
      _startTimes.remove(operation);
    }
  }
  
  static void printSummary() {
    if (!kDebugMode) return;
    debugPrint('\n=== Performance Summary ===');
    _measurements.forEach((operation, durations) {
      if (durations.isEmpty) return;
      final avg = durations.reduce((a, b) => a + b) ~/ durations.length;
      debugPrint('$operation: ${durations.length} times, avg ${avg.inMilliseconds}ms');
    });
    debugPrint('===========================\n');
  }
}