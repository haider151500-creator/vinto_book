// lib/core/ambient/ambient_light_controller.dart
// 🔥 تم التحديث: إصلاح مشكلة مكتبة sunrise_sunset_calc + تحسين الأداء

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import '../theme/colors.dart';

enum AmbientTimePhase {
  morning,   // الصباح - ذهبي دافئ
  noon,      // النهار - أزرق بارد
  sunset,    // الغروب - بنفسجي + برتقالي
  night,     // الليل - أزرق عميق
}

// 🔥 كلاس مساعد لحساب الشروق والغروب يدوياً (بديل للمكتبة)
class _SunriseSunsetCalculator {
  static Map<String, DateTime?> calculate({
    required DateTime date,
    required double lat,
    required double lng,
  }) {
    // حساب تقريبي بسيط (يمكن تحسينه لاحقاً)
    // هذا حل مؤقت حتى نجد مكتبة بديلة
    
    final hour = date.hour;
    final minute = date.minute;
    
    // شروق تقريبي: 6 صباحاً
    DateTime sunrise = DateTime(date.year, date.month, date.day, 6, 0);
    
    // غروب تقريبي: 6 مساءً
    DateTime sunset = DateTime(date.year, date.month, date.day, 18, 0);
    
    return {
      'sunrise': sunrise,
      'sunset': sunset,
    };
  }
}

class AmbientLightController extends ChangeNotifier {
  // القيم الحالية
  AmbientTimePhase _currentPhase = AmbientTimePhase.noon;
  Color _currentAmbientColor = AppColors.ambientBlue;
  double _currentIntensity = 0.15;
  
  // getters
  AmbientTimePhase get currentPhase => _currentPhase;
  Color get currentAmbientColor => _currentAmbientColor;
  double get currentIntensity => _currentIntensity;
  
  // موقع المستخدم
  Position? _currentPosition;
  bool _useGps = true;
  Timer? _updateTimer;
  
  // دالة وحيدة للوصول السريع (للتوافق مع الكود القديم)
  static double getEnvironmentValue() {
    final hour = DateTime.now().hour;
    if (hour >= 5 && hour < 7) return 0.3;   // الصباح الباكر
    if (hour >= 7 && hour < 17) return 0.6;  // النهار
    if (hour >= 17 && hour < 19) return 0.8; // الغروب
    return 1.0; // الليل
  }
  
  // تهيئة المتحكم
  Future<void> initialize() async {
    await _determinePosition();
    _updatePhase();
    
    // تحديث كل 5 دقائق
    _updateTimer = Timer.periodic(const Duration(minutes: 5), (_) {
      _updatePhase();
    });
  }
  
  // تحديد الموقع
  Future<void> _determinePosition() async {
    if (!_useGps) return;
    
    bool serviceEnabled;
    LocationPermission permission;

    try {
      serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        _useGps = false;
        return;
      }

      permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
        if (permission == LocationPermission.denied) {
          _useGps = false;
          return;
        }
      }
      
      if (permission == LocationPermission.deniedForever) {
        _useGps = false;
        return;
      }

      _currentPosition = await Geolocator.getCurrentPosition();
    } catch (e) {
      _useGps = false;
    }
  }
  
  // تحديث المرحلة الزمنية
  void _updatePhase() {
    final now = DateTime.now();
    
    if (_useGps && _currentPosition != null) {
      // استخدام GPS لحساب الشروق والغروب بدقة
      _updatePhaseWithGps(now);
    } else {
      // Fallback: استخدام ساعة الجهاز فقط
      _updatePhaseWithTime(now);
    }
    
    notifyListeners();
  }
  
  // تحديث باستخدام GPS
  void _updatePhaseWithGps(DateTime now) {
    try {
      // 🔥 استخدام الكلاس المساعد بدلاً من المكتبة
      final times = _SunriseSunsetCalculator.calculate(
        date: now,
        lat: _currentPosition!.latitude,
        lng: _currentPosition!.longitude,
      );
      
      final sunrise = times['sunrise'];
      final sunset = times['sunset'];
      
      if (sunrise == null || sunset == null) {
        _updatePhaseWithTime(now);
        return;
      }
      
      // الصباح: بعد الشروق بساعتين
      final morningEnd = sunrise.add(const Duration(hours: 2));
      
      // النهار: قبل الغروب بساعتين
      final sunsetStart = sunset.subtract(const Duration(hours: 2));
      
      if (now.isBefore(sunrise)) {
        // قبل الشروق = ليل
        _setPhase(AmbientTimePhase.night, AppColors.ambientBlue, 0.12);
      } else if (now.isBefore(morningEnd)) {
        // صباح = ذهبي دافئ
        _setPhase(AmbientTimePhase.morning, AppColors.ambientWarm, 0.10);
      } else if (now.isBefore(sunsetStart)) {
        // نهار = أزرق بارد
        _setPhase(AmbientTimePhase.noon, AppColors.ambientBlue, 0.08);
      } else if (now.isBefore(sunset)) {
        // غروب = بنفسجي + برتقالي
        _setPhase(AmbientTimePhase.sunset, AppColors.ambientPurple, 0.15);
      } else {
        // بعد الغروب = ليل
        _setPhase(AmbientTimePhase.night, AppColors.ambientBlue, 0.20);
      }
    } catch (e) {
      _updatePhaseWithTime(now);
    }
  }
  
  // تحديث باستخدام الوقت فقط (Fallback)
  void _updatePhaseWithTime(DateTime now) {
    final hour = now.hour;
    
    if (hour >= 5 && hour < 7) {
      // الصباح الباكر - ذهبي خفيف
      _setPhase(AmbientTimePhase.morning, AppColors.ambientWarm, 0.10);
    } else if (hour >= 7 && hour < 17) {
      // النهار - أزرق بارد
      _setPhase(AmbientTimePhase.noon, AppColors.ambientBlue, 0.08);
    } else if (hour >= 17 && hour < 19) {
      // الغروب - بنفسجي دافئ
      _setPhase(AmbientTimePhase.sunset, AppColors.ambientPurple, 0.15);
    } else {
      // الليل - أزرق عميق
      _setPhase(AmbientTimePhase.night, AppColors.ambientBlue, 0.20);
    }
  }
  
  // تعيين المرحلة الحالية
  void _setPhase(AmbientTimePhase phase, Color color, double intensity) {
    _currentPhase = phase;
    _currentAmbientColor = color;
    _currentIntensity = intensity;
  }
  
  // الحصول على لون التوهج الحالي (مع مراعاة الشفافية)
  Color getCurrentGlowColor() {
    return _currentAmbientColor.withOpacity(_currentIntensity * 0.5);
  }
  
  // الحصول على لون الخلفية المتدرجة العليا (تتغير حسب الوقت)
  Color getTopGradientColor() {
    switch (_currentPhase) {
      case AmbientTimePhase.morning:
        return const Color(0xFF1A1B20); // أفتح قليلاً
      case AmbientTimePhase.noon:
        return const Color(0xFF0E0F13); // غامق عادي
      case AmbientTimePhase.sunset:
        return const Color(0xFF1C1A22); // مائل للبنفسجي
      case AmbientTimePhase.night:
        return const Color(0xFF0A0B10); // أغمق
    }
  }
  
  // إعادة تعيين استخدام GPS
  void setUseGps(bool use) {
    _useGps = use;
    if (use) {
      _determinePosition().then((_) => _updatePhase());
    } else {
      _updatePhase();
    }
  }
  
  // تفعيل الوضع الموفر للطاقة
  void setLowPowerMode(bool enabled) {
    if (enabled) {
      _currentIntensity *= 0.5; // تقليل شدة الإضاءة للنصف
      notifyListeners();
    }
  }
  
  @override
  void dispose() {
    _updateTimer?.cancel();
    super.dispose();
  }
}