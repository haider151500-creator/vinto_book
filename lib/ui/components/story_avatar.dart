
import 'package:flutter/material.dart';
import '../../core/theme/colors.dart';

class StoryAvatar extends StatelessWidget {
  final String label;
  const StoryAvatar({super.key, required this.label});

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Container(
          width: 64,
          height: 64,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: LinearGradient(
              colors: [
                AppColors.ambientBlue.withOpacity(.8),
                AppColors.ambientPurple.withOpacity(.8),
              ],
            ),
          ),
        ),
        const SizedBox(height: 6),
        Text(label, style: const TextStyle(color: Colors.white70))
      ],
    );
  }
}
