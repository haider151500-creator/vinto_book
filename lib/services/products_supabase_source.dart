import 'package:supabase_flutter/supabase_flutter.dart';
import '../models/product.dart';
import 'supabase_init.dart';

class ProductsSupabaseSource {
  final SupabaseClient _db = Supa.client;

  Future<List<Product>> fetch({int limit = 50}) async {
    final rows = await _db
        .from('products')
        .select('id,title,description,price,images')
        .order('created_at', ascending: false)
        .limit(limit);

    try { print('[Supa] fetched ${rows.length} rows'); } catch (_) {}

    final list = (rows as List).map<Map<String, dynamic>>((e) {
      final m = Map<String, dynamic>.from(e as Map);
      final imgs = (m['images'] as List?)?.map((x) => x.toString()).toList() ?? <String>[];
      m['image'] ??= (imgs.isNotEmpty ? imgs.first : null);
      return m;
    }).toList();

    return list.map((m) => Product.fromJson(m)).toList();
  }
}

