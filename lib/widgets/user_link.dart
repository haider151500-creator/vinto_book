// lib/widgets/user_link.dart
//
// UserLink — عنصر رابط للمستخدم مع صورة + اسم، مع حلقة القصة (Story Ring) اختيارية.
// - يعرض الاسم دائمًا مع Fallback "مستخدم" إذا كان فارغ.
// - يعرض الأفاتار أو أيقونة بديلة عند عدم وجود صورة.
// - حلقة القصة: إطار متدرج للأحداث العامة، أحمر للأصدقاء فقط.
// - قابل للتخصيص: كثافة، نصف قطر، حركة Hero، نمط النص.

import 'package:flutter/material.dart';
import '../utils/nav.dart';
import '../services/story_service.dart';

class UserLink extends StatelessWidget {
  final String userId;
  final String? name;
  final String? avatarUrl;

  /// أظهر الاسم بجانب الصورة أم لا (لو false يعرض الأفاتار فقط).
  final bool showName;

  /// نسخة مضغوطة بصريًا (تصغير المقاسات والمسافات).
  final bool dense;

  /// إجراء مخصّص عند الضغط. إن تُرك null سيتم فتح الملف الشخصي عبر openProfile.
  final VoidCallback? onTap;

  /// نصف قطر الأفاتار. إن تُرك null سيُستخدم 14 عند dense وإلا 20.
  final double? avatarRadius;

  /// نمط النص الاختياري للاسم. إن تُرك null سيُستخدم bodySmall عند dense وإلا الافتراضي.
  final TextStyle? textStyle;

  /// عرض حلقة القصة حول الصورة (عام/أصدقاء) إن وُجدت قصص غير منتهية.
  final bool showStoryRing;

  /// تفعيل حركة Hero على الأفاتار. اتركها null لتعطيلها.
  final Object? heroTag;

  const UserLink({
    super.key,
    required this.userId,
    this.name,
    this.avatarUrl,
    this.showName = true,
    this.dense = false,
    this.onTap,
    this.avatarRadius,
    this.textStyle,
    this.showStoryRing = true,
    this.heroTag,
  });

  @override
  Widget build(BuildContext context) {
    final String displayName =
        (name == null || name!.trim().isEmpty) ? 'مستخدم' : name!.trim();

    final double r = avatarRadius ?? (dense ? 14 : 20);

    final TextStyle? resolvedStyle =
        textStyle ?? (dense ? Theme.of(context).textTheme.bodySmall : null);

    final bool isAscii = RegExp(r'^[\x00-\x7F]+$').hasMatch(displayName);
    final nameLabel = Flexible(
      child: Text(
        displayName,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: resolvedStyle,
        textDirection: isAscii ? TextDirection.ltr : TextDirection.rtl,
      ),
    );

    Widget baseAvatar = CircleAvatar(
      radius: r,
      backgroundColor: Colors.grey.shade200,
      backgroundImage: (avatarUrl != null && avatarUrl!.trim().isNotEmpty)
          ? NetworkImage(avatarUrl!)
          : null,
      child: (avatarUrl == null || avatarUrl!.trim().isEmpty)
          ? Icon(Icons.person, size: dense ? 16 : 20, color: Colors.grey)
          : null,
    );

    if (heroTag != null) {
      baseAvatar = Hero(tag: heroTag!, child: baseAvatar);
    }

    // نبني الأفاتار مع حلقة القصة (إن فعّلناها)
    Widget avatarWithRing;
    if (!showStoryRing) {
      avatarWithRing = baseAvatar;
    } else {
      avatarWithRing = FutureBuilder<(bool hasPublic, bool hasFriendsOnly)>(
        future: StoryService().storyRingFlags(userId),
        builder: (context, snap) {
          bool hasPublic = false;
          bool hasFriendsOnly = false;
          if (snap.hasData) {
            hasPublic = snap.data!.$1;
            hasFriendsOnly = snap.data!.$2;
          }

          BoxDecoration deco;
          if (hasPublic) {
            deco = const BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(colors: [Colors.green, Colors.red]),
            );
          } else if (hasFriendsOnly) {
            deco = BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: Colors.red, width: 3),
            );
          } else {
            deco = BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white, width: 2),
            );
          }

          return Container(
            padding: const EdgeInsets.all(3),
            decoration: deco,
            child: baseAvatar,
          );
        },
      );
    }

    final Widget content = showName
        ? Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              avatarWithRing,
              const SizedBox(width: 8),
              nameLabel,
            ],
          )
        : avatarWithRing;

    return Semantics(
      button: true,
      label: 'افتح الملف الشخصي: $displayName',
      child: InkWell(
        onTap: onTap ?? () => openProfile(context, userId),
        mouseCursor: SystemMouseCursors.click,
        borderRadius: BorderRadius.circular(999),
        child: Tooltip(
          message: displayName,
          waitDuration: const Duration(milliseconds: 350),
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: dense ? 4 : 6,
              vertical: dense ? 2 : 4,
            ),
            child: content,
          ),
        ),
      ),
    );
  }
}
