// lib/screens/market_screen.dart

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

// ✅ الكاش
import 'package:cached_network_image/cached_network_image.dart';
import '../services/media_cache.dart';

import '../providers/product_provider.dart';
import '../providers/user_provider.dart';
import '../services/utils/constants.dart';
import 'admin/add_product.dart';

// تكامل المساعد الصوتي + تمرير موحّد
import '../services/voice_assistant.dart';
import '../services/scroll_coordinator.dart';
import '../services/thread_service.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _sb = Supabase.instance.client;

  // بحث نصّي محلي (إلى جانب فلتر الفئة من المزوّد)
  String _q = '';

  // تحكّم بالتمرير + تقدير ارتفاع صف الشبكة (للمساعد الصوتي)
  final ScrollController _scroll = ScrollController();
  static const int _cols = 3;
  static const double _approxRowExtent = 300.0;

  late final ThreadService _threads;

  // ✅ لمنع تكرار prefetch لنفس الصورة
  final Set<String> _prefetched = <String>{};

  @override
  void initState() {
    super.initState();
    _threads = ThreadService(_sb);

    // ✅ اعرض الكاش فورًا ثم حاول الشبكة بهدوء
    Future.microtask(() async {
      final prov = context.read<ProductProvider>();
      try {
        // إن كانت موجودة بالمزوّد
        // (لو غير معرفة في مزوّدك الحالي، لن يحدث شيء)
        // تجاهل الخطأ بهدوء إن لم توجد
        // ignore: avoid_catches_without_on_clauses
        await prov.hydrateFromCache?.call();
      } catch (_) {}
      await prov.fetchProducts();
    });

    // ربط الكنترولر
    ScrollCoordinator.register('market', _scroll);

    // ربط المساعد الصوتي
    _wireVoiceAssistant();
  }

  @override
  void dispose() {
    ScrollCoordinator.unregister('market', _scroll);
    _scroll.dispose();
    super.dispose();
  }

  // ====== ذكاء المساعد الصوتي للشاشة ======
  void _wireVoiceAssistant() {
    VoiceAssistant.I.updateContext(
      // ابحث عن {نص}:
      // - لو يطابق فئة => نغيّر الفئة
      // - لو يحتوي "مراسلة/راسل/message/seller" => مراسلة البائع للمنتج الظاهر
      // - غير ذلك => نرشّح بالاسم محليًا
      onSearch: (query) async {
        final q = query.trim();
        if (q.isEmpty) return;

        final lower = q.toLowerCase();
        final isMessageIntent = lower.contains('مراسلة') ||
            lower.contains('راسل') ||
            lower.contains('message') ||
            lower.contains('seller');

        if (isMessageIntent) {
          final prov = context.read<ProductProvider>();
          final idx = _currentFirstVisibleIndex(prov.items.length);
          if (idx == null || idx < 0 || idx >= prov.items.length) return;
          final product = prov.items[idx];
          await _messageSeller(product);
          return;
        }

        final setLower = {for (final c in kCategories) c.toLowerCase()};
        if (setLower.contains(lower)) {
          if (!mounted) return;
          context
              .read<ProductProvider>()
              .setCategory(kCategories.firstWhere((c) => c.toLowerCase() == lower));
          await _scrollToTop();
        } else {
          setState(() => _q = q);
          await _scrollToTop();
        }
      },

      // «حدّث»
      onRefresh: () async => context.read<ProductProvider>().refresh(),

      // «انزل / اطّلع فوق»
      onScrollDown: () async => _scrollBy(900),
      onScrollUp: () async => _scrollBy(-700),
    );
  }

  int? _currentFirstVisibleIndex(int totalItems) {
    if (!_scroll.hasClients || totalItems == 0) return null;
    final row = (_scroll.offset / _approxRowExtent).round().clamp(0, 100000);
    final index = (row * _cols).clamp(0, totalItems - 1);
    return index;
  }

  Future<void> _scrollToTop() async {
    if (!_scroll.hasClients) return;
    await _scroll.animateTo(
      0,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOut,
    );
  }

  Future<void> _scrollBy(double delta) async {
    if (!_scroll.hasClients) return;
    final t = (_scroll.offset + delta).clamp(0.0, _scroll.position.maxScrollExtent);
    await _scroll.animateTo(
      t,
      duration: const Duration(milliseconds: 320),
      curve: Curves.decelerate,
    );
  }

  // ====== Helpers لاستخراج خصائص المنتج بشكل مرن ======
  String _pId(dynamic p) {
    try {
      if (p is Map) {
        return (p['id'] ?? p['product_id'] ?? p['uuid'] ?? '').toString();
      }
      final d = p as dynamic;
      return (d.id ?? d.product_id ?? d.uuid ?? '').toString();
    } catch (_) {
      return '';
    }
  }

  String _pTitle(dynamic p) {
    try {
      if (p is Map) {
        return (p['name'] ?? p['title'] ?? p['product_name'] ?? p['caption'] ?? '')
            .toString();
      }
      final d = p as dynamic;
      return (d.name ?? d.title ?? d.product_name ?? d.caption ?? '').toString();
    } catch (_) {
      return '';
    }
  }

  String? _pImage(dynamic p) {
    try {
      if (p is Map) {
        final imgs = p['images'] ?? p['media_urls'] ?? p['photos'];
        if (imgs is List && imgs.isNotEmpty) return imgs.first.toString();
        final one =
            (p['image'] ?? p['image_url'] ?? p['thumbnail'] ?? p['photo'] ?? '')
                .toString();
        return one.isEmpty ? null : one;
      }
      final d = p as dynamic;
      final imgs = d.images ?? d.media_urls ?? d.photos;
      if (imgs is List && imgs.isNotEmpty) return imgs.first.toString();
      final one = (d.image ?? d.image_url ?? d.thumbnail ?? d.photo ?? '').toString();
      return one.isEmpty ? null : one;
    } catch (_) {
      return null;
    }
  }

  String _pPrice(dynamic p) {
    try {
      if (p is Map) {
        final v = (p['price'] ?? p['amount'] ?? p['cost'] ?? '').toString();
        return v;
      }
      final d = p as dynamic;
      final v = (d.price ?? d.amount ?? d.cost ?? '').toString();
      return v;
    } catch (_) {
      return '';
    }
  }

  String? _pSellerId(dynamic p) {
    try {
      if (p is Map) {
        return (p['seller_id'] ??
                p['owner_id'] ??
                p['user_id'] ??
                p['author_id'] ??
                p['created_by'])
            ?.toString();
      }
      final d = p as dynamic;
      final v =
          (d.seller_id ?? d.owner_id ?? d.user_id ?? d.author_id ?? d.created_by);
      return v?.toString();
    } catch (_) {
      return null;
    }
  }

  // ====== مراسلة البائع: تفتح خيط DM وترسل تفاصيل المنتج + الصورة ======
  Future<void> _messageSeller(dynamic product) async {
    final seller = _pSellerId(product);
    if (seller == null || seller.isEmpty) {
      _snack('لا يوجد مُعرّف للبائع في هذا المنتج');
      return;
    }
    try {
      final res = await _sb.rpc('get_or_create_dm', params: {'other': seller});
      final map = Map<String, dynamic>.from(res as Map);
      final threadId = (map['id'] ?? '').toString();
      if (threadId.isEmpty) {
        throw Exception('get_or_create_dm لم تُرجع مُعرّفًا صالحًا');
      }

      final title = _pTitle(product);
      final price = _pPrice(product);
      final img = _pImage(product);
      final pid = _pId(product);

      final b = StringBuffer()
        ..writeln('مرحباً، أنا مهتم بالمنتج:')
        ..writeln('• الاسم: $title')
        ..writeln(price.isEmpty ? '' : '• السعر: $price')
        ..writeln(pid.isEmpty ? '' : '• رقم المنتج: $pid');
      if (img != null) {
        b.writeln('• صورة: $img');
      }

      // إرسال رسالة تمهيدية بالتفاصيل
      await _threads.sendMessage(threadId: threadId, text: b.toString().trim());

      if (!mounted) return;
      // الذهاب إلى شاشة المحادثة (حسب الراوتر لديكم)
      Navigator.of(context).pushNamed('/messages/thread', arguments: {
        'threadId': threadId,
        'otherUserId': seller,
      });

      _snack('تم فتح محادثة مع البائع');
    } catch (e) {
      _snack('تعذّر مراسلة البائع: $e');
    }
  }

  // ====== عارض صورة بسيط مع تكبير/تصغير (مدعوم بالكاش) ======
  void _openImageViewer(String url, {String? title}) {
    showDialog(
      context: context,
      builder: (_) => Dialog(
        insetPadding: const EdgeInsets.all(12),
        child: Directionality(
          textDirection: TextDirection.rtl,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (title != null && title.trim().isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child:
                      Text(title, style: Theme.of(context).textTheme.titleSmall),
                ),
              AspectRatio(
                aspectRatio: 1,
                child: InteractiveViewer(
                  minScale: .7,
                  maxScale: 4,
                  child: CachedNetworkImage(
                    imageUrl: url,
                    cacheManager: MediaCache.I.imagesCache,
                    fit: BoxFit.contain,
                    placeholder: (_, __) => const SizedBox.shrink(),
                    errorWidget: (_, __, ___) => const Icon(Icons.broken_image_outlined, size: 48),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('إغلاق'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // بطاقة خفيفة للمنتج (من دون زر السلة) + «مراسلة البائع»
  Widget _miniProductTile(dynamic product) {
    final title = _pTitle(product);
    final img = _pImage(product);
    final price = _pPrice(product);

    return RepaintBoundary(
      child: Card(
        clipBehavior: Clip.antiAlias,
        elevation: 1.5,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        child: InkWell(
          onTap: img == null ? null : () => _openImageViewer(img, title: title),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // صورة مربعة خفيفة (مع كاش)
              AspectRatio(
                aspectRatio: 1,
                child: img == null
                    ? Container(
                        color: Colors.black12,
                        child: const Center(child: Icon(Icons.image_outlined)),
                      )
                    : CachedNetworkImage(
                        imageUrl: img,
                        cacheManager: MediaCache.I.imagesCache,
                        fit: BoxFit.cover,
                        placeholder: (_, __) => Container(
                          color: Colors.black12,
                          child: const Center(child: Icon(Icons.image_outlined)),
                        ),
                        errorWidget: (_, __, ___) => Container(
                          color: Colors.black12,
                          child: const Center(
                              child: Icon(Icons.broken_image_outlined)),
                        ),
                      ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 6, 8, 0),
                child: Text(
                  title.isEmpty ? 'منتج' : title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style:
                      const TextStyle(fontWeight: FontWeight.w600, fontSize: 12.5),
                ),
              ),
              if (price.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  child: Text(
                    price,
                    style: TextStyle(
                      fontSize: 12,
                      color: Colors.green[700],
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              const Spacer(),
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.chat_bubble_outline, size: 16),
                  label:
                      const Text('مراسلة البائع', style: TextStyle(fontSize: 12)),
                  onPressed: () => _messageSeller(product),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final prov = context.watch<ProductProvider>();
    final user = context.watch<UserProvider>();

    // تطبيق ترشيح الاسم محليًا فوق نتائج المزوّد
    final all = prov.items;
    final filtered = (_q.trim().isEmpty)
        ? all
        : all
            .where((p) => _pTitle(p).toLowerCase().contains(_q.toLowerCase()))
            .toList();

    // ✅ Prefetch لصور النتائج الظاهرة (مرّة واحدة لكل رابط)
    for (final p in filtered) {
      final url = _pImage(p);
      if (url != null && url.isNotEmpty && !_prefetched.contains(url)) {
        _prefetched.add(url);
        MediaCache.I.prefetchImage(url);
      }
    }

    final showOfflineBanner = prov.error != null && prov.items.isNotEmpty;

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          // عنوان Market أعلى اليمين
          centerTitle: false,
          automaticallyImplyLeading: false,
          titleSpacing: 0,
          title: Align(
            alignment: Alignment.centerRight,
            child: Text(
              'Market',
              style: Theme.of(context)
                  .textTheme
                  .titleLarge
                  ?.copyWith(fontWeight: FontWeight.w700),
            ),
          ),
          // لا أزرار إضافية (حول/مراسلة/أدمن)
        ),

        // زر إضافة منتج يظهر للجميع (أدمن وغير أدمن)
        floatingActionButton: FloatingActionButton.extended(
          onPressed: () async {
            final changed = await Navigator.of(context).push<bool>(
              MaterialPageRoute(builder: (_) => const AddProductPage()),
            );
            if (changed == true && mounted) prov.refresh();
          },
          icon: const Icon(Icons.add),
          label: const Text('إضافة منتج'),
        ),

        body: Column(
          children: [
            // فلاتر الفئات
            SizedBox(
              height: 56,
              child: ListView.separated(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                scrollDirection: Axis.horizontal,
                itemBuilder: (_, i) {
                  final c = kCategories[i];
                  final selected = (prov.selectedCategory == c);
                  return ChoiceChip(
                    label: Text(c),
                    selected: selected,
                    onSelected: (_) =>
                        context.read<ProductProvider>().setCategory(c),
                  );
                },
                separatorBuilder: (_, __) => const SizedBox(width: 8),
                itemCount: kCategories.length,
              ),
            ),

            // شارة أوفلاين صغيرة عند وجود كاش + خطأ شبكة
            if (showOfflineBanner)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.surfaceVariant,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.wifi_off),
                      const SizedBox(width: 8),
                      const Expanded(
                        child: Text('أنت أوفلاين — نعرض آخر نتائج محفوظة'),
                      ),
                      TextButton(
                        onPressed: () => context.read<ProductProvider>().refresh(),
                        child: const Text('إعادة المحاولة'),
                      ),
                    ],
                  ),
                ),
              ),

            // شبكة 3 أعمدة — بطاقات خفيفة بلا زر السلة + زر مراسلة
            Expanded(
              child: RefreshIndicator(
                onRefresh: () => context.read<ProductProvider>().refresh(),
                child: Builder(
                  builder: (_) {
                    // حالة الإقلاع: لو لا يوجد أي عناصر بعد والكائن يحمّل
                    if (prov.loading && prov.items.isEmpty) {
                      return const Center(child: CircularProgressIndicator());
                    }

                    // حالة فشل + لا يوجد كاش سابق
                    if (prov.error != null && filtered.isEmpty) {
                      return ListView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        children: [
                          const SizedBox(height: 80),
                          Icon(Icons.wifi_off,
                              size: 48,
                              color: Theme.of(context).colorScheme.primary),
                          const SizedBox(height: 12),
                          const Center(
                            child: Text(
                              'لا توجد منتجات محفوظة للعرض حالياً',
                              textAlign: TextAlign.center,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 24),
                            child: FilledButton.icon(
                              onPressed: () =>
                                  context.read<ProductProvider>().refresh(),
                              icon: const Icon(Icons.refresh),
                              label: const Text('إعادة المحاولة'),
                            ),
                          ),
                          const SizedBox(height: 40),
                        ],
                      );
                    }

                    // عرض الشبكة (من الشبكة أو من الكاش)
                    if (filtered.isEmpty) {
                      return ListView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        children: const [
                          SizedBox(height: 80),
                          Center(child: Text('لا توجد منتجات')),
                        ],
                      );
                    }

                    return GridView.builder(
                      controller: _scroll,
                      padding: const EdgeInsets.all(8),
                      gridDelegate:
                          const SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: _cols,
                        mainAxisSpacing: 8,
                        crossAxisSpacing: 8,
                        childAspectRatio: .62, // أصغر لتكثيف العرض
                      ),
                      itemCount: filtered.length,
                      itemBuilder: (ctx, i) => _miniProductTile(filtered[i]),
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }
}
