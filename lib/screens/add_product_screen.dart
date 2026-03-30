import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../providers/product_provider.dart';

class AddProductScreen extends StatefulWidget {
  const AddProductScreen({super.key});

  @override
  State<AddProductScreen> createState() => _AddProductScreenState();
}

class _AddProductScreenState extends State<AddProductScreen> {
  final _formKey = GlobalKey<FormState>();

  // Controllers
  final _title = TextEditingController();
  final _price = TextEditingController();
  final _desc  = TextEditingController();

  // UI state
  String? _category;
  double _rating = 0.0;                // 0..5 (أنصاف)
  final List<String> _images = [];     // data URI base64

  // فئات موسعة
  static const List<String> _kCategories = <String>[
    'هواتف','إلكترونيات','أجهزة منزلية','أزياء','أحذية','ساعات وإكسسوارات',
    'ألعاب','أطفال وحديثي الولادة','كتب','مستلزمات رياضية','مستلزمات مكتبية',
    'جمال وعناية','مواد غذائية','سيارات وإكسسوارات','أدوات وتحسين المنزل',
    'حديقة وخارج المنزل','حواسيب ولابتوبات','لوحيات وإكسسوارات',
    'شاشات وتلفزيونات','سماعات وصوتيات','تصوير وكاميرات','حيوانات أليفة',
    'أثاث','أخرى',
  ];

  @override
  void dispose() {
    _title.dispose();
    _price.dispose();
    _desc.dispose();
    super.dispose();
  }

  // --- صور ---
  Future<void> _pickImages(ImageSource src) async {
    final picker = ImagePicker();
    try {
      if (src == ImageSource.gallery) {
        final files = await picker.pickMultiImage();
        if (files.isNotEmpty) {
          for (final x in files) {
            final bytes = await x.readAsBytes();
            _images.add('data:image/jpeg;base64,' + base64Encode(bytes));
          }
          if (mounted) setState(() {});
        }
      } else {
        final x = await picker.pickImage(source: ImageSource.camera);
        if (x != null) {
          final bytes = await x.readAsBytes();
          _images.add('data:image/jpeg;base64,' + base64Encode(bytes));
          if (mounted) setState(() {});
        }
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('تعذر جلب الصور: $e')),
      );
    }
  }

  void _removeAt(int i) {
    if (i >= 0 && i < _images.length) {
      setState(() => _images.removeAt(i));
    }
  }

  // --- فئات ---
  Future<void> _pickCategory() async {
    final selected = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: ListView.separated(
          shrinkWrap: true,
          itemCount: _kCategories.length,
          separatorBuilder: (_, __) => const Divider(height: 0),
          itemBuilder: (_, i) => ListTile(
            title: Text(_kCategories[i]),
            onTap: () => Navigator.of(ctx).pop(_kCategories[i]),
          ),
        ),
      ),
    );
    if (!mounted) return;
    if (selected != null) setState(() => _category = selected);
  }

  // --- تقييم نجوم (ذهبي وأعرض) ---
  Widget _starRating() {
    return Row(
      children: List.generate(5, (index) {
        final i = index + 1;
        final filled = _rating >= i;
        final half   = _rating >= (i - 0.5) && _rating < i;
        final icon   = filled ? Icons.star : (half ? Icons.star_half : Icons.star_border);
        return GestureDetector(
          onTap: () => setState(() => _rating = i.toDouble()),
          onLongPress: () => setState(() => _rating = i - 0.5),
          child: Icon(icon, size: 30, color: Color(0xFFFFC107)), // ذهبي وأعرض
        );
      }),
    );
  }

  // --- حفظ ---
  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;

    final data = <String, dynamic>{
      'title': _title.text.trim(),
      'price': double.tryParse(_price.text.trim()) ?? 0.0,
      'description': _desc.text.trim(),
      'category': _category,
      'rating': _rating,
      'images': _images,        // List<String> data URI
      'createdAt': DateTime.now().toIso8601String(),
    };

    try {
      await context.read<ProductProvider>().add(data);
      if (!mounted) return;
      Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('تعذر الحفظ: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('إضافة منتج')),
      floatingActionButton: FloatingActionButton(
        onPressed: _save,
        child: const Icon(Icons.save),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextFormField(
                controller: _title,
                decoration: const InputDecoration(
                  labelText: 'اسم المنتج',
                  border: OutlineInputBorder(),
                ),
                validator: (v) => (v == null || v.trim().isEmpty) ? 'الاسم مطلوب' : null,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _price,
                decoration: const InputDecoration(
                  labelText: 'السعر',
                  border: OutlineInputBorder(),
                  prefixText: '\$ ',
                ),
                keyboardType: TextInputType.number,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _desc,
                maxLines: 3,
                decoration: const InputDecoration(
                  labelText: 'وصف المنتج',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),

              Text('التقييم', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 6),
              _starRating(),

              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: _pickCategory,
                icon: const Icon(Icons.category, color: Colors.blue),
                label: Text(_category == null ? "اختر الفئة" : "الفئة: ${_category!}", style: const TextStyle(color: Colors.black, fontSize: 18, fontWeight: FontWeight.w600)),
              ),

              const SizedBox(height: 16),
              Row(
                children: [
                  OutlinedButton.icon(
                    onPressed: () => _pickImages(ImageSource.gallery),
                    icon: const Icon(Icons.photo_library),
                    label: const Text('المعرض'),
                  ),
                  const SizedBox(width: 12),
                  OutlinedButton.icon(
                    onPressed: () => _pickImages(ImageSource.camera),
                    icon: const Icon(Icons.photo_camera),
                    label: const Text('الكاميرا'),
                  ),
                ],
              ),

              const SizedBox(height: 12),
              if (_images.isNotEmpty)
                GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: _images.length,
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 3, crossAxisSpacing: 8, mainAxisSpacing: 8,
                  ),
                  itemBuilder: (_, i) => Stack(
                    fit: StackFit.expand,
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: Image.memory(
                          base64Decode(_images[i].split(',').last),
                          fit: BoxFit.cover,
                        ),
                      ),
                      Positioned(
                        top: 4, right: 4,
                        child: InkWell(
                          onTap: () => _removeAt(i),
                          child: const CircleAvatar(
                            radius: 12,
                            backgroundColor: Colors.black54,
                            child: Icon(Icons.close, size: 16, color: Colors.white),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: _save,
                icon: const Icon(Icons.save),
                label: const Text('حفظ المنتج'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}



