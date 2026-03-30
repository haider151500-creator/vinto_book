import 'package:hive_flutter/hive_flutter.dart';

class Boxes {
  static late final Box auth;
  static late final Box cart;
  static late final Box favs;
  static late final Box catalog;

  static Future<void> init() async {
    await Hive.initFlutter();
    auth    = await _open('auth');
    cart    = await _open('cart');
    favs    = await _open('favs');
    catalog = await _open('catalog');
  }

  static Future<Box> _open(String name) async {
    return Hive.isBoxOpen(name) ? Hive.box(name) : await Hive.openBox(name);
  }
}
