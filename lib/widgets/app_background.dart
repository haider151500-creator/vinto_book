import 'package:flutter/material.dart';

class AppBackground extends StatelessWidget {
  final String imagePath;
  final double darken;
  final Widget? child;

  const AppBackground({
    super.key,
    this.imagePath = 'assets/images/bg.jpg',
    this.darken = 0.25,
    this.child,
  });

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        Positioned.fill(
          child: Image.asset(
            imagePath,
            fit: BoxFit.cover,
            errorBuilder: (context, error, stack) {
              // بديل تلقائي لو ما لقى الصورة
              return Container(
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [Color(0xFF0f9b8e), Color(0xFF1fc8db)],
                  ),
                ),
              );
            },
          ),
        ),
        if (darken > 0)
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.black.withOpacity(darken * 0.6),
                    Colors.black.withOpacity(darken),
                  ],
                ),
              ),
            ),
          ),
        if (child != null) child!,
      ],
    );
  }
}



