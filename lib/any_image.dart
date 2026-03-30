import 'package:flutter/material.dart';

/// دالة سريعة للاستخدام المباشر
Widget anyImage(String src, {BoxFit? fit, double? width, double? height}) {
  final isNet = src.startsWith('http://') || src.startsWith('https://') || src.startsWith('data:') || src.startsWith('blob:');
  final isAsset = !isNet && !src.startsWith('/') && !src.startsWith('file:');

  if (isNet) {
    return Image.network(src, fit: fit ?? BoxFit.contain, width: width, height: height);
  } else if (isAsset) {
    return Image.asset(src, fit: fit ?? BoxFit.contain, width: width, height: height);
  } else {
    // بديل بسيط للملفات المحلية على الويب
    return Container(
      alignment: Alignment.center,
      color: Colors.grey.shade200,
      child: const Icon(Icons.image_not_supported, size: 40, color: Colors.grey),
    );
  }
}

/// ويدجت مكافئ إن أحببت استخدامه
class AnyImage extends StatelessWidget {
  final String src;
  final BoxFit? fit;
  final double? width;
  final double? height;
  const AnyImage(this.src, {super.key, this.fit, this.width, this.height});

  bool get _isNet => src.startsWith('http://') || src.startsWith('https://') || src.startsWith('data:') || src.startsWith('blob:');
  bool get _isAsset => !_isNet && !src.startsWith('/') && !src.startsWith('file:');

  @override
  Widget build(BuildContext context) {
    if (_isNet) {
      return Image.network(src, fit: fit ?? BoxFit.contain, width: width, height: height);
    } else if (_isAsset) {
      return Image.asset(src, fit: fit ?? BoxFit.contain, width: width, height: height);
    } else {
      return Container(
        alignment: Alignment.center,
        color: Colors.grey.shade200,
        child: const Icon(Icons.image_not_supported, size: 40, color: Colors.grey),
      );
    }
  }
}

