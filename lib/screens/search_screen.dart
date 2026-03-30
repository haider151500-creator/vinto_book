import "dart:async";
import "package:flutter/material.dart";
import 'package:hive_flutter/hive_flutter.dart';
import "package:google_fonts/google_fonts.dart";
import "../widgets/app_background.dart";
import "../widgets/bottom_nav.dart";
import "../models/product.dart";
import "../widgets/product_card.dart";
import "../services/api/products_api.dart";
import "../services/db/hive_boxes.dart";
import "../services/utils/strings.dart";

import 'package:flutter_app/widgets/admin_product_card.dart';

class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key});
  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

enum _SortMode { newest, priceAsc, priceDesc, titleAsc }

class _SearchScreenState extends State<SearchScreen> {
  final _controller = TextEditingController();
  final _scrollController = ScrollController();
  Timer? _debounce;
  late final VoidCallback _catalogListener;

  List<Product> _api = [];
  bool _loadingApi = true;

  List<Product> _all = [];
  List<Product> _results = [];
  _SortMode _sort = _SortMode.newest;

  @override
  void initState() {
    super.initState();
    _fetchApi();
    _catalogListener = () => _refreshMerged();
    Boxes.catalog.listenable().addListener(_catalogListener);
    _controller.addListener(_onChange);

    // إغلاق لوحة المفاتيح تلقائيًا عند سحب القائمة
    _scrollController.addListener(() {
      if (_scrollController.position.userScrollDirection != ScrollDirection.idle) {
        FocusScope.of(context).unfocus();
      }
    });
  }

  @override
  void dispose() {
    Boxes.catalog.listenable().removeListener(_catalogListener);
    _controller.removeListener(_onChange);
    _controller.dispose();
    _scrollController.dispose();
    _debounce?.cancel();
    super.dispose();
  }

  void _onChange() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 250), () => _filter(_controller.text));
  }

  Future<void> _fetchApi() async {
    try {
      final api = await ProductsApi.fetch();
      if (!mounted) return;
      setState(() {
        _api = api;
        _loadingApi = false;
      });
      _refreshMerged();
    } catch (_) {
      if (!mounted) return;
      setState(() => _loadingApi = false);
      // نتجاهل الخطأ بصمت — سيبقى المحلي ظاهر
    }
  }

  List<Product> _locals() {
    final list = <Product>[];
    for (final v in Boxes.catalog.values) {
      if (v is Map) {
        try {
          list.add(Product.fromJson(Map<String, dynamic>.from(v)));
        } catch (_) {}
      }
    }
    int asInt(String s) => int.tryParse(s) ?? 0;
    list.sort((a, b) => asInt(b.id).compareTo(asInt(a.id))); // الأحدث أولاً
    return list;
  }

  void _refreshMerged() {
    final locals = _locals();
    final ids = locals.map((e) => e.id).toSet();
    final rest = _api.where((p) => !ids.contains(p.id)).toList();
    _all = [...locals, ...rest];
    _filter(_controller.text, rebuild: true);
  }

  num _priceOf(Product p) {
    // نحاول قراءة الحقل "price" إن وجد داخل الموديل (تجنّبًا لأي null)
    try {
      final dynamic v = (p as dynamic).price;
      if (v is num) return v;
      if (v is String) return num.tryParse(v) ?? -1;
    } catch (_) {}
    return -1; // يجعل عناصر بلا سعر تذهب للنهاية في الفرز بالسعر
  }

  void _applySort(List<Product> list) {
    switch (_sort) {
      case _SortMode.newest:
        int asInt(String s) => int.tryParse(s) ?? 0;
        list.sort((a, b) => asInt(b.id).compareTo(asInt(a.id)));
        break;
      case _SortMode.priceAsc:
        list.sort((a, b) => _priceOf(a).compareTo(_priceOf(b)));
        break;
      case _SortMode.priceDesc:
        list.sort((a, b) => _priceOf(b).compareTo(_priceOf(a)));
        break;
      case _SortMode.titleAsc:
        list.sort((a, b) => (a.title ?? '').toLowerCase().compareTo((b.title ?? '').toLowerCase()));
        break;
    }
  }

  void _filter(String q, {bool rebuild = false}) {
    final query = q.trim().toLowerCase();
    List<Product> out;
    if (query.isEmpty) {
      out = List<Product>.from(_all);
    } else {
      final tokens = query.split(RegExp(r"\s+")).where((e) => e.isNotEmpty).toList();
      bool match(Product p) {
        final hay = "${p.title ?? ''} ${p.category ?? ''} ${p.description ?? ''}".toLowerCase();
        for (final t in tokens) {
          if (!hay.contains(t)) return false;
        }
        return true;
      }
      out = _all.where(match).toList();
    }

    _applySort(out);
    setState(() => _results = out);
  }

  Future<void> _pullRefresh() async {
    await _fetchApi();
  }

  PopupMenuButton<_SortMode> _sortMenu() {
    String label(_SortMode s) {
      switch (s) {
        case _SortMode.newest:
          return "الأحدث";
        case _SortMode.priceAsc:
          return "السعر: من الأرخص";
        case _SortMode.priceDesc:
          return "السعر: من الأغلى";
        case _SortMode.titleAsc:
          return "الاسم: أ-ي";
      }
    }

    return PopupMenuButton<_SortMode>(
      tooltip: "فرز",
      onSelected: (mode) {
        setState(() => _sort = mode);
        _filter(_controller.text, rebuild: true);
      },
      itemBuilder: (_) => [
        for (final m in _SortMode.values)
          CheckedPopupMenuItem<_SortMode>(
            value: m,
            checked: _sort == m,
            child: Text(label(m)),
          ),
      ],
      icon: const Icon(Icons.sort),
    );
  }

  @override
  Widget build(BuildContext context) {
    final body = (_loadingApi && _all.isEmpty)
        ? const Center(child: CircularProgressIndicator())
        : Column(
            children: [
              Padding(
                padding: const EdgeInsets.all(12),
                child: TextField(
                  controller: _controller,
                  textInputAction: TextInputAction.search,
                  onSubmitted: (_) => _filter(_controller.text),
                  style: GoogleFonts.tajawal(letterSpacing: 0),
                  decoration: InputDecoration(
                    hintText: "ابحث باسم المنتج أو الفئة أو الوصف...",
                    hintStyle: GoogleFonts.tajawal(letterSpacing: 0, fontSize: 14),
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: _controller.text.isEmpty
                        ? null
                        : IconButton(
                            icon: const Icon(Icons.clear),
                            onPressed: () {
                              _controller.clear();
                              _filter("");
                            },
                          ),
                    filled: true,
                    fillColor: Colors.white.withOpacity(0.9),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                ),
              ),
              if (_controller.text.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: Text(
                      "النتائج: ${_results.length}",
                      style: const TextStyle(color: Colors.black, fontWeight: FontWeight.w600),
                    ),
                  ),
                ),
              Expanded(
                child: RefreshIndicator(
                  onRefresh: _pullRefresh,
                  child: _results.isEmpty
                      ? ListView(
                          controller: _scrollController,
                          children: [
                            const SizedBox(height: 80),
                            Icon(
                              _controller.text.isEmpty ? Icons.search : Icons.search_off,
                              size: 40,
                              color: Colors.black54,
                            ),
                            const SizedBox(height: 12),
                            Text(
                              _controller.text.isEmpty ? "ابدأ بالبحث…" : "لا نتائج",
                              textAlign: TextAlign.center,
                              style: const TextStyle(color: Colors.black, fontWeight: FontWeight.w600),
                            ),
                            const SizedBox(height: 80),
                          ],
                        )
                      : Padding(
                          padding: const EdgeInsets.all(12),
                          child: GridView.builder(
                            controller: _scrollController,
                            itemCount: _results.length,
                            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: 2,
                              mainAxisSpacing: 12,
                              crossAxisSpacing: 12,
                              childAspectRatio: 0.56,
                            ),
                            itemBuilder: (context, i) => AdminProductCard(product: _results[i]),
                          ),
                        ),
                ),
              ),
            ],
          );

    return AppBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          title: Text(T.of(context, "search")),
          backgroundColor: Colors.transparent,
          elevation: 0,
          actions: [
            _sortMenu(),
          ],
        ),
        bottomNavigationBar: const BottomNav(currentIndex: 1),
        body: body,
      ),
    );
  }
}
