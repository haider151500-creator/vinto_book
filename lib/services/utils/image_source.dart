import 'dart:convert';
import 'package:flutter/material.dart';
import '../../widgets/any_image.dart';
ImageProvider anyImageProvider(String src) {
  if (src.startsWith('http')) return NetworkImage(src);
  if (src.startsWith('data:')) {
    final i = src.indexOf(',');
    final b64 = i != -1 ? src.substring(i + 1) : src;
    final bytes = base64Decode(b64);
    return MemoryImage(bytes);
  }
  // مسار أصول مثل: assets/images/placeholder.png
  return AssetImage(src);
}

Widget anyImageWidget(String src, {BoxFit fit = BoxFit.cover}) {
  if (src.startsWith('http')) {
    return anyImage(
      src,
      fit: fit,
      errorBuilder: (_, __, ___) => const Icon(Icons.broken_image),
    );
  }
  if (src.startsWith('data:')) {
    final i = src.indexOf(',');
    final b64 = i != -1 ? src.substring(i + 1) : src;
    final bytes = base64Decode(b64);
    return Image.memory(bytes, fit: fit);
  }
  return Image.asset(
    src,
    fit: fit,
    errorBuilder: (_, __, ___) => const Icon(Icons.image),
  );
}



