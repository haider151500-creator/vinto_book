// lib/core/theme/shadows.dart
// 🔥 تم التحديث: إضافة جميع الظلال المطلوبة للتصميم (3D Soft Depth + Inner Highlight)

import 'package:flutter/material.dart';

class AppShadows {
  // ===== الظلال الخارجية الناعمة (Outer Shadows) =====
  
  /// ظل ناعم عميق للبطاقات (0 20 40 rgba(0,0,0,0.45))
  static List<BoxShadow> soft = [
    BoxShadow(
      color: Colors.black.withOpacity(0.45),
      blurRadius: 40,
      offset: const Offset(0, 20),
    )
  ];
  
  /// ظل متوسط للعناصر الصغيرة
  static List<BoxShadow> medium = [
    BoxShadow(
      color: Colors.black.withOpacity(0.3),
      blurRadius: 20,
      offset: const Offset(0, 8),
    )
  ];
  
  /// ظل خفيف للأزرار والعناصر التفاعلية
  static List<BoxShadow> light = [
    BoxShadow(
      color: Colors.black.withOpacity(0.2),
      blurRadius: 12,
      offset: const Offset(0, 4),
    )
  ];
  
  /// ظل متوهج للأيقونات (Glow Effect)
  static List<BoxShadow> glow = [
    BoxShadow(
      color: Colors.white.withOpacity(0.15),
      blurRadius: 20,
      spreadRadius: 5,
    )
  ];

  // ===== التوهج المحيطي (Ambient Glow) =====
  
  /// توهج محيطي ملون (يستخدم مع AmbientLightController)
  static List<BoxShadow> ambientGlow(Color color, double opacity, double spread) {
    return [
      BoxShadow(
        color: color.withOpacity(opacity),
        blurRadius: 60,
        spreadRadius: spread,
      )
    ];
  }
  
  /// توهج سفلي للأزرار الدائرية
  static List<BoxShadow> buttonGlow = [
    BoxShadow(
      color: Colors.white.withOpacity(0.1),
      blurRadius: 15,
      spreadRadius: 2,
    )
  ];

  // ===== الظلال الداخلية (Inner Shadows) =====
  
  /// إضاءة داخلية علوية (Inner Highlight) - 4% أبيض في الأعلى
  static BoxShadow innerHighlight = BoxShadow(
    color: Colors.white.withOpacity(0.04),
    blurRadius: 8,
    spreadRadius: -2,
    offset: const Offset(0, -2),
  );
  
  /// ظل داخلي سفلي خفيف
  static BoxShadow innerBottom = BoxShadow(
    color: Colors.black.withOpacity(0.1),
    blurRadius: 6,
    spreadRadius: -1,
    offset: const Offset(0, 2),
  );

  // ===== ظلال مخصصة للبطاقات الزجاجية =====
  
  /// مجموعة الظلال الكاملة للبطاقات الزجاجية (Outer + Inner)
  static List<BoxShadow> glassCard = [
    // الظل الخارجي الرئيسي
    BoxShadow(
      color: Colors.black.withOpacity(0.45),
      blurRadius: 40,
      offset: const Offset(0, 20),
    ),
    // توهج خفيف حول الحواف
    BoxShadow(
      color: Colors.white.withOpacity(0.02),
      blurRadius: 20,
      spreadRadius: -5,
    ),
  ];
  
  /// ظل مع توهج محيطي متغير (يستخدم مع AmbientLightController)
  static List<BoxShadow> ambientCard(Color ambientColor, double intensity) {
    return [
      // الظل الرئيسي
      BoxShadow(
        color: Colors.black.withOpacity(0.45),
        blurRadius: 40,
        offset: const Offset(0, 20),
      ),
      // توهج محيطي ملون
      BoxShadow(
        color: ambientColor.withOpacity(intensity * 0.3),
        blurRadius: 60,
        spreadRadius: 20,
      ),
    ];
  }

  // ===== ظلال مخصصة للقصص (Stories) =====
  
  /// ظل دائري للقصص مع توهج
  static List<BoxShadow> storyCircle = [
    BoxShadow(
      color: Colors.black.withOpacity(0.3),
      blurRadius: 15,
      offset: const Offset(0, 5),
    ),
    BoxShadow(
      color: Colors.white.withOpacity(0.1),
      blurRadius: 20,
      spreadRadius: -5,
    ),
  ];
  
  /// حلقة متوهجة للقصة النشطة (للزر +)
  static List<BoxShadow> storyActiveRing = [
    BoxShadow(
      color: Colors.blue.withOpacity(0.5),
      blurRadius: 20,
      spreadRadius: 2,
    ),
    BoxShadow(
      color: Colors.purple.withOpacity(0.3),
      blurRadius: 30,
      spreadRadius: 5,
    ),
  ];

  // ===== ظلال مخصصة للنصوص =====
  
  /// ظل خفيف للنص لجعله أكثر وضوحاً على الخلفيات الزجاجية
  static List<Shadow> textSoft = [
    Shadow(
      color: Colors.black.withOpacity(0.3),
      blurRadius: 8,
      offset: const Offset(0, 2),
    )
  ];
  
  /// ظل خفيف جداً للنصوص الصغيرة
  static List<Shadow> textLight = [
    Shadow(
      color: Colors.black.withOpacity(0.2),
      blurRadius: 4,
      offset: const Offset(0, 1),
    )
  ];

  // ===== ظلال متحركة (للاستخدام مع Animations) =====
  
  /// ظل متحرك نابض (Pulse effect)
  static List<BoxShadow> pulse(double value) {
    return [
      BoxShadow(
        color: Colors.white.withOpacity(0.1 * value),
        blurRadius: 20 * value,
        spreadRadius: 5 * value,
      ),
      BoxShadow(
        color: Colors.black.withOpacity(0.3),
        blurRadius: 40,
        offset: const Offset(0, 20),
      ),
    ];
  }
  
  /// ظل متغير حسب التفاعل (للأزرار عند الضغط)
  static List<BoxShadow> pressed = [
    BoxShadow(
      color: Colors.black.withOpacity(0.5),
      blurRadius: 30,
      offset: const Offset(0, 10),
    ),
    BoxShadow(
      color: Colors.white.withOpacity(0.02),
      blurRadius: 10,
      spreadRadius: -2,
    ),
  ];

  // ===== دالة مساعدة لدمج الظلال =====
  
  /// دمج عدة قوائم من الظلال في قائمة واحدة
  static List<BoxShadow> combine(List<List<BoxShadow>> shadows) {
    return shadows.expand((list) => list).toList();
  }
}

// ===== امتداد (Extension) لتسهيل إضافة Inner Shadows =====
extension BoxDecorationExtension on BoxDecoration {
  /// إضافة ظل داخلي (Inner Shadow) إلى BoxDecoration
  BoxDecoration withInnerShadow(List<BoxShadow> innerShadows) {
    return copyWith(
      boxShadow: [
        ...?boxShadow,
        ...innerShadows,
      ],
    );
  }
  
  /// إضافة Inner Highlight علوي
  BoxDecoration withInnerHighlight() {
    return copyWith(
      boxShadow: [
        ...?boxShadow,
        AppShadows.innerHighlight,
      ],
    );
  }
}