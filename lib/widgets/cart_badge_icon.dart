import 'package:flutter/material.dart';
import 'package:hive_flutter/hive_flutter.dart'; // مهم لاستخدام .listenable()
import '../services/db/hive_boxes.dart';

class CartBadgeIcon extends StatelessWidget {
  final double size;
  const CartBadgeIcon({super.key, this.size = 24});

  int _countItems(Box box) {
    int sum = 0;
    for (final key in box.keys) {
      final q = box.get(key) as int?;
      if (q != null) sum += q;
    }
    return sum;
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Box>(
      valueListenable: Boxes.cart.listenable(),
      builder: (context, box, _) {
        final count = _countItems(box);
        return Stack(
          clipBehavior: Clip.none,
          children: [
            Icon(Icons.shopping_cart, size: size),
            if (count > 0)
              Positioned(
                right: -6,
                top: -4,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: Colors.red,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text('$count', style: const TextStyle(color: Colors.black, fontSize: 12, fontWeight: FontWeight.w600)),
                ),
              ),
          ],
        );
      },
    );
  }
}





