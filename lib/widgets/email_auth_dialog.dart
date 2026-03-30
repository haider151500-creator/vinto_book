import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

Future<bool> showEmailAuthDialog(BuildContext context) async {
  final formKey = GlobalKey<FormState>();
  final email = TextEditingController();
  final pass = TextEditingController();
  bool isLogin = true;
  bool busy = false;
  String? error;

  bool? result = await showDialog<bool>(
    context: context,
    barrierDismissible: !busy,
    builder: (ctx) {
      return StatefulBuilder(builder: (ctx, setSt) {
        Future<void> submit() async {
          if (!formKey.currentState!.validate()) return;
          setSt(() {
            busy = true;
            error = null;
          });
          try {
            final supa = Supabase.instance.client;
            if (isLogin) {
              await supa.auth.signInWithPassword(
                email: email.text.trim(),
                password: pass.text,
              );
            } else {
              await supa.auth.signUp(
                email: email.text.trim(),
                password: pass.text,
              );
            }
            Navigator.of(ctx).pop(true);
          } on AuthApiException catch (e) {
            setSt(() => error = e.message);
          } catch (e) {
            setSt(() => error = 'ط­ط¯ط« ط®ط·ط£ ط؛ظٹط± ظ…طھظˆظ‚ط¹: $e');
          } finally {
            setSt(() => busy = false);
          }
        }

        return AlertDialog(
          title: Text(isLogin ? 'طھط³ط¬ظٹظ„ ط§ظ„ط¯ط®ظˆظ„' : 'ط¥ظ†ط´ط§ط، ط­ط³ط§ط¨'),
          content: Form(
            key: formKey,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextFormField(
                controller: email,
                keyboardType: TextInputType.emailAddress,
                decoration: const InputDecoration(labelText: 'ط§ظ„ط¨ط±ظٹط¯ ط§ظ„ط¥ظ„ظƒطھط±ظˆظ†ظٹ'),
                validator: (v) {
                  final s = (v ?? '').trim();
                  if (s.isEmpty) return 'ط§ظ„ط¨ط±ظٹط¯ ظ…ط·ظ„ظˆط¨';
                  final ok = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(s);
                  if (!ok) return 'طµظٹط؛ط© ط¨ط±ظٹط¯ ط؛ظٹط± طµط§ظ„ط­ط©';
                  return null;
                },
                enabled: !busy,
              ),
              const SizedBox(height: 8),
              TextFormField(
                controller: pass,
                obscureText: true,
                decoration: const InputDecoration(labelText: 'ظƒظ„ظ…ط© ط§ظ„ظ…ط±ظˆط±'),
                validator: (v) {
                  final s = (v ?? '');
                  if (s.isEmpty) return 'ظƒظ„ظ…ط© ط§ظ„ظ…ط±ظˆط± ظ…ط·ظ„ظˆط¨ط©';
                  if (s.length < 6) return 'ط§ظ„ط­ط¯ ط§ظ„ط£ط¯ظ†ظ‰ 6 ط£ط­ط±ظپ';
                  return null;
                },
                enabled: !busy,
              ),
              if (error != null) ...[
                const SizedBox(height: 8),
                Text(error!, style: const TextStyle(color: Colors.red)),
              ],
            ]),
          ),
          actions: [
            TextButton(
              onPressed: busy ? null : () => Navigator.of(ctx).pop(false),
              child: const Text('ط¥ظ„ط؛ط§ط،'),
            ),
            TextButton(
              onPressed: busy
                  ? null
                  : () => setSt(() => isLogin = !isLogin),
              child: Text(isLogin ? 'ط£ظ†ط´ط¦ ط­ط³ط§ط¨ظ‹ط§' : 'ظ„ط¯ظٹظƒ ط­ط³ط§ط¨طں ط³ط¬ظ‘ظ„ ط§ظ„ط¯ط®ظˆظ„'),
            ),
            ElevatedButton(
              onPressed: busy ? null : submit,
              child: busy
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : Text(isLogin ? 'ط¯ط®ظˆظ„' : 'ط¥ظ†ط´ط§ط،'),
            ),
          ],
        );
      });
    },
  );

  return result == true;
}

