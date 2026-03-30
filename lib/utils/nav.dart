import 'package:flutter/material.dart';

void openProfile(BuildContext context, String userId) {
  if (userId.isEmpty) return;
  Navigator.of(context).pushNamed('/profile', arguments: userId);
}
