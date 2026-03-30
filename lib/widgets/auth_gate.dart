import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../screens/auth_entry_screen.dart';

/// يعرض [child] إذا كان المستخدم مصادقًا.
/// إذا لا توجد جلسة → يعرض شاشة AuthEntryScreen (تسجيل دخول / إنشاء حساب).
class AuthGate extends StatefulWidget {
  final Widget child;
  const AuthGate({super.key, required this.child});

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  late final GoTrueClient _auth;

  @override
  void initState() {
    super.initState();
    _auth = Supabase.instance.client.auth;
  }

  @override
  Widget build(BuildContext context) {
    final session = _auth.currentSession;
    if (session != null) {
      return widget.child; // المستخدم مسجّل
    }

    // الاستماع لتغيرات الجلسة: عند تسجيل الدخول / إنشاء الحساب
    return StreamBuilder<AuthState>(
      stream: _auth.onAuthStateChange,
      builder: (context, snapshot) {
        final hasSession = _auth.currentSession != null;
        if (hasSession) return widget.child;
        return const AuthEntryScreen(); // شاشة تسجيل الدخول / إنشاء حساب
      },
    );
  }
}