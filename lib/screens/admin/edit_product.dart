// lib/screens/admin/edit_product.dart
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../providers/product_provider.dart';
import '../../services/utils/constants.dart';

class EditProductPage extends StatefulWidget {
  final Map<String, dynamic> product;
  const EditProductPage({super.key, required this.product});

  @override
  State<EditProductPage> createState() => _EditProductPageState();
}

class _EditProductPageState extends State<EditProductPage> {
  static const String kDefaultBucket = 'products';

  final _formKey = GlobalKey<FormState>();
  final _nameCtrl = TextEditingController();
  final _priceCtrl = TextEditingController();
  final _descCtrl = TextEditingController();
  late String _category;

  final _picker = ImagePicker();
  final List<XFile> _pickedFiles = [];
  final List<Uint8List> _bytesList = [];
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final p = widget.product;
    _nameCtrl.text  = _firstNonEmpty(p, ['name','title','product_name','label','caption']);
    _priceCtrl.text = _firstNonEmpty(p, ['price','price_iqd','amount','cost','final_price']);
    _descCtrl.text  = _firstNonEmpty(p, ['description','details','desc','about']);
    final currentCat = _firstNonEmpty(p, ['category','cat','type','section']);
    _category = currentCat.isNotEmpty
        ? currentCat
        : (kCategories.first == 'الكل' && kCategories.length > 1 ? kCategories[1] : kCategories.first);
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _priceCtrl.dispose();
    _descCtrl.dispose();
    super.dispose();
  }

  // ==== helpers ====
  String _firstNonEmpty(Map<String, dynamic> m, List<String> keys) {
    for (final k in keys) {
      final v = m[k];
      if (v == null) continue;
      final s = v.toString().trim();
      if (s.isNotEmpty) return s;
    }
    return '';
  }

  List<String> _extractImages(Map<String, dynamic> p) {
    final out = <String>[];

    for (final key in ['images', 'photos', 'pictures']) {
      final v = p[key];
      if (v is List) {
        for (final e in v) {
          if (e == null) continue;
          final s = e.toString().trim();
          if (s.isNotEmpty) out.add(s);
        }
      } else if (v is String && v.trim().startsWith('[')) {
        try {
          final decoded = json.decode(v);
          if (decoded is List) {
            for (final e in decoded) {
              if (e == null) continue;
              final s = e.toString().trim();
              if (s.isNotEmpty) out.add(s);
            }
          }
        } catch (_) {}
      }
    }
    for (final key in ['image_url','image','img','photo','thumbnail','cover','path']) {
      final v = p[key];
      if (v == null) continue;
      final s = v.toString().trim();
      if (s.isNotEmpty) out.add(s);
    }
    final seen = <String>{};
    return out.where((e) => e.isNotEmpty && seen.add(e)).toList();
  }

  String _publicUrl(String raw) {
    if (raw.startsWith('http')) return raw;
    try {
      return Supabase.instance.client.storage.from(kDefaultBucket).getPublicUrl(raw);
    } catch (_) {
      return raw;
    }
  }

  // pickers
  Future<void> _pickFromGallery() async {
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

    setState(() => _saving = true);
    final prov = context.read<ProductProvider>();

    try {
      List<String>? storagePaths;
      if (_bytesList.isNotEmpty) {
        storagePaths = await prov.uploadImages(_bytesList);
      }

      await prov.updateProduct(
        original: widget.product,
        newName: _nameCtrl.text.trim(),
        newPriceText: _priceCtrl.text.trim(),
        newDesc: _descCtrl.text.trim().isEmpty ? null : _descCtrl.text.trim(),
        newCategory: _category,
        newImageStoragePaths: storagePaths, // ← استبدال الصور إن اختيرت
      );

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم حفظ التعديلات')));
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('فشل الحفظ: $e')));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final currentImages = _extractImages(widget.product).map(_publicUrl).toList();

    return Scaffold(
      appBar: AppBar(
        title: const Text('تعديل المنتج'),
        actions: [
          IconButton(onPressed: _saving ? null : _save, icon: const Icon(Icons.save), tooltip: 'حفظ'),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // معاينة الصور: الحالية + الجديدة
          AspectRatio(
            aspectRatio: 1.3,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Padding(
                    padding: const EdgeInsets.all(6),
                    child: _bytesList.isEmpty
                        ? (currentImages.isEmpty
                            ? const Center(child: Icon(Icons.image, size: 48, color: Colors.black38))
                            : GridView.builder(
                                physics: const NeverScrollableScrollPhysics(),
                                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                                  crossAxisCount: 3, mainAxisSpacing: 6, crossAxisSpacing: 6),
                                itemCount: currentImages.length,
                                itemBuilder: (_, i) => ClipRRect(
                                  borderRadius: BorderRadius.circular(10),
                                  child: Image.network(
                                    currentImages[i],
                                    fit: BoxFit.cover,
                                    errorBuilder: (_, __, ___) => const Center(child: Icon(Icons.broken_image)),
                                  ),
                                ),
                              ))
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
                          ),
                  ),
                  Positioned(
                    left: 8, bottom: 8,
                    child: Wrap(
                      spacing: 8,
                      children: [
                        FilledButton.icon(
                          onPressed: _saving ? null : _pickFromGallery,
                          icon: const Icon(Icons.photo_library),
                          label: const Text('المعرض (متعدد)'),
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
                  items: kCategories.where((c) => c != 'الكل').map((c) =>
                    DropdownMenuItem(value: c, child: Text(c))).toList(),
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
                    label: _saving ? const Text('جارٍ الحفظ...') : const Text('حفظ التعديلات'),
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

