import 'package:flutter/material.dart';

/// إدخال تقييم نجوم: نقرة = نجمة كاملة ضغط مطول = نصف نجمة.
/// نمرر التغيير عبر onChanged أو onRatingUpdate (توافق أسماء).
class RatingInput extends StatefulWidget {
  final double initial;
  final int max;
  final double size;
  final Color color;
  final ValueChanged<double>? onChanged;
  final ValueChanged<double>? onRatingUpdate; // alias شائعة

  const RatingInput({
    super.key,
    required this.initial,
    this.max = 5,
    this.size = 22,                // أكبر قليلا
    this.color = Colors.amber,     // ذهبي
    this.onChanged,
    this.onRatingUpdate,
  });

  @override
  State<RatingInput> createState() => _RatingInputState();
}

class _RatingInputState extends State<RatingInput> {
  late double _value;

  @override
  void initState() {
    super.initState();
    _value = widget.initial.clamp(0, widget.max.toDouble());
  }

  void _emit() {
    final cb = widget.onChanged ?? widget.onRatingUpdate;
    if (cb != null) cb(_value);
  }

  @override
  Widget build(BuildContext context) {
    final List<Widget> row = [];
    for (int i = 1; i <= widget.max; i++) {
      final filled = _value >= i;
      final half   = _value >= (i - 0.5) && _value < i;
      final icon   = filled ? Icons.star : (half ? Icons.star_half : Icons.star_border);

      row.add(
        GestureDetector(
          onTap: () { setState(() => _value = i.toDouble()); _emit(); },
          onLongPress: () { setState(() => _value = i - 0.5); _emit(); },
          child: Icon(icon, size: widget.size, color: widget.color),
        ),
      );
    }
    return Row(mainAxisSize: MainAxisSize.min, children: row);
  }
}

