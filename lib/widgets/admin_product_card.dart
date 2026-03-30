import "package:flutter/material.dart";
import "package:hive_flutter/hive_flutter.dart";
import "package:flutter_app/models/product.dart";
import "package:flutter_app/services/db/hive_boxes.dart";
import "package:flutter_app/widgets/product_card.dart";

/// تظهر أزرار (تعديل/حذف) فقط عندما يكون المستخدم أدمن.
/// مصدر العلم: Boxes.auth.get('is_admin') == true
class AdminProductCard extends StatelessWidget {
  final Product product;

  /// مفتاح Hive إن كان متوفرا (اختياري) — يغني عن البحث.
  final dynamic hiveKeyOverride;

  /// فرض إظهار/إخفاء الأزرار (اختياري). إن تركت null يستخدم وضع الأدمن.
  final bool? showActions;

  const AdminProductCard({
    super.key,
    required this.product,
    this.hiveKeyOverride,
    this.showActions,
  });

  // -------- أدوات مطابقة مرنة --------
  bool _isEqStr(String? a, String? b) =>
      (a ?? "").trim().toLowerCase() == (b ?? "").trim().toLowerCase();

  bool _matchValue(dynamic v, Product p) {
    String? vid, vtitle, vcat;
    double? vprice;

    if (v is Map) {
      final _idRaw = v["id"] ?? v["_id"] ?? v["productId"];
      vid    = _idRaw?.toString();
      vtitle = v["title"]?.toString();
      vcat   = v["category"]?.toString();
      final pr = v["price"];
      if (pr is num) {
        vprice = pr.toDouble();
      } else if (pr is String) {
        vprice = double.tryParse(pr);
      }
    } else if (v is Product) {
      vid    = v.id?.toString();
      vtitle = v.title;
      vprice = v.price;
      vcat   = v.category;
    } else {
      return false;
    }

    final pid      = p.id?.toString();
    final idEqual  = (pid != null && vid != null && pid == vid);
    final titleEq  = _isEqStr(vtitle, p.title);
    final priceEq  = (vprice != null && (vprice - p.price).abs() < 0.0001);
    final catEq    = _isEqStr(vcat, p.category);

    // id أولا ثم عنوان+سعر أو عنوان+فئة
    return idEqual || (titleEq && priceEq) || (titleEq && catEq);
  }

  List<dynamic> _findKeysInBox(Box box, Product p) {
    final keys = <dynamic>[];
    for (final k in box.keys) {
      final v = box.get(k);
      if (_matchValue(v, p)) keys.add(k);
    }
    return keys;
  }

  /// يحاول إيجاد مفتاح في الكاتالوج تحديدا
  dynamic _findCatalogKey(Product p) {
    final keys = _findKeysInBox(Boxes.catalog, p);
    return keys.isNotEmpty ? keys.first : null;
  }

  dynamic _resolveKey() {
    if (hiveKeyOverride != null) return hiveKeyOverride;
    return _findCatalogKey(product);
  }

  Future<void> _delete(BuildContext context) async {
    // نحذف كل النسخ المطابقة من جميع الصناديق
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text("حذف المنتج"),
        content: Text('هل تريد حذف "${product.title}" من جميع القوائم'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text("إلغاء")),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text("حذف")),
        ],
      ),
    ) ?? false;
    if (!ok) return;

    final boxes = <Box>[Boxes.catalog, Boxes.favs, Boxes.cart];
    int removed = 0;

    for (final b in boxes) {
      final keys = _findKeysInBox(b, product);
      for (final k in keys) {
        await b.delete(k);
        removed++;
      }
    }

    if (removed == 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("تعذر إيجاد المنتج")),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text("تم الحذف (${removed})")),
      );
    }
  }

  Future<void> _edit(BuildContext context) async {
    // تعديل = تحديث نسخة الكاتالوج (والنسخ المطابقة في favs/cart)
    final catKey = _resolveKey();
    if (catKey == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("هذا المنتج غير موجود في الكاتالوج")),
      );
      return;
    }

    final tTitle = TextEditingController(text: product.title);
    final tPrice = TextEditingController(text: product.price.toString());
    final tCat   = TextEditingController(text: product.category);

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text("تعديل المنتج"),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: tTitle, decoration: const InputDecoration(labelText: "الاسم")),
            TextField(controller: tPrice, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: "السعر")),
            TextField(controller: tCat,   decoration: const InputDecoration(label: Text("الفئة", style: const TextStyle(color: Colors.black, fontSize: 18, fontWeight: FontWeight.w600)))),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text("إلغاء")),
          TextButton(onPressed: () => Navigator.pop(ctx, true),  child: const Text("حفظ")),
        ],
      ),
    ) ?? false;
    if (!ok) return;

    final updated = {
      "id": product.id,
      "title": tTitle.text.trim(),
      "price": double.tryParse(tPrice.text.trim()) ?? product.price,
      "category": tCat.text.trim(),
      "cover": product.cover,
    };

    // حدث الكاتالوج
    await Boxes.catalog.put(catKey, updated);

    // حدث أي نسخ مطابقة في favs/cart حتى تبقى متزامنة
    for (final b in <Box>[Boxes.favs, Boxes.cart]) {
      final keys = _findKeysInBox(b, product);
      for (final k in keys) {
        await b.put(k, updated);
      }
    }

    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("تم الحفظ")));
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Box>(
      valueListenable: Boxes.auth.listenable(),
      builder: (_, __, ___) {
        final isAdmin = showActions ?? (Boxes.auth.get('is_admin', defaultValue: false) == true);

        if (!isAdmin) {
          // مستخدم عادي: بطاقة المنتج فقط
          return ProductCard(product: product);
        }

        // أدمن: نظهر الأزرار فوق البطاقة
        return Stack(
          children: [
            ProductCard(product: product),
            Positioned(
              right: 6, top: 6,
              child: Row(
                children: [
                  _ActionCircle(icon: Icons.edit,   tooltip: "تعديل", onTap: () => _edit(context)),
                  const SizedBox(width: 6),
                  _ActionCircle(icon: Icons.delete, tooltip: "حذف",   onTap: () => _delete(context)),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class _ActionCircle extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  const _ActionCircle({required this.icon, required this.tooltip, required this.onTap, super.key});
  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.black54,
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: Tooltip(message: tooltip, child: Icon(icon, size: 18, color: Colors.white)),
        ),
      ),
    );
  }
}



