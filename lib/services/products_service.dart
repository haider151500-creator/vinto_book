import 'package:supabase_flutter/supabase_flutter.dart';
import 'supabase_init.dart';

class ProductService {
  final SupabaseClient _db = Supa.client;

  Future<List<Map<String, dynamic>>> listProducts({int limit = 50}) async {
    final rows = await _db
        .from('products')
        .select('id,title,description,price,images')
        .order('created_at', ascending: false)
        .limit(limit);

    final List data = rows as List;
    return data.map((e) {
      final m = Map<String, dynamic>.from(e);
      final List imgs = (m['images'] as List?) ?? const [];
      m['image'] = imgs.isNotEmpty ? (imgs.first?.toString()) : null; // حتى لو البطاقة تستخدم image فقط
      return m;
    }).toList();
  }
}

