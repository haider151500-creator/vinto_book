// lib/debug_supabase_check.dart
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class SupabaseDoctor extends StatefulWidget {
  const SupabaseDoctor({super.key});

  @override
  State<SupabaseDoctor> createState() => _SupabaseDoctorState();
}

class _SupabaseDoctorState extends State<SupabaseDoctor> {
  final supa = Supabase.instance.client;

  String status = "جاري الفحص...";
  Color color = Colors.grey;
  Map<String, dynamic>? sampleRow;
  int count = 0;
  List<String> warnings = [];

  Future<void> runChecks() async {
    try {
      // 1) التأكد من التهيئة
      if (supa.auth.currentSession == null) {
        // حتى لو ماكو جلسة، التهيئة تصير — الأهم إن الـ client شغّال
      }
      if (supa.restUrl.isEmpty || !supa.restUrl.contains(".supabase.co")) {
        throw "Supabase لم يُهيَّأ بشكل صحيح (restUrl فارغ).";
      }

      // 2) جلب قراءة المنتجات
      // غيّر اسم الجدول/الأعمدة بحسب جدولك الفعلي
      // أمثلة أعمدة شائعة: name, price, image_url, created_at
      final rows = await supa
          .from('products')
          .select("id, name, price, image_url")
          .limit(1);

      // 3) عدّ السجلات (يعتمد على سياسة RLS — إن احتجت، فعّل count: exact)
      final countResp = await supa
          .from('products')
          .select("id", const FetchOptions(count: CountOption.exact));
      count = countResp.count ?? rows.length;

      if (rows is List && rows.isNotEmpty) {
        sampleRow = Map<String, dynamic>.from(rows.first);

        // 4) تحذيرات أعمدة ناقصة
        for (final col in ["name", "price", "image_url"]) {
          if (!sampleRow!.containsKey(col)) {
            warnings.add("العمود '$col' غير موجود في products.");
          }
        }

        status = "✔ الربط ناجح والبيانات وصلت من Supabase (products: $count)";
        color = Colors.green;
      } else {
        status =
            "⚠️ الاتصال تم، لكن جدول products لا يرجّع بيانات. تأكد من وجود سجلات و/أو سياسات RLS.";
        color = Colors.orange;
      }
    } catch (e) {
      status = "❌ فشل الفحص: $e";
      color = Colors.red;
    }
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    Future.microtask(runChecks);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text("Supabase Doctor")),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(status, style: TextStyle(fontSize: 16, color: color)),
                const SizedBox(height: 12),
                Text("عدد المنتجات: $count"),
                const SizedBox(height: 12),
                if (sampleRow != null) ...[
                  const Text("عينة صف من Supabase:"),
                  const SizedBox(height: 6),
                  Text(sampleRow.toString()),
                ],
                if (warnings.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  const Text("تحذيرات بنية الأعمدة:"),
                  ...warnings.map((w) => Text("• $w")),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
