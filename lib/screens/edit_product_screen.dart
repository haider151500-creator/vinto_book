import "package:flutter/material.dart";
import "../models/product.dart";
import "../services/db/hive_boxes.dart";
import "../services/utils/categories.dart";

class EditProductScreen extends StatefulWidget {
  final Product product;
  const EditProductScreen({super.key, required this.product});

  @override
  State<EditProductScreen> createState() => _EditProductScreenState();
}

class _EditProductScreenState extends State<EditProductScreen> {
  final _form = GlobalKey<FormState>();

  late final _title  = TextEditingController(text: widget.product.title);
  late final _price  = TextEditingController(text: widget.product.price.toString());
  late final _rating = TextEditingController(text: widget.product.rating.toString());
  late final _desc   = TextEditingController(text: widget.product.description);
  late String _category = widget.product.category.isEmpty ? "أخرى" : widget.product.category;

  // سطور روابط صور (اختياري: سطر لكل رابط/مسار)
  late final _imagesText = TextEditingController(text: widget.product.images.join("\n"));

  @override
  void dispose() {
    _title.dispose();
    _price.dispose();
    _rating.dispose();
    _desc.dispose();
    _imagesText.dispose();
    super.dispose();
  }

  void _save() {
    if (!_form.currentState!.validate()) return;

    final imgs = _imagesText.text
        .split("\n")
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();

    final updated = Product(
      id: widget.product.id,
      title: _title.text.trim(),
      image: imgs.isNotEmpty ? imgs.first : widget.product.cover,
      images: imgs.isNotEmpty ? imgs : widget.product.images,
      price: double.tryParse(_price.text.trim()) ?? widget.product.price,
      rating: double.tryParse(_rating.text.trim()) ?? widget.product.rating,
      category: _category,
      description: _desc.text.trim(),
    );

    Boxes.catalog.put(updated.id, updated.toJson());
    Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text("تعديل منتج")),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            TextFormField(
              controller: _title,
              decoration: const InputDecoration(labelText: "اسم المنتج"),
              validator: (v) => (v == null || v.trim().isEmpty) ? "اسم مطلوب" : null,
            ),
            TextFormField(
              controller: _price,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: "السعر"),
              validator: (v) => double.tryParse(v ?? "") == null ? "سعر غير صالح" : null,
            ),
            TextFormField(
              controller: _rating,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: "التقييم (0-5)"),
              validator: (v) {
                final d = double.tryParse(v ?? "");
                if (d == null) return "قيمة غير صالحة";
                if (d < 0 || d > 5) return "بين 0 و 5";
                return null;
              },
            ),
            DropdownButtonFormField<String>(
              value: _category,
              decoration: const InputDecoration(label: Text("الفئة", style: const TextStyle(color: Colors.black, fontSize: 18, fontWeight: FontWeight.w600))),
              items: Categories.all.map((c) => DropdownMenuItem(value: c, child: Text(c))).toList(),
              onChanged: (v) { if (v != null) setState(() => _category = v); },
            ),
            TextFormField(
              controller: _desc,
              maxLines: 3,
              decoration: const InputDecoration(labelText: "تفاصيل / وصف المنتج"),
            ),
            const SizedBox(height: 12),
            const Text("روابط الصور (سطر لكل رابط):", style: TextStyle(fontWeight: FontWeight.w600)),
            TextField(
              controller: _imagesText,
              maxLines: 4,
              decoration: const InputDecoration(hintText: "https://example.com/img1.png"),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: _save,
              icon: const Icon(Icons.save),
              label: const Text("حفظ التعديلات"),
            ),
          ],
        ),
      ),
    );
  }
}



