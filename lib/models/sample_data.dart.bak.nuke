import "product.dart";

class SampleData {
  static final List<Product> products = [];

  static Product? byId(String id) {
    try {
      return products.firstWhere((p) => p.id == id);
    } catch (_) {
      return null;
    }
  }
}




