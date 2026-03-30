import 'package:flutter/material.dart';
import 'dart:ui';

class CartItemTile extends StatelessWidget {
  final String id;
  final String title;
  final String? imageUrl;
  final int quantity;
  final num price;
  final VoidCallback onIncrement;
  final VoidCallback onDecrement;
  final VoidCallback onRemove;

  const CartItemTile({
    super.key,
    required this.id,
    required this.title,
    required this.quantity,
    required this.price,
    required this.onIncrement,
    required this.onDecrement,
    required this.onRemove,
    this.imageUrl,
  });

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 8, horizontal: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [BoxShadow(color: Colors.black.withOpacity(.06), blurRadius: 8, offset: const Offset(0,4))],
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // صورة أكبر + إطار
          Container(
            width: 96, height: 96, padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              border: Border.all(color: Colors.grey.shade300, width: 1.5),
              borderRadius: BorderRadius.circular(14),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: _image(imageUrl),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: t.titleMedium?.copyWith(color: Colors.black, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 6),
                Text(
                  price.toString(),
                  style: t.titleSmall?.copyWith(color: Colors.black, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    _QtyBtn(icon: Icons.remove, onTap: onDecrement),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      child: Text(
                        "$quantity",
                        style: t.titleMedium?.copyWith(
                          color: Colors.black,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                    _QtyBtn(icon: Icons.add, onTap: onIncrement),
                    const Spacer(),
                    IconButton(
                      tooltip: "حذف المنتج",
                      icon: const Icon(Icons.delete_outline, color: Colors.red),
                      onPressed: onRemove,
                      splashRadius: 22,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _image(String? url) {
    if (url == null || url.isEmpty) {
      return Container(
        color: Colors.grey.shade200,
        child: const Icon(Icons.image_outlined, size: 32, color: Colors.black54),
      );
    }
    return url.startsWith("assets/")
        ? Image.asset(url, fit: BoxFit.cover)
        : Image.network(url, fit: BoxFit.cover);
  }
}

class _QtyBtn extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;
  const _QtyBtn({required this.icon, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Ink(
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: Colors.grey.shade300),
        borderRadius: BorderRadius.circular(10),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: Icon(icon, size: 18, color: Colors.black),
        ),
      ),
    );
  }
}

