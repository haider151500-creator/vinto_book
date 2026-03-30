import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/product_provider.dart';
import '../providers/user_provider.dart';
import '../widgets/product_card.dart';
import '../services/utils/constants.dart';
import 'admin/add_product.dart';
import 'messages_screen.dart';
import 'package:url_launcher/url_launcher.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  @override
  void initState() {
    super.initState();
    Future.microtask(() => context.read<ProductProvider>().fetchProducts());
  }

  void _showAbout() async {
    const devName = 'حيدر الزبيدي';
    const devPhone = '07813824203';
    final wa = Uri.parse('https://wa.me/9647813824203'); // 964 + الرقم بدون صفر

    showAboutDialog(
      context: context,
      applicationIcon: const Icon(Icons.info_outline),
      applicationName: 'السوق العالمي',
      applicationVersion: '1.0.0',
      children: [
        const SizedBox(height: 8),
        Text('$devName\n$devPhone', textAlign: TextAlign.center),
        const SizedBox(height: 12),
        Center(
          child: FilledButton.icon(
            onPressed: () => launchUrl(wa, mode: LaunchMode.externalApplication),
            // لا توجد أيقونة واتساب في Material Icons
            icon: const Icon(Icons.chat_bubble_outline),
            label: const Text('التواصل عبر واتساب'),
          ),
        ),
      ],
    );
  }

  Future<void> _adminLoginDialog() async {
    final userProv = context.read<UserProvider>();
    final phoneCtrl = TextEditingController(text: userProv.phone ?? '');

    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('وضع الأدمن'),
        content: TextField(
          controller: phoneCtrl,
          keyboardType: TextInputType.phone,
          decoration: const InputDecoration(labelText: 'أدخل رقم الأدمن'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('تأكيد')),
        ],
      ),
    );

    if (ok == true) {
      // ✅ استخدم تحقق OTP بدل register القديم
      final success = await userProv.registerAndVerify(
        context,
        name: userProv.name ?? 'أدمن',
        phone: phoneCtrl.text,
      );
      if (!mounted) return;
      if (success) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم ضبط وضع المستخدم')));
        setState(() {}); // لتحديث الأيقونة/الحالة
      } else {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('لم يتم التحقق')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final prov = context.watch<ProductProvider>();
    final user = context.watch<UserProvider>();

    return Scaffold(
      appBar: AppBar(
        title: const Text('السوق العالمي'),
        actions: [
          IconButton(onPressed: _showAbout, icon: const Icon(Icons.info_outline), tooltip: 'حول التطبيق'),
          IconButton(
            onPressed: _adminLoginDialog,
            icon: Icon(user.isAdmin ? Icons.verified_user : Icons.admin_panel_settings),
            tooltip: user.isAdmin ? 'أنت أدمن' : 'تفعيل وضع الأدمن',
          ),
          IconButton(
            tooltip: 'الرسائل',
            onPressed: () {
              Navigator.of(context).push(MaterialPageRoute(builder: (_) => const MessagesScreen()));
            },
            icon: const Icon(Icons.chat_bubble_outline),
          ),
        ],
      ),

      floatingActionButton: user.isAdmin
          ? FloatingActionButton.extended(
              onPressed: () async {
                final changed = await Navigator.of(context).push<bool>(
                  MaterialPageRoute(builder: (_) => const AddProductPage()),
                );
                if (changed == true && mounted) prov.refresh();
              },
              icon: const Icon(Icons.add),
              label: const Text('إضافة منتج'),
            )
          : null,

      body: Column(
        children: [
          // فلاتر الفئات
          SizedBox(
            height: 56,
            child: ListView.separated(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
              scrollDirection: Axis.horizontal,
              itemBuilder: (_, i) {
                final c = kCategories[i];
                final selected = (prov.selectedCategory == c);
                return ChoiceChip(
                  label: Text(c),
                  selected: selected,
                  onSelected: (_) => context.read<ProductProvider>().setCategory(c),
                );
              },
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemCount: kCategories.length,
            ),
          ),

          Expanded(
            child: Builder(
              builder: (_) {
                if (prov.loading) return const Center(child: CircularProgressIndicator());
                if (prov.error != null) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text('خطأ في الجلب:\n${prov.error}', textAlign: TextAlign.center),
                    ),
                  );
                }
                if (prov.items.isEmpty) return const Center(child: Text('لا توجد منتجات'));
                return GridView.builder(
                  padding: const EdgeInsets.all(8),
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 2, mainAxisSpacing: 8, crossAxisSpacing: 8, childAspectRatio: .72),
                  itemCount: prov.items.length,
                  itemBuilder: (ctx, i) => ProductCard(product: prov.items[i]),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

