import "dart:typed_data";
import "package:image/image.dart" as img;

/// تقطيع للصورة إلى مربع من الوسط ثم تصغيرها إلى 640×640 وترميز JPG بجودة ~80.
Future<Uint8List> compressSquare640(dynamic xfile) async {
  final data = await xfile.readAsBytes();
  final decoded = img.decodeImage(data)!;

  // قص مربع من الوسط
  final side = decoded.width < decoded.height ? decoded.width : decoded.height;
  final cropped = img.copyCrop(
    decoded,
    x: ((decoded.width  - side) / 2).round(),
    y: ((decoded.height - side) / 2).round(),
    width: side,
    height: side,
  );

  // تغيير الحجم إلى 640×640
  final resized = img.copyResize(
    cropped,
    width: 640,
    height: 640,
    interpolation: img.Interpolation.average,
  );

  // ترميز JPG بجودة 80
  final out = img.encodeJpg(resized, quality: 80);
  return Uint8List.fromList(out);
}