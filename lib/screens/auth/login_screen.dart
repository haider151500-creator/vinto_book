import "package:flutter/material.dart";
import "../../services/db/hive_boxes.dart";
import "../home_screen.dart"; // للعودة للرئيسية بعد تسجيل الدخول
import "../../services/utils/strings.dart";

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});
  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) { _showAbout(); });
  }

    void _showAbout() {
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        title: Text("حول التطبيق"),
        content: Text("المطور: حيدر الزبيدي\nالهاتف: 07813824203"),
      ),
    );
  }
  final _user = TextEditingController();
  final _pass = TextEditingController();
  final _form = GlobalKey<FormState>();

  void _login() {
    if (!_form.currentState!.validate()) return;
    // حفظ توكن وهمي محليا
    Boxes.auth.put('token', 'local-token');
    Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => const HomeScreen()));
  }

  @override
  void dispose() { _user.dispose(); _pass.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(T.of(context, 'login'))),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            TextFormField(
              controller: _user,
              decoration: const InputDecoration(labelText: "اسم المستخدم"),
              validator: (v) => (v==null||v.trim().isEmpty) ? "مطلوب" : null,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _pass,
              obscureText: true,
              decoration: const InputDecoration(labelText: "كلمة المرور"),
              validator: (v) => (v==null||v.trim().isEmpty) ? "مطلوب" : null,
            ),
            const SizedBox(height: 16),
            FilledButton.icon(onPressed: _login, icon: const Icon(Icons.login), label: Text(T.of(context,'login'))),
          ],
        ),
      ),
    );
  }
}





