import "package:flutter/material.dart";
import "package:supabase_flutter/supabase_flutter.dart";
import "../supa_client.dart";
import "profile_setup_screen.dart";

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});
  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _email = TextEditingController();
  final _pass  = TextEditingController();
  bool _loading = false;

  @override
  void dispose() { _email.dispose(); _pass.dispose(); super.dispose(); }

  Future<void> _ensureProfileSetup() async {
    final sb = Supa.client;
    final uid = sb.auth.currentUser!.id;
    try {
      final data = await sb.from("profiles").select("id").eq("id", uid).maybeSingle();
      if (data == null) {
        if (!mounted) return;
        await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ProfileSetupScreen()));
      }
    } catch (_) {
      /* تجاهل — سنصلحها لاحقًا إن لزم */
    }
  }

  Future<void> _login() async {
    setState(() => _loading = true);
    try {
      final sb = Supa.client;
      await sb.auth.signInWithPassword(email: _email.text.trim(), password: _pass.text);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("تم تسجيل الدخول")));
      await _ensureProfileSetup();
    } on AuthException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text("خطأ غير متوقع: $e")));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text("تسجيل الدخول")),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          textDirection: TextDirection.rtl,
          children: [
            TextField(
              controller: _email,
              decoration: const InputDecoration(labelText: "البريد الإلكتروني"),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _pass,
              decoration: const InputDecoration(labelText: "كلمة المرور"),
              obscureText: true,
            ),
            const SizedBox(height: 20),
            FilledButton(
              onPressed: _loading ? null : _login,
              child: _loading
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Text("دخول"),
            ),
            const SizedBox(height: 12),
            TextButton(
              onPressed: () async {
                if (_email.text.trim().isEmpty) {
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("أدخل بريدك أولاً")));
                  return;
                }
                try {
                  await Supa.client.auth.resetPasswordForEmail(_email.text.trim());
                  if (!mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text("تم إرسال رابط/تعليمات الاستعادة")),
                  );
                } catch (e) {
                  if (!mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text("تعذر الإرسال: $e")));
                }
              },
              child: const Text("نسيت كلمة المرور"),
            ),
          ],
        ),
      ),
    );
  }
}
