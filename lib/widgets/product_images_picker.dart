import 'dart:io';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

class ProductImagesPicker extends StatefulWidget {
  final List<XFile> initial;
  final ValueChanged<List<XFile>> onChanged;
  const ProductImagesPicker({super.key, this.initial = const [], required this.onChanged});

  @override
  State<ProductImagesPicker> createState() => _ProductImagesPickerState();
}

class _ProductImagesPickerState extends State<ProductImagesPicker> {
  final ImagePicker _picker = ImagePicker();
  late List<XFile> _images;

  @override
  void initState() {
    super.initState();
    _images = List<XFile>.from(widget.initial);
  }

  Future<void> _pickImages() async {
    final picked = await _picker.pickMultiImage(imageQuality: 85);
    if (picked.isNotEmpty) {
      setState(() => _images.addAll(picked));
      widget.onChanged(_images);
    }
  }

  void _removeAt(int i) {
    setState(() => _images.removeAt(i));
    widget.onChanged(_images);
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            FilledButton.icon(
              onPressed: _pickImages,
              icon: const Icon(Icons.photo_library_outlined),
              label: const Text('إضافة صور'),
            ),
            const SizedBox(width: 12),
            Text('(\) صورة/صور'),
          ],
        ),
        const SizedBox(height: 8),
        if (_images.isEmpty)
          const Text('لا توجد صور مضافة بعد', style: TextStyle(color: Colors.grey, fontWeight: FontWeight.w600))
        else
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: _images.length,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 3, mainAxisSpacing: 6, crossAxisSpacing: 6,
            ),
            itemBuilder: (_, i) {
              final file = File(_images[i].path);
              return Stack(
                children: [
                  Positioned.fill(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: Image.file(file, fit: BoxFit.cover),
                    ),
                  ),
                  Positioned(
                    top: 4, right: 4,
                    child: InkWell(
                      onTap: () => _removeAt(i),
                      child: Container(
                        decoration: BoxDecoration(
                          color: Colors.black54, borderRadius: BorderRadius.circular(12),
                        ),
                        padding: const EdgeInsets.all(4),
                        child: const Icon(Icons.close, size: 16, color: Colors.white),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
      ],
    );
  }
}


