// lib/screens/cart_screen.dart
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/cart_provider.dart';
import '../providers/user_provider.dart';
import '../providers/message_provider.dart';

class CartScreen extends StatelessWidget {
  const CartScreen({super.key});

  String _nameOf(Map<String, dynamic> p) {
    for (final k in ['name','title','product_name','label','caption']) {
      final v=p[k]; if (v!=null && v.toString().trim().isNotEmpty) return v.toString();
    }
    return 'منتج';
  }
  num _priceOf(Map<String, dynamic> p) {
    for (final k in ['price','price_iqd','amount','cost','final_price']) {
      final v=p[k]; if (v==null) continue; if (v is num) return v;
      final n=num.tryParse(v.toString()); if (n!=null) return n;
    }
    return 0;
  }

  Future<void> _orderNow(BuildContext context) async {
    final userProv = context.read<UserProvider>();
    // ✅ تأكد من التحقق OTP قبل الإرسال
    if (!await userProv.ensureVerified(context)) return;

    final cart = context.read<CartProvider>();
    final items = cart.items.entries.map((e) => {
      'id': e.key,
      'name': _nameOf(e.value.product),
      'price': _priceOf(e.value.product),
      'qty': e.value.qty,
    }).toList();

    await context.read<MessageProvider>().sendCartOrder(
      userName: userProv.name!,
      userPhone: userProv.phone!,
      cartItems: items,
      total: cart.total,
    );

    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم إرسال الطلب إلى الأدمن')));
      cart.clear();
    }
  }

  @override
  Widget build(BuildContext context) {
    final cart = context.watch<CartProvider>();
    if (cart.items.isEmpty) {
      return const Scaffold(body: Center(child: Text('السلة فارغة')));
    }

    return Scaffold(
      appBar: AppBar(title: const Text('السلة')),
      body: ListView.separated(
        padding: const EdgeInsets.all(12),
        itemCount: cart.items.length,
        itemBuilder: (_, i) {
          final entry = cart.items.entries.elementAt(i);
          final id = entry.key;
          final item = entry.value;
          final name = _nameOf(item.product);
          final price = _priceOf(item.product);
          return ListTile(
            title: Text(name),
            subtitle: Text('السعر: $price'),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(onPressed: () => cart.dec(id), icon: const Icon(Icons.remove_circle_outline)),
                Text('${item.qty}'),
                IconButton(onPressed: () => cart.inc(id), icon: const Icon(Icons.add_circle_outline)),
                IconButton(onPressed: () => cart.remove(id), icon: const Icon(Icons.delete_outline)),
              ],
            ),
          );
        },
        separatorBuilder: (_, __) => const Divider(height: 1),
      ),
      bottomNavigationBar: Container(
        padding: const EdgeInsets.all(12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('المجموع: ${cart.total}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
            const SizedBox(height: 8),
            FilledButton.icon(
              onPressed: () => _orderNow(context),
              icon: const Icon(Icons.check_circle_outline),
              label: const Text('اطلب الآن'),
            ),
          ],
        ),
      ),
    );
  }
}

