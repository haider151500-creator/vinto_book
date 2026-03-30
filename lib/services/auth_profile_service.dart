import 'dart:typed_data';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:supabase_flutter/supabase_flutter.dart';
// على الموبايل فقط سنستخدم File
import 'dart:io' show File;

final supa = Supabase.instance.client;

class AuthProfileService {
  /// تسجيل مستخدم جديد + ميتاداتا أساسية + رفع الصورة (File على الموبايل أو Bytes على الويب)
  Future<User> signUpWithEmail({
    required String email,
    required String password,
    required String fullName,
    required String gender, // male | female | other
    String? bio,            // اختياري
    File? avatarFile,       // موبايل
    Uint8List? avatarBytes, // ويب
    String? avatarName,     // ويب (لاستخراج الامتداد/النوع)
  }) async {
    String? avatarUrl;

    final res = await supa.auth.signUp(
      email: email,
      password: password,
      data: {
        'full_name': fullName,
        'gender': gender,
        if (bio != null && bio.isNotEmpty) 'bio': bio,
      },
    );

    final user = res.user;
    if (user == null) {
      throw Exception('تم إرسال رابط التفعيل. افحص بريدك ثم سجّل الدخول لإكمال الملف.');
    }

    // ارفع الصورة إن توفرت
    if (supa.auth.currentSession != null && ((avatarFile != null) || (avatarBytes != null))) {
      avatarUrl = await _uploadAvatar(
        user.id,
        file: avatarFile,
        bytes: avatarBytes,
        filename: avatarName,
      );
      await supa.from('profiles').update({'avatar_url': avatarUrl}).eq('id', user.id);
    }

    // انتظر تواجد صف profile (ينشئه التريغر)
    await _waitForProfile(user.id);
    return user;
  }

  Future<void> signIn(String email, String password) =>
      supa.auth.signInWithPassword(email: email, password: password);

  Future<Map<String, dynamic>> getMyProfile() async {
    final uid = supa.auth.currentUser!.id;
    return await supa.from('profiles').select().eq('id', uid).single();
  }

  Future<void> updateMyProfile(Map<String, dynamic> patch) async {
    final uid = supa.auth.currentUser!.id;
    await supa.from('profiles').update(patch).eq('id', uid);
  }

  Future<void> signOut() => supa.auth.signOut();

  // ===== helpers =====
  Future<String> _uploadAvatar(
    String uid, {
    File? file,
    Uint8List? bytes,
    String? filename,
  }) async {
    final ext = _extFromName(filename) ?? (kIsWeb ? '.jpg' : (file != null && file.path.contains('.') ? '.' : '.jpg'));
    final path = 'users/$uid/avatar_$uid$ext';

    if (kIsWeb) {
      final data = bytes ?? Uint8List(0);
      await supa.storage.from('avatars').uploadBinary(
        path,
        data,
        fileOptions: FileOptions(
          upsert: true,
          contentType: _contentTypeFromName(filename) ?? 'image/jpeg',
        ),
      );
    } else {
      await supa.storage.from('avatars').upload(
        path,
        file!,
        fileOptions: FileOptions(upsert: true),
      );
    }
    return supa.storage.from('avatars').getPublicUrl(path);
  }

  String? _extFromName(String? name) {
    if (name == null) return null;
    final i = name.lastIndexOf('.');
    if (i < 0) return null;
    return name.substring(i);
  }

  String? _contentTypeFromName(String? name) {
    if (name == null) return null;
    final n = name.toLowerCase();
    if (n.endsWith('.png')) return 'image/png';
    if (n.endsWith('.webp')) return 'image/webp';
    if (n.endsWith('.gif')) return 'image/gif';
    return 'image/jpeg';
  }

  Future<void> _waitForProfile(String uid) async {
    for (var i = 0; i < 8; i++) {
      final rows = await supa.from('profiles').select('id').eq('id', uid);
      if (rows is List && rows.isNotEmpty) return;
      await Future.delayed(Duration(milliseconds: 200 * (i + 1)));
    }
  }
}
