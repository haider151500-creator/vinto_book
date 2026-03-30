// lib/widgets/product_card.dart
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../providers/product_provider.dart';
import '../providers/user_provider.dart';
import '../screens/admin/edit_product.dart';
import '../screens/product_details.dart';

class ProductCard extends StatelessWidget {
  final Map<String, dynamic> product;
  const ProductCard({super.key, required this.product});

  static const String kDefaultBucket = 'products';

  String _firstNonEmpty(Map<String, dynamic> m, List<String> keys) {
    for (final k in keys) {
      if (!m.containsKey(k)) continue;
      final v = m[k];
      if (v == null) continue;
      final s = v.toString().trim();
      if (s.isNotEmpty) return s;
    }
    return '';
  }

  String _priceText(Map<String, dynamic> m, List<String> keys) {
    for (final k in keys) {
      if (!m.containsKey(k)) continue;
      final v = m[k];
      if (v == null) continue;
      if (v is num) return v.toString();
      final s = v.toString().trim();
      if (s.isNotEmpty) return s;
    }
    return '—';
  }

  String _firstFromArray(Map<String, dynamic> m, List<String> keys) {
    for (final k in keys) {
      final v = m[k];
      if (v is List && v.isNotEmpty) {
        final s = v.first?.toString().trim() ?? '';
        if (s.isNotEmpty) return s;
      }
    }
    return '';
  }

  String _resolveImageUrl(String raw) {
    if (raw.isEmpty) return '';
    final s = raw.trim();
    if (s.startsWith('http://') || s.startsWith('https://')) return s;
    try {
      final client = Supabase.instance.client;
      return client.storage.from(kDefaultBucket).getPublicUrl(s);
    } catch (_) {
      return '';
    }
  }

  Future<void> _confirmDelete(BuildContext context) async {
    final prov = context.read<ProductProvider>();
    final name = _firstNonEmpty(product, ['name', 'title', 'product_name', 'label', 'caption']);
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('حذف المنتج'),
        content: Text('هل تريد حذف "${name.isEmpty ? 'هذا المنتج' : name}" نهائيًا؟'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('حذف')),
        ],
      ),
    );
    if (ok == true) {
      try {
        await prov.deleteProduct(product);
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم الحذف')));
        }
      } catch (e) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('فشل الحذف: $e')));
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isAdmin = context.watch<UserProvider>().isAdmin;

    final name = _firstNonEmpty(product, ['name', 'title', 'product_name', 'label', 'caption']);
    final priceText = _priceText(product, ['price', 'price_iqd', 'amount', 'cost', 'final_price']);
    String imageRaw = _firstFromArray(product, ['images', 'photos', 'pictures']);
    if (imageRaw.isEmpty) {
      imageRaw = _firstNonEmpty(product, ['image_url', 'image', 'img', 'photo', 'thumbnail', 'cover', 'path']);
    }
    final imageUrl = _resolveImageUrl(imageRaw);

    return Card(
      clipBehavior: Clip.antiAlias,
      elevation: 2,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: InkWell(
        onTap: () {
          Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => ProductDetailsPage(product: product)),
          );
        },
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Stack(
              children: [
                AspectRatio(
                  aspectRatio: 1.2,
                  child: imageUrl.isNotEmpty
                      ? Image.network(
                          imageUrl,
                          fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => const Center(child: Icon(Icons.broken_image)),
                          loadingBuilder: (c, w, ev) => ev == null
                              ? w
                              : const Center(child: CircularProgressIndicator(strokeWidth: 2)),
                        )
                      : const Center(child: Icon(Icons.image_not_supported)),
                ),

                // أزرار تعديل/حذف تظهر فقط للأدمن
                if (isAdmin)
                  Positioned(
                    right: 6,
                    top: 6,
                    child: Row(
                      children: [
                        Material(
                          color: Colors.black.withOpacity(0.25),
                          shape: const CircleBorder(),
                          child: IconButton(
                            tooltip: 'تعديل',
                            icon: const Icon(Icons.edit, color: Colors.white, size: 20),
                            onPressed: () async {
                              final changed = await Navigator.of(context).push<bool>(
                                MaterialPageRoute(builder: (_) => EditProductPage(product: product)),
                              );
                              if (changed == true && context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(content: Text('تم تعديل المنتج')),
                                );
                              }
                            },
                          ),
                        ),
                        const SizedBox(width: 6),
                        Material(
                          color: Colors.black.withOpacity(0.25),
                          shape: const CircleBorder(),
                          child: IconButton(
                            tooltip: 'حذف',
                            icon: const Icon(Icons.delete, color: Colors.white, size: 20),
                            onPressed: () => _confirmDelete(context),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),

            Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 2),
              child: Text(
                name.isEmpty ? 'منتج' : name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
              child: Text(
                priceText,
                style: const TextStyle(color: Colors.teal, fontWeight: FontWeight.w600, fontSize: 13),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

