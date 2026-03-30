import 'package:flutter/material.dart';
import '../screens/home_screen.dart';
import '../screens/search_screen.dart';
import '../screens/favorites_screen.dart';
import '../screens/cart_screen.dart';
import 'cart_badge_icon.dart';


import '../screens/posts/posts_screen.dart';
class BottomNav extends StatelessWidget {
  final int currentIndex;
  const BottomNav({super.key, required this.currentIndex});

  void _go(BuildContext context, int i) {
    if (i == currentIndex) return;
    Widget page;
    switch (i) {
      case 0: page = const HomeScreen(); break;
      case 1: page = const SearchScreen(); break;
      case 2: page = const FavoritesScreen(); break;
      case 3: page = const PostsScreen(); break;
      default: page = const HomeScreen();
    }
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => page),
      (route) => false,
    );
  }

  @override
  Widget build(BuildContext context) {
    return BottomNavigationBar(
      currentIndex: currentIndex,
      onTap: (i) => _go(context, i),
      type: BottomNavigationBarType.fixed,
      items: const [
        BottomNavigationBarItem(icon: Icon(Icons.home), label: 'الرئيسية'),
        BottomNavigationBarItem(icon: Icon(Icons.search), label: 'بحث'),
        BottomNavigationBarItem(icon: Icon(Icons.favorite), label: 'المفضلة'),
        BottomNavigationBarItem(icon: CartBadgeIcon(), label: 'المنشورات'),
      ],
    );
  }
}



