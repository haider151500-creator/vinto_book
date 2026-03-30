import "package:flutter/material.dart";
import "package:google_fonts/google_fonts.dart";
import "../widgets/app_background.dart";
import "../widgets/bottom_nav.dart";
import "../widgets/product_card.dart";
import "../services/db/hive_boxes.dart";
import "../models/product.dart";
import "../models/sample_data.dart";

import 'package:flutter_app/widgets/admin_product_card.dart';
class _FavsPage extends StatelessWidget {
  const _FavsPage();

  List<Product> _loadFavProducts() {
    // اجمع (id, timestamp)
    final entries = <MapEntry<String,int>>[];
    for (final k in Boxes.favs.keys) {
      final v = Boxes.favs.get(k);
      final ts = (v is int) ? v : 0; // توافق قديم مع قيم boolean
      entries.add(MapEntry(k.toString(), ts));
    }
    // الأحدث أولا
    entries.sort((a,b) => b.value.compareTo(a.value));

    final items = <Product>[];
    for (final e in entries) {
      final id = e.key;
      final Product? p = SampleData.byId(id) ?? (Boxes.catalog.get(id) != null
          ? Product.fromJson(Map<String, dynamic>.from(Boxes.catalog.get(id)))
          : null);
      if (p != null) items.add(p);
    }
    return items;
  }

  @override
  Widget build(BuildContext context) {
    final favs = _loadFavProducts();

    return AppBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          title: Text("المفضلة", style: GoogleFonts.tajawal()),
          backgroundColor: Colors.transparent,
          elevation: 0,
        ),
        bottomNavigationBar: const BottomNav(currentIndex: 2),
        body: favs.isEmpty
          ? Center(child: Text("لا يوجد عناصر مفضلة", style: const TextStyle(color: Colors.black, fontWeight: FontWeight.w600)))
          : Padding(
              padding: const EdgeInsets.all(12),
              child: GridView.builder(
                itemCount: favs.length,
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2, mainAxisSpacing: 12, crossAxisSpacing: 12, childAspectRatio: 0.56,
                ),
                itemBuilder: (context, i) => AdminProductCard(product: favs[i]),
              ),
            ),
      ),
    );
  }
}

// تعريف كلا الاسمين لضمان التوافق مع شاشتك الحالية أيا كان اسمها
class FavsScreen extends StatelessWidget {
  const FavsScreen({super.key});
  @override
  Widget build(BuildContext context) => const _FavsPage();
}
class FavoritesScreen extends StatelessWidget {
  const FavoritesScreen({super.key});
  @override
  Widget build(BuildContext context) => const _FavsPage();
}






