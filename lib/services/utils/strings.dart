import "package:flutter/material.dart";

class T {
  static const Map<String, String> _ar = {
    "home": "الرئيسية",
    "search": "بحث",
    "cart": "السلة",
    "favorites": "المفضلة",
    "no_results": "لا توجد نتائج",
    "add_to_cart": "أضف إلى السلة",
    "total": "الإجمالي",
    "empty_cart": "سلة المشتريات فارغة",
    "logout": "تسجيل الخروج",
    "price": "السعر",
    "admin_on": "تم تفعيل وضع الأدمن",
    "admin_off": "تم إيقاف وضع الأدمن",
    "choose_category": "اختر الفئة",
    "save_product": "حفظ المنتج",
  };

  static const Map<String, String> _en = {
    "home": "Home",
    "search": "Search",
    "cart": "Cart",
    "favorites": "Favorites",
    "no_results": "No results",
    "add_to_cart": "Add to cart",
    "total": "Total",
    "empty_cart": "Cart is empty",
    "logout": "Logout",
    "price": "Price",
    "admin_on": "Admin mode enabled",
    "admin_off": "Admin mode disabled",
    "choose_category": "Choose category",
    "save_product": "Save product",
  };

  static String of(BuildContext context, String key) {
    final lang = Localizations.localeOf(context).languageCode;
    final dict = (lang == "ar") ? _ar : _en;
    return dict[key] ?? key;
  }
}



