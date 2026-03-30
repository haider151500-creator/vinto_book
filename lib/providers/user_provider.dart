import 'dart:math';
import 'package:flutter/material.dart';

class UserProvider with ChangeNotifier {
  // رقم الأدمن الوحيد الذي يستقبل الرسائل
  static const String adminPhone = '07813824203';

  String? _name;
  String? _phone;
  bool _isAdmin = false;
  bool _isVerified = false;

  // كود تحقق (نسخة تطويرية)
  String? _pendingOtp;

  String? get name => _name;
  String? get phone => _phone;
  bool get isAdmin => _isAdmin;
  bool get isVerified => _isVerified;
  bool get isRegistered =>
      (_name != null &&
          _name!.trim().isNotEmpty &&
          _phone != null &&
          _phone!.trim().isNotEmpty);

  void _applyIdentity({required String name, required String phone}) {
    _name = name.trim();
    _phone = phone.trim();
    _isAdmin = (_phone == adminPhone);
    notifyListeners();
  }

  void logout() {
    _name = null;
    _phone = null;
    _isAdmin = false;
    _isVerified = false;
    _pendingOtp = null;
    notifyListeners();
  }

  // ===== تدفّق التحقق =====
  String _generateOtp() {
    final r = Random();
    final n = 100000 + r.nextInt(900000);
    return n.toString();
  }

  Future<bool> _showOtpDialog(BuildContext context) async {
    final ctrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => AlertDialog(
        title: const Text('أدخل رمز التحقق'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('تم إرسال رمز التحقق إلى رقمك.'),
            const SizedBox(height: 8),
            // نسخة تطويرية: نظهر الرمز لتجربة سريعة
            Text(
              'نسخة تطويرية: الرمز هو $_pendingOtp',
              style: const TextStyle(color: Colors.teal),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: ctrl,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'رمز التحقق',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('تأكيد'),
          ),
        ],
      ),
    );
    if (ok == true) {
      if (ctrl.text.trim() == _pendingOtp) {
        _isVerified = true;
        _pendingOtp = null;
        notifyListeners();
        return true;
      }
    }
    return false;
  }

  /// يحفظ الاسم والرقم ثم يبدأ التحقق برمز OTP (نسخة تطويرية تعرض الرمز)
  Future<bool> registerAndVerify(
    BuildContext context, {
    required String name,
    required String phone,
  }) async {
    _applyIdentity(name: name, phone: phone);
    _isVerified = false;
    _pendingOtp = _generateOtp();
    return _showOtpDialog(context);
  }

  /// تأكيد قبل المراسلة/الطلب: يتأكد من التسجيل ثم التحقق
  Future<bool> ensureVerified(BuildContext context) async {
    if (!isRegistered) {
      final nameCtrl = TextEditingController();
      final phoneCtrl = TextEditingController();
      final ok = await showDialog<bool>(
        context: context,
        builder: (_) => AlertDialog(
          title: const Text('التسجيل مطلوب'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: nameCtrl,
                decoration: const InputDecoration(labelText: 'الاسم'),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: phoneCtrl,
                decoration: const InputDecoration(labelText: 'رقم الهاتف'),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('إلغاء'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('متابعة'),
            ),
          ],
        ),
      );
      if (ok == true) {
        return registerAndVerify(
          context,
          name: nameCtrl.text,
          phone: phoneCtrl.text,
        );
      }
      return false;
    }
    if (!_isVerified) {
      _pendingOtp = _generateOtp();
      return _showOtpDialog(context);
    }
    return true;
  }
}
