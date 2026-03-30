import 'dart:convert';
import 'package:http/http.dart' as http;
import '../../models/product.dart';
import '../../models/sample_data.dart';

class ProductsApi {
  // جرب أيضا: https://dummyjson.com/products (لكن صورها ضمن مصفوفة images)
  static const String url = "https://fakestoreapi.com/products";

  static Future<List<Product>> fetch() async {
    try {
      final res = await http.get(Uri.parse(url)).timeout(const Duration(seconds: 10));
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        if (data is List) {
          return data.map((e) => Product.fromJson(e as Map<String, dynamic>)).toList();
        }
      }
      return SampleData.products;
    } catch (_) {
      return SampleData.products;
    }
  }
}



