class Profile {
  final String id;
  final String? fullName;
  final String? gender; // male | female | other
  final String? bio;
  final String? avatarUrl;

  Profile({
    required this.id,
    this.fullName,
    this.gender,
    this.bio,
    this.avatarUrl,
  });

  factory Profile.fromJson(Map<String, dynamic> j) => Profile(
        id: j['id'] as String,
        fullName: j['full_name'] as String?,
        gender: j['gender'] as String?,
        bio: j['bio'] as String?,
        avatarUrl: j['avatar_url'] as String?,
      );
}

