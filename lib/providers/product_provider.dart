// lib/providers/product_provider.dart

import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';
import 'package:mime/mime.dart';

class ProductProvider with ChangeNotifier {
  final supa = Supabase.instance.client;

  static const String _kProductsCache = 'products_cache_v1';

  bool _loading = false;
  String? _error;
  List<Map<String, dynamic>> _items = [];
  String _selectedCategory = 'الكل';

  bool get loading => _loading;
  String? get error => _error;
  List<Map<String, dynamic>> get items => _items;
  String get selectedCategory => _selectedCategory;

  // ===== Offline cache =====
  Future<void> hydrateFromCache() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_kProductsCache);
      if (raw != null && raw.isNotEmpty) {
        final list = (jsonDecode(raw) as List)
            .map<Map<String, dynamic>>((e) => Map<String, dynamic>.from(e as Map))
            .toList();
        _items = list;
        // لا نلمس _error/_loading هنا — عرض الكاش فقط
        notifyListeners();
      }
    } catch (_) {
      // تجاهل أي خطأ بالبارسينغ
    }
  }

  Future<void> _saveCache() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kProductsCache, jsonEncode(_items));
    } catch (_) {
      // تجاهل
    }
  }

  void setCategory(String category) {
    _selectedCategory = category;
    fetchProducts();
  }

  // ===== Helpers: اكتشاف أسماء الأعمدة =====
  String? _findKey(Map<String, dynamic> row, List<String> keys) {
    for (final k in keys) {
      if (row.containsKey(k)) return k;
    }
    return null;
  }

  String? idKeyOf(Map<String, dynamic> row) =>
      _findKey(row, const ['id', 'product_id', 'uuid']);

  String? nameKeyOf(Map<String, dynamic> row) =>
      _findKey(row, const ['name', 'title', 'product_name', 'label', 'caption']);

  String? priceKeyOf(Map<String, dynamic> row) =>
      _findKey(row, const ['price', 'price_iqd', 'amount', 'cost', 'final_price']);

  /// قد يكون حق الصورة مفردًا أو مصفوفة باسم 'images'
  String? imageKeyOf(Map<String, dynamic> row) =>
      _findKey(row, const ['images','image_url','image','img','photo','thumbnail','cover','path']);

  String? descKeyOf(Map<String, dynamic> row) =>
      _findKey(row, const ['description','details','desc','about']);

  String? categoryKeyOf(Map<String, dynamic> row) =>
      _findKey(row, const ['category','cat','type','section']);

  // ===== جلب المنتجات (Offline-First) مع فلترة الفئة =====
  Future<void> fetchProducts() async {
    // ✅ اعرض الكاش فورًا قبل أي طلب شبكة
    await hydrateFromCache();

    _loading = true;
    _error = null;
    notifyListeners();

    try {
      // 1) ابنِ الاستعلام
      var query = supa.from('products').select('*');

      // 2) فلترة الفئة
      String? catKey;
      if (_selectedCategory.isNotEmpty && _selectedCategory != 'الكل') {
        if (_items.isNotEmpty) {
          catKey = categoryKeyOf(_items.first);
        }
        if (catKey == null) {
          final probe =
              await supa.from('products').select('category,cat,type,section').limit(1);
          if (probe is List && probe.isNotEmpty) {
            catKey = categoryKeyOf(Map<String, dynamic>.from(probe.first));
          }
        }
        catKey ??= 'category';
        query = query.eq(catKey, _selectedCategory);
      }

      // 3) الترتيب
      List<dynamic> rows;
      try {
        rows = await query.order('created_at', ascending: false);
      } catch (_) {
        rows = await query.order('id', ascending: false);
      }

      // 4) تحويل
      var nextItems = List<Map<String, dynamic>>.from(
        rows.map((e) => Map<String, dynamic>.from(e as Map)),
      );

      // 5) فلترة احتياطية على العميل
      if (_selectedCategory.isNotEmpty && _selectedCategory != 'الكل') {
        nextItems = nextItems.where((row) {
          final key = categoryKeyOf(row) ?? 'category';
          final val = row[key];
          return val != null && val.toString().trim() == _selectedCategory;
        }).toList();
      }

      _items = nextItems;
      await _saveCache();
    } catch (e) {
      // لا نفرّغ العناصر — نبقي الكاش المعروض
      _error = e.toString();
    } finally {
      _loading = false;
      notifyListeners();
    }
  }

  Future<void> refresh() => fetchProducts();

  // ===== رفع الصور إلى Storage =====
  Future<String> uploadImageBytes(Uint8List bytes,
      {String? fileName, String bucket = 'products'}) async {
    final uuid = const Uuid().v4();
    final mime = lookupMimeType(fileName ?? '') ?? 'image/jpeg';
    final ext = _extFromMime(mime);
    final objectPath = 'uploads/$uuid$ext';

    await supa.storage.from(bucket).uploadBinary(
      objectPath,
      bytes,
      fileOptions: FileOptions(contentType: mime, upsert: true),
    );
    return objectPath;
  }

  Future<List<String>> uploadImages(List<Uint8List> list,
      {String bucket = 'products'}) async {
    final out = <String>[];
    for (int i = 0; i < list.length; i++) {
      out.add(await uploadImageBytes(list[i], fileName: 'img_$i', bucket: bucket));
    }
    return out;
  }

  String _extFromMime(String mime) {
    switch (mime) {
      case 'image/png':
        return '.png';
      case 'image/webp':
        return '.webp';
      case 'image/gif':
        return '.gif';
      default:
        return '.jpg';
    }
  }

  // ===== إضافة =====
  Future<void> addProduct({
    required String name,
    required String priceText,
    required String category,
    String? description,
    List<String>? imagePaths,
  }) async {
    Map<String, dynamic>? sample = _items.isNotEmpty ? _items.first : null;

    String nameKey = 'name';
    String priceKey = 'price';
    String imageKey = 'image_url';
    String descKey = 'description';
    String categoryKey = 'category';

    if (sample != null) {
      nameKey = nameKeyOf(sample) ?? nameKey;
      priceKey = priceKeyOf(sample) ?? priceKey;
      imageKey = imageKeyOf(sample) ?? imageKey;
      descKey = descKeyOf(sample) ?? descKey;
      categoryKey = categoryKeyOf(sample) ?? categoryKey;
    }

    final maybeNum = double.tryParse(priceText);

    final insert = <String, dynamic>{
      nameKey: name,
      priceKey: (maybeNum ?? priceText),
    };

    // أضف الفئة فقط إن كان العمود موجودًا فعلاً
    if (categoryKey.isNotEmpty) insert[categoryKey] = category;

    if (description != null && description.trim().isNotEmpty) {
      insert[descKey] = description.trim();
    }
    if (imagePaths != null && imagePaths.isNotEmpty) {
      if (imageKey == 'images') {
        insert[imageKey] = imagePaths;
      } else {
        insert[imageKey] = imagePaths.first;
      }
    }

    await supa.from('products').insert(insert);
    await refresh();
  }

  // ===== تحديث =====
  Future<void> updateProduct({
    required Map<String, dynamic> original,
    String? newName,
    String? newPriceText,
    String? newDesc,
    String? newCategory,
    List<String>? newImageStoragePaths,
  }) async {
    final idKey = idKeyOf(original);
    if (idKey == null) {
      throw 'لا يوجد عمود معرّف (id / product_id / uuid) لهذا الصف.';
    }
    final idVal = original[idKey];

    final Map<String, dynamic> patch = {};

    final nk = nameKeyOf(original);
    if (nk != null && newName != null) patch[nk] = newName;

    final pk = priceKeyOf(original);
    if (pk != null && newPriceText != null) {
      final oldVal = original[pk];
      final maybeNum = double.tryParse(newPriceText);
      patch[pk] = (oldVal is num && maybeNum != null) ? maybeNum : newPriceText;
    }

    final ck = categoryKeyOf(original) ?? 'category';
    if (newCategory != null) patch[ck] = newCategory;

    final dk = descKeyOf(original);
    if (dk != null && newDesc != null) patch[dk] = newDesc;

    final ik = imageKeyOf(original);
    if (ik != null && newImageStoragePaths != null) {
      patch[ik] = (ik == 'images')
          ? newImageStoragePaths
          : (newImageStoragePaths.isNotEmpty ? newImageStoragePaths.first : null);
    }

    if (patch.isEmpty) return;

    await supa.from('products').update(patch).eq(idKey, idVal);
    await refresh();
  }

  // ===== حذف =====
  Future<void> deleteProduct(Map<String, dynamic> product) async {
    final idKey = idKeyOf(product);
    if (idKey == null) {
      throw 'لا يوجد عمود معرّف (id / product_id / uuid) لهذا الصف.';
    }
    final idVal = product[idKey];
    await supa.from('products').delete().eq(idKey, idVal);
    await refresh();
  }
}
