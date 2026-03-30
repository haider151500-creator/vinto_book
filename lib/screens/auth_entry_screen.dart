import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class AuthEntryScreen extends StatefulWidget {
  const AuthEntryScreen({super.key});

  @override
  State<AuthEntryScreen> createState() => _AuthEntryScreenState();
}

class _AuthEntryScreenState extends State<AuthEntryScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tab;

  final _emailInCtrl = TextEditingController();
  final _passInCtrl  = TextEditingController();

  final _emailUpCtrl = TextEditingController();
  final _passUpCtrl  = TextEditingController();

  bool _busy = false;
  String? _err;

  @override
  void initState() {
    super.initState();
    _tab = TabController(length: 2, vsync: this);
  }

  @override
  void dispose() {
    _tab.dispose();
    _emailInCtrl.dispose();
    _passInCtrl.dispose();
    _emailUpCtrl.dispose();
    _passUpCtrl.dispose();
    super.dispose();
  }

  Future<void> _signIn() async {
    setState(() { _busy = true; _err = null; });
    try {
      await Supabase.instance.client.auth.signInWithPassword(
        email: _emailInCtrl.text.trim(),
        password: _passInCtrl.text,
      );
      // عند النجاح AuthGate سينقلك تلقائيًا إلى ProfileSetupFlow
    } on AuthException catch (e) {
      setState(() => _err = e.message);
    } catch (e) {
      setState(() => _err = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _signUp() async {
    setState(() { _busy = true; _err = null; });
    try {
      await Supabase.instance.client.auth.signUp(
        email: _emailUpCtrl.text.trim(),
        password: _passUpCtrl.text,
      );
      // أول مرة: ProfileSetupFlow سيطلب البيانات الشخصية ثم يفتح RootShell
    } on AuthException catch (e) {
      setState(() => _err = e.message);
    } catch (e) {
      setState(() => _err = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController( // <<< حل المشكلة
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('تسجيل الدخول / إنشاء حساب'),
          bottom: TabBar(
            controller: _tab, // <<< أضفنا الكنترولر
            tabs: const [
              Tab(text: 'تسجيل الدخول'),
              Tab(text: 'إنشاء حساب'),
            ],
          ),
        ),
        body: TabBarView(
          controller: _tab, // <<< وأيضًا هنا
          children: [
            // --- تبويب تسجيل الدخول ---
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: [
                  TextField(
                    controller: _emailInCtrl,
                    decoration: const InputDecoration(labelText: 'البريد الإلكتروني'),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _passInCtrl,
                    decoration: const InputDecoration(labelText: 'كلمة المرور'),
                    obscureText: true,
                  ),
                  const SizedBox(height: 20),
                  if (_err != null) Text(_err!, style: const TextStyle(color: Colors.red)),
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      onPressed: _busy ? null : _signIn,
                      child: _busy
                          ? const SizedBox(height: 18, width: 18, child: CircularProgressIndicator(strokeWidth: 2))
                          : const Text('دخول'),
                    ),
                  ),
                  // زر نصّي يحوّل لتبويب إنشاء الحساب
                  TextButton(
                    onPressed: () => _tab.animateTo(1),
                    child: const Text('ليس لدي حساب؟ إنشاء حساب'),
                  ),
                ],
              ),
            ),

            // --- تبويب إنشاء الحساب ---
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: [
                  TextField(
                    controller: _emailUpCtrl,
                    decoration: const InputDecoration(labelText: 'البريد الإلكتروني'),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _passUpCtrl,
                    decoration: const InputDecoration(labelText: 'كلمة المرور'),
                    obscureText: true,
                  ),
                  const SizedBox(height: 20),
                  if (_err != null) Text(_err!, style: const TextStyle(color: Colors.red)),
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      onPressed: _busy ? null : _signUp,
                      child: _busy
                          ? const SizedBox(height: 18, width: 18, child: CircularProgressIndicator(strokeWidth: 2))
                          : const Text('إنشاء حساب'),
                    ),
                  ),
                  TextButton(
                    onPressed: () => _tab.animateTo(0),
                    child: const Text('لدي حساب بالفعل؟ تسجيل الدخول'),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'بعد إنشاء الحساب لأول مرة سيتم توجيهك لإكمال البيانات الشخصية (الاسم إلزامي، الجنس والوصف اختياري).',
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

