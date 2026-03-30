import 'package:flutter/material.dart';

/// عرض تقييم بعدد نجوم (يدعم أنصاف نجوم).
class RatingStars extends StatelessWidget {
  final double rating;   // 0..5 (يسمح بالأنصاف)
  final int max;
  final double size;
  final Color color;
  final double spacing;

  const RatingStars({
    super.key,
    required this.rating,
    this.max = 5,
    this.size = 22,                 // أكبر قليلا
    this.color = Colors.amber,      // ذهبي
    this.spacing = 2,
  });

  @override
  Widget build(BuildContext context) {
    final r = rating.clamp(0, max.toDouble());
    final List<Widget> row = [];
    for (int i = 1; i <= max; i++) {
      final filled = r >= i;
      final half   = r >= (i - 0.5) && r < i;
      final icon = filled ? Icons.star : (half ? Icons.star_half : Icons.star_border);
      row.add(Icon(icon, size: size, color: color));
      if (i < max && spacing > 0) row.add(SizedBox(width: spacing));
    }
    return Row(mainAxisSize: MainAxisSize.min, children: row);
  }
}

