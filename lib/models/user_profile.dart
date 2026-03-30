import 'package:flutter/foundation.dart';

@immutable
class UserProfile {
  final String id;
  final String name;
  final String? avatarUrl;
  final String? email;
  final String? phone;

  const UserProfile({
    required this.id,
    required this.name,
    this.avatarUrl,
    this.email,
    this.phone,
  });

  factory UserProfile.fromMap(Map<String, dynamic> m) {
    return UserProfile(
      id: m['id'] as String,
      name: (m['name'] as String?)?.trim().isNotEmpty == true
          ? m['name'] as String
          : 'مستخدم',
      avatarUrl: m['avatar_url'] as String?,
      email: m['email'] as String?,
      phone: m['phone'] as String?,
    );
  }

  Map<String, dynamic> toMap() => {
        'id': id,
        'name': name,
        'avatar_url': avatarUrl,
        'email': email,
        'phone': phone,
      };
}
