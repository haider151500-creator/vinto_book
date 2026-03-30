import 'package:flutter/foundation.dart';

class CartItem {
  final Map<String, dynamic> product;
  int qty;
  CartItem({required this.product, this.qty = 1});
}

class CartProvider with ChangeNotifier {
  final Map<String, CartItem> _items = {}; // key = product id as String

  String _idKey(Map<String, dynamic> p) {
    for (final k in ['id','product_id','uuid']) {
      if (p.containsKey(k)) return k;
    }
    return 'id';
  }

  num _priceOf(Map<String, dynamic> p) {
    for (final k in ['price','price_iqd','amount','cost','final_price']) {
      final v = p[k];
      if (v == null) continue;
      if (v is num) return v;
      final n = num.tryParse(v.toString());
      if (n != null) return n;
    }
    return 0;
  }

  Map<String, CartItem> get items => _items;

  void add(Map<String, dynamic> product) {
    final idKey = _idKey(product);
    final id = product[idKey].toString();
    if (_items.containsKey(id)) {
      _items[id]!.qty++;
    } else {
      _items[id] = CartItem(product: product, qty: 1);
    }
    notifyListeners();
  }

  void inc(String id) { if (_items.containsKey(id)) { _items[id]!.qty++; notifyListeners(); } }
  void dec(String id) {
    if (_items.containsKey(id)) {
      _items[id]!.qty--;
      if (_items[id]!.qty <= 0) _items.remove(id);
      notifyListeners();
    }
  }
  void remove(String id) { _items.remove(id); notifyListeners(); }
  void clear() { _items.clear(); notifyListeners(); }

  num get total {
    num t = 0;
    _items.forEach((_, it) => t += _priceOf(it.product) * it.qty);
    return t;
  }
}

