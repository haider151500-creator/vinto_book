
import 'package:flutter/material.dart';
import '../ambient/ambient_light_controller.dart';
import '../theme/colors.dart';

class SoftAmbientBackground extends StatelessWidget {
  final Widget child;
  const SoftAmbientBackground({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    final env = AmbientLightController.getEnvironmentValue();

    Color glow;
    if (env < 0.4) glow = AppColors.ambientWarm;
    else if (env < 0.7) glow = AppColors.ambientBlue;
    else if (env < 0.9) glow = AppColors.ambientPurple;
    else glow = AppColors.ambientBlue.withOpacity(.6);

    return Container(
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color(0xFF0E0F13),
            Color(0xFF12141A),
            Color(0xFF0A0B0F),
          ],
        ),
      ),
      child: Stack(
        children: [
          Positioned.fill(
            child: IgnorePointer(
              child: Center(
                child: Container(
                  width: 400,
                  height: 400,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: glow.withOpacity(0.12),
                    boxShadow: [
                      BoxShadow(
                        color: glow.withOpacity(0.25),
                        blurRadius: 120,
                        spreadRadius: 40,
                      )
                    ],
                  ),
                ),
              ),
            ),
          ),
          child,
        ],
      ),
    );
  }
}
