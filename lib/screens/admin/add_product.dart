// lib/screens/admin/add_product.dart
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import '../../providers/product_provider.dart';
import '../../services/utils/constants.dart';

class AddProductPage extends StatefulWidget {
  const AddProductPage({super.key});

  @override
  State<AddProductPage> createState() => _AddProductPageState();
}

class _AddProductPageState extends State<AddProductPage> {
  final _formKey = GlobalKey<FormState>();
  final _nameCtrl = TextEditingController();
  final _priceCtrl = TextEditingController();
  final _descCtrl = TextEditingController();

  String _category = kCategories.first; // "الكل" لن نقبلها عند الحفظ

  final _picker = ImagePicker();
  final List<XFile> _pickedFiles = [];
  final List<Uint8List> _bytesList = [];
  bool _saving = false;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _priceCtrl.dispose();
    _descCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickFromGallery() async {
    // يدعم اختيار متعدد
    final list = await _picker.pickMultiImage(imageQuality: 85);
    if (list.isNotEmpty) {
      for (final x in list) {
        _pickedFiles.add(x);
        _bytesList.add(await x.readAsBytes());
      }
      setState(() {});
    }
  }

  Future<void> _pickFromCamera() async {
    final x = await _picker.pickImage(source: ImageSource.camera, imageQuality: 85);
    if (x != null) {
      _pickedFiles.add(x);
      _bytesList.add(await x.readAsBytes());
      setState(() {});
    }
  }

  void _removeImage(int i) {
    _pickedFiles.removeAt(i);
    _bytesList.removeAt(i);
    setState(() {});
    }

  Future<void> _save() async {
    if (_saving) return;
    if (!_formKey.currentState!.validate()) return;

    if (_category == 'الكل') {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('اختر فئة للمنتج')));
      return;
    }

    setState(() => _saving = true);
    final prov = context.read<ProductProvider>();

    try {
      List<String>? storagePaths;
      if (_bytesList.isNotEmpty) {
        storagePaths = await prov.uploadImages(_bytesList);
      }

      await prov.addProduct(
        name: _nameCtrl.text.trim(),
        priceText: _priceCtrl.text.trim(),
        category: _category,
        description: _descCtrl.text.trim().isEmpty ? null : _descCtrl.text.trim(),
        imagePaths: storagePaths,
      );

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تمت إضافة المنتج')));
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('فشل الإضافة: $e')));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final preview = _bytesList.isEmpty
        ? const Center(child: Icon(Icons.image, size: 48, color: Colors.black38))
        : GridView.builder(
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 3, mainAxisSpacing: 6, crossAxisSpacing: 6),
            itemCount: _bytesList.length,
            itemBuilder: (_, i) => Stack(
              fit: StackFit.expand,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: Image.memory(_bytesList[i], fit: BoxFit.cover),
                ),
                Positioned(
                  right: 2, top: 2,
                  child: InkWell(
                    onTap: () => _removeImage(i),
                    child: Container(
                      decoration: BoxDecoration(
                        color: Colors.black54, borderRadius: BorderRadius.circular(12)),
                      padding: const EdgeInsets.all(2),
                      child: const Icon(Icons.close, color: Colors.white, size: 16),
                    ),
                  ),
                ),
              ],
            ),
          );

    return Scaffold(
      appBar: AppBar(
        title: const Text('إضافة منتج'),
        actions: [
          IconButton(onPressed: _saving ? null : _save, icon: const Icon(Icons.save), tooltip: 'حفظ'),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // معاينة + أزرار الصور
          AspectRatio(
            aspectRatio: 1.3,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Padding(padding: const EdgeInsets.all(6), child: preview),
                  Positioned(
                    left: 8, bottom: 8,
                    child: Wrap(
                      spacing: 8,
                      children: [
                        FilledButton.icon(
                          onPressed: _saving ? null : _pickFromGallery,
                          icon: const Icon(Icons.photo_library),
                          label: const Text('المعرض'),
                        ),
                        OutlinedButton.icon(
                          onPressed: _saving ? null : _pickFromCamera,
                          icon: const Icon(Icons.photo_camera),
                          label: const Text('الكاميرا'),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),

          Form(
            key: _formKey,
            child: Column(
              children: [
                TextFormField(
                  controller: _nameCtrl,
                  decoration: const InputDecoration(labelText: 'اسم المنتج', border: OutlineInputBorder()),
                  validator: (v) => (v==null || v.trim().isEmpty) ? 'أدخل الاسم' : null,
                ),
                const SizedBox(height: 12),

                TextFormField(
                  controller: _priceCtrl,
                  decoration: const InputDecoration(labelText: 'السعر', border: OutlineInputBorder()),
                  keyboardType: TextInputType.number,
                ),
                const SizedBox(height: 12),

                DropdownButtonFormField<String>(
                  value: _category,
                  items: kCategories.map((c) => DropdownMenuItem(value: c, child: Text(c))).toList(),
                  onChanged: _saving ? null : (v) => setState(() => _category = v ?? _category),
                  decoration: const InputDecoration(labelText: 'الفئة', border: OutlineInputBorder()),
                ),
                const SizedBox(height: 12),

                TextFormField(
                  controller: _descCtrl,
                  maxLines: 4,
                  decoration: const InputDecoration(labelText: 'الوصف (اختياري)', border: OutlineInputBorder()),
                ),
                const SizedBox(height: 16),

                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    onPressed: _saving ? null : _save,
                    icon: const Icon(Icons.save),
                    label: _saving ? const Text('جارٍ الحفظ...') : const Text('حفظ المنتج'),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

