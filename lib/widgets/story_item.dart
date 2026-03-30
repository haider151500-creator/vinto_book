import 'package:flutter/material.dart';

class StoryItem extends StatelessWidget {
  final String imageUrl;
  final String? name;
  const StoryItem({super.key, required this.imageUrl, this.name});

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: Image.network(imageUrl, width: 80, height: 80, fit: BoxFit.cover),
        ),
        if (name != null) ...[
          const SizedBox(height: 4),
          SizedBox(width: 84, child: Text(name!, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center)),
        ],
      ],
    );
  }
}
