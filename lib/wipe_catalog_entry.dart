import 'package:flutter/material.dart';
import 'services/db/hive_boxes.dart';
import 'main.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Boxes.init();          // تهيئة الصناديق
  await Boxes.catalog.clear(); // حذف كل المنتجات فقط
  runApp(const MyApp());               // شغل التطبيق
}

