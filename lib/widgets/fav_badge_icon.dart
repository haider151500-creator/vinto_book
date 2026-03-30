import 'package:flutter/material.dart';
import 'package:hive_flutter/hive_flutter.dart';
import '';

class FavBadgeIcon extends StatelessWidget {
  final IconData baseIcon;
  final Color? color;
  const FavBadgeIcon({super.key, this.baseIcon = Icons.favorite, this.color = Colors.black});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Box>(
      valueListenable: Boxes.favorites.listenable(),
      builder: (_, Box box, __) {
        final c = box.length;
        return Stack(
          clipBehavior: Clip.none,
          children: [
            Icon(baseIcon, color: color),
            if (c > 0)
              Positioned(
                right: -8, top: -6,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                  decoration: BoxDecoration(
                    color: Colors.red,
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: const Text(
                    '•', // سيتم استبدالها بالرقم في نسخة العناصر
                    style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}


