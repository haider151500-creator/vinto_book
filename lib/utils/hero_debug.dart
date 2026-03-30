// lib/utils/hero_debug.dart
import 'package:flutter/widgets.dart';

/// ويدجت يلف أي Hero ويتأكد أن الـ tag فريد
class DebugHero extends StatelessWidget {
  final String tag;
  final Widget child;

  const DebugHero({super.key, required this.tag, required this.child});

  static final Set<String> _usedTags = {};

  @override
  Widget build(BuildContext context) {
    if (_usedTags.contains(tag)) {
      // اطبع تحذير في اللوج عند تكرار tag
      debugPrint("⚠️ Duplicate Hero tag detected: $tag");
    } else {
      _usedTags.add(tag);
    }
    return Hero(tag: tag, child: child);
  }
}
