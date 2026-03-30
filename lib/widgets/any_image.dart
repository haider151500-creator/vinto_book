import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';

/// يعرض صورة من أي مصدر: data URI, base64, http, أو ملف محلي.
/// يقبل بعض البارامترات الشائعة ويمررها.
Widget anyImage(
  String? src, {
  double? width,
  double? height,
  BoxFit fit = BoxFit.cover,
  AlignmentGeometry alignment = Alignment.center,
  FilterQuality filterQuality = FilterQuality.low,
  Widget Function(BuildContext, Object?, StackTrace?)? errorBuilder,
}) {
  Widget _error(BuildContext ctx, [Object? err, StackTrace? st]) {
    if (errorBuilder != null) {
      return errorBuilder(ctx, err, st);
    }
    return const ColoredBox(color: Colors.black12);
  }

  if (src == null || src.isEmpty) {
    return Builder(builder: (ctx) => _error(ctx, 'empty', null));
  }

  // data URI
  if (src.startsWith('data:image')) {
    try {
      final b64 = src.split(',').last;
      final bytes = base64Decode(b64);
      return Image.memory(
        bytes,
        width: width,
        height: height,
        fit: fit,
        alignment: alignment,
        filterQuality: filterQuality,
        errorBuilder: errorBuilder,
      );
    } catch (e, st) {
      return Builder(builder: (ctx) => _error(ctx, e, st));
    }
  }

  // base64 خام (احتمالي)
  final isLikelyBase64 = RegExp(r'^[A-Za-z0-9+/=]+$').hasMatch(src) && src.length > 100;
  if (isLikelyBase64) {
    try {
      final bytes = base64Decode(src);
      return Image.memory(
        bytes,
        width: width,
        height: height,
        fit: fit,
        alignment: alignment,
        filterQuality: filterQuality,
        errorBuilder: errorBuilder,
      );
    } catch (e, st) {
      return Builder(builder: (ctx) => _error(ctx, e, st));
    }
  }

  // http/https
  if (src.startsWith('http')) {
    return Image.network(
      src,
      width: width,
      height: height,
      fit: fit,
      alignment: alignment,
      filterQuality: filterQuality,
      errorBuilder: errorBuilder,
    );
  }

  // ملف محلي
  final f = File(src);
  if (f.existsSync()) {
    return Image.file(
      f,
      width: width,
      height: height,
      fit: fit,
      alignment: alignment,
      filterQuality: filterQuality,
      errorBuilder: errorBuilder,
    );
  }

  // fallback
  return Builder(builder: (ctx) => _error(ctx, 'not_found', null));
}

