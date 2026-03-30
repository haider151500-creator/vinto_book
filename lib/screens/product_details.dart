// lib/screens/product_details.dart
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../providers/cart_provider.dart';
import '../providers/user_provider.dart';
import 'messages_screen.dart';

class ProductDetailsPage extends StatefulWidget {
  final Map<String, dynamic> product;
  const ProductDetailsPage({super.key, required this.product});

  @override
  State<ProductDetailsPage> createState() => _ProductDetailsPageState();
}

class _ProductDetailsPageState extends State<ProductDetailsPage> {
  static const String kDefaultBucket = 'products';

  final PageController _pageController = PageController();
  final FocusNode _focusNode = FocusNode();
  int _page = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusNode.requestFocus();
    });
  }

  @override
  void dispose() {
    _pageController.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  // ===== Helpers =====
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

  List<String> _extractImages(Map<String, dynamic> p) {
    final out = <String>[];

    for (final key in ['images', 'photos', 'pictures']) {
      final v = p[key];
      if (v is List) {
        for (final e in v) {
          if (e == null) continue;
          final s = e.toString().trim();
          if (s.isNotEmpty) out.add(s);
        }
      } else if (v is String && v.trim().startsWith('[')) {
        try {
          final decoded = json.decode(v);
          if (decoded is List) {
            for (final e in decoded) {
              if (e == null) continue;
              final s = e.toString().trim();
              if (s.isNotEmpty) out.add(s);
            }
          }
        } catch (_) {/* ignore */}
      }
    }

    for (final key in ['image_url', 'image', 'img', 'photo', 'thumbnail', 'cover', 'path']) {
      final v = p[key];
      if (v == null) continue;
      final s = v.toString().trim();
      if (s.isNotEmpty) out.add(s);
    }

    final seen = <String>{};
    return out.where((s) => s.isNotEmpty && seen.add(s)).toList();
  }

  // ===== تنقل الصفحة =====
  void _goNext(int len) {
    if (_page < len - 1) {
      _pageController.nextPage(duration: const Duration(milliseconds: 280), curve: Curves.easeOut);
    }
  }

  void _goPrev() {
    if (_page > 0) {
      _pageController.previousPage(duration: const Duration(milliseconds: 280), curve: Curves.easeOut);
    }
  }

  @override
  Widget build(BuildContext context) {
    final product = widget.product;

    final name = _firstNonEmpty(product, ['name', 'title', 'product_name', 'label', 'caption']);
    final price = _priceText(product, ['price', 'price_iqd', 'amount', 'cost', 'final_price']);
    final desc = _firstNonEmpty(product, ['description', 'details', 'desc', 'about']);

    final imagesRaw = _extractImages(product);
    final images = imagesRaw.map(_resolveImageUrl).where((e) => e.isNotEmpty).toList();
    final imgLen = images.length;

    final shortcuts = <ShortcutActivator, Intent>{
      const SingleActivator(LogicalKeyboardKey.arrowRight): const _NextIntent(),
      const SingleActivator(LogicalKeyboardKey.keyD): const _NextIntent(),
      const SingleActivator(LogicalKeyboardKey.arrowLeft): const _PrevIntent(),
      const SingleActivator(LogicalKeyboardKey.keyA): const _PrevIntent(),
    };

    final actions = <Type, Action<Intent>>{
      _NextIntent: CallbackAction<_NextIntent>(onInvoke: (i) {
        _goNext(imgLen);
        return null;
      }),
      _PrevIntent: CallbackAction<_PrevIntent>(onInvoke: (i) {
        _goPrev();
        return null;
      }),
    };

    return Scaffold(
      appBar: AppBar(title: Text(name.isEmpty ? 'تفاصيل المنتج' : name)),
      body: Shortcuts(
        shortcuts: shortcuts,
        child: Actions(
          actions: actions,
          child: Focus(
            focusNode: _focusNode,
            autofocus: true,
            child: ListView(
              padding: const EdgeInsets.all(12),
              children: [
                AspectRatio(
                  aspectRatio: 1.1,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(16),
                    child: Stack(
                      children: [
                        PageView.builder(
                          controller: _pageController,
                          itemCount: imgLen == 0 ? 1 : imgLen,
                          onPageChanged: (i) => setState(() => _page = i),
                          itemBuilder: (_, i) {
                            if (imgLen == 0) {
                              return const Center(child: Icon(Icons.image_not_supported, size: 48));
                            }
                            return Image.network(
                              images[i],
                              fit: BoxFit.cover,
                              errorBuilder: (_, __, ___) => const Center(child: Icon(Icons.broken_image)),
                              loadingBuilder: (c, w, ev) =>
                                  ev == null ? w : const Center(child: CircularProgressIndicator(strokeWidth: 2)),
                            );
                          },
                        ),
                        Positioned.fill(
                          child: Row(
                            children: [
                              Expanded(
                                child: GestureDetector(
                                  behavior: HitTestBehavior.translucent,
                                  onTap: _goPrev,
                                ),
                              ),
                              Expanded(
                                child: GestureDetector(
                                  behavior: HitTestBehavior.translucent,
                                  onTap: () => _goNext(imgLen),
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (imgLen > 1) ...[
                          Positioned(
                            left: 8,
                            top: 0,
                            bottom: 0,
                            child: Center(
                              child: _CircleButton(
                                icon: Icons.chevron_left,
                                onPressed: _goPrev,
                                tooltip: 'السابق (← أو A)',
                              ),
                            ),
                          ),
                          Positioned(
                            right: 8,
                            top: 0,
                            bottom: 0,
                            child: Center(
                              child: _CircleButton(
                                icon: Icons.chevron_right,
                                onPressed: () => _goNext(imgLen),
                                tooltip: 'التالي (→ أو D)',
                              ),
                            ),
                          ),
                        ],
                        if (imgLen > 1)
                          Positioned(
                            bottom: 10,
                            left: 0,
                            right: 0,
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: List.generate(imgLen, (i) {
                                final active = i == _page;
                                return AnimatedContainer(
                                  duration: const Duration(milliseconds: 200),
                                  margin: const EdgeInsets.symmetric(horizontal: 4),
                                  width: active ? 16 : 8,
                                  height: 8,
                                  decoration: BoxDecoration(
                                    color: active ? Colors.white : Colors.white70,
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                );
                              }),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Text(name.isEmpty ? 'منتج' : name, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
                const SizedBox(height: 6),
                Text(price == '—' ? '—' : '$price',
                    style: const TextStyle(fontSize: 16, color: Colors.teal, fontWeight: FontWeight.w700)),
                const SizedBox(height: 12),
                if (desc.isNotEmpty) ...[
                  const Text('الوصف', style: TextStyle(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 6),
                  Text(desc),
                ],
                const SizedBox(height: 24),

                // ===== الأزرار المطلوبة: أضف للسلة + راسل البائع (مع تحقق OTP) =====
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: () {
                          context.read<CartProvider>().add(product);
                          ScaffoldMessenger.of(context)
                              .showSnackBar(const SnackBar(content: Text('أُضيفت للسلة')));
                        },
                        icon: const Icon(Icons.add_shopping_cart_outlined),
                        label: const Text('أضف للسلة'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () async {
                          // ✅ تغيير التحقق إلى ensureVerified
                          final ok = await context.read<UserProvider>().ensureVerified(context);
                          if (!ok) return;
                          if (context.mounted) {
                            Navigator.of(context).push(MaterialPageRoute(
                              builder: (_) => const MessagesScreen(),
                              settings: RouteSettings(arguments: product),
                            ));
                          }
                        },
                        icon: const Icon(Icons.chat_bubble_outline),
                        label: const Text('راسل البائع'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Intents للكيبورد
class _NextIntent extends Intent {
  const _NextIntent();
}

class _PrevIntent extends Intent {
  const _PrevIntent();
}

class _CircleButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback onPressed;
  final String? tooltip;
  const _CircleButton({required this.icon, required this.onPressed, this.tooltip});

  @override
  Widget build(BuildContext context) {
    final btn = Material(
      color: Colors.black.withOpacity(0.25),
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onPressed,
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: Icon(icon, color: Colors.white, size: 28),
        ),
      ),
    );
    if (tooltip != null && tooltip!.isNotEmpty) {
      return Tooltip(message: tooltip!, child: btn);
    }
    return btn;
  }
}

