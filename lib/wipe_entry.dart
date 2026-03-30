import 'package:flutter/material.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'main.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Hive.initFlutter();
  if (!Hive.isBoxOpen('catalog')) { await Hive.openBox('catalog'); }
  await Hive.box('catalog').clear(); // حذف جميع المنتجات
  runApp(const MyApp());
}

