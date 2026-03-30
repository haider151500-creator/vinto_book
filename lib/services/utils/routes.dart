// lib/core/routes/app_routes.dart
import 'package:flutter/material.dart';

// استيراد الشاشات
import '../../screens/posts/posts_screen.dart';
import '../../screens/posts/post_details_screen.dart';
import '../../screens/friends/friend_requests_screen.dart';
import '../../screens/posts/post_views_screen.dart';
import '../../screens/reels/reel_views_screen.dart';
import '../../screens/comments/comments_screen.dart';
import '../../screens/messages/messages_screen.dart';
import '../../screens/profile/profile_screen.dart';
import '../../screens/profile/profile_settings_screen.dart';
import '../../screens/notifications_screen.dart';
import '../../screens/saved_posts_screen.dart';
import '../../screens/story_viewer_screen.dart';
import '../../screens/reels/reels_page.dart';
import '../../screens/reels/reel_uploader.dart';
import '../../screens/reels/reels_comments_screen.dart';
import '../../widgets/voice_settings_panel.dart';

class AppRoutes {
  // 🔹 ثوابت المسارات - لسهولة الاستخدام والتعديل
  static const String posts = '/posts';
  static const String postDetails = '/post-details';
  static const String friendRequests = '/friends/requests';
  static const String postViews = '/posts/views';
  static const String postViewsAlt = '/post/views';
  static const String reelViews = '/reels/views';
  static const String reelViewsAlt = '/reel/viewers';
  static const String comments = '/posts/comments'; // ✅ مسار التعليقات الرئيسي
  static const String commentsAlt = '/post/comments'; // مسار بديل
  static const String messages = '/messages';
  static const String profile = '/profile';
  static const String profileAlt = '/profiles';
  static const String profileSettings = '/profile/settings';
  static const String notifications = '/notifications';
  static const String saved = '/saved';
  static const String storyViewer = '/story_viewer';
  static const String reels = '/reels';
  static const String reelsUpload = '/reels/upload';
  static const String reelsComments = '/reels/comments';
  static const String voiceSettings = '/voice_settings';

  // 🔹 خريطة المسارات الرئيسية
  static Map<String, WidgetBuilder> get routes => {
    // المسارات الأساسية
    posts: (_) => const PostsScreen(),
    friendRequests: (_) => const FriendRequestsScreen(),
    
    // مسارات المشاهدات
    postViews: (_) => const PostViewsScreen(),
    postViewsAlt: (_) => const PostViewsScreen(), // مسار بديل
    
    // مسارات مشاهدات الريل
    reelViews: (_) => const ReelViewsScreen(),
    reelViewsAlt: (_) => const ReelViewsScreen(), // مسار بديل
    
    // مسارات التعليقات
    comments: (_) => const CommentsScreen(), // ✅ مسار التعليقات الرئيسي
    commentsAlt: (_) => const CommentsScreen(), // مسار بديل
    
    // مسار الرسائل
    messages: (_) => const MessagesScreen(),
    
    // مسارات الملف الشخصي
    profile: (_) => const ProfileScreen(),
    profileAlt: (_) => const ProfileScreen(), // مسار بديل
    profileSettings: (_) => const ProfileSettingsScreen(),
    
    // مسارات إضافية
    notifications: (_) => const NotificationsScreen(),
    saved: (_) => const SavedPostsScreen(),
    storyViewer: (_) => const StoryViewerScreen(),
    reels: (_) => const ReelsPage(),
    reelsUpload: (_) => ReelUploaderScreen(),
    reelsComments: (_) => const ReelsCommentsScreen(),
    voiceSettings: (_) => Scaffold(
      appBar: AppBar(title: const Text('إعدادات المساعد الصوتي')),
      body: const VoiceSettingsPanel(),
    ),
  };

  // 🔹 دوال مساعدة للتنقل

  /// التنقل إلى شاشة معينة مع إمكانية تمرير معاملات
  static Future<T?> pushNamed<T extends Object?>(
    BuildContext context,
    String routeName, {
    Object? arguments,
  }) {
    return Navigator.of(context).pushNamed<T>(
      routeName,
      arguments: arguments,
    );
  }

  /// التنقل إلى شاشة معينة مع استبدال الشاشة الحالية
  static Future<T?> pushReplacementNamed<T extends Object?, TO extends Object?>(
    BuildContext context,
    String routeName, {
    Object? arguments,
  }) {
    return Navigator.of(context).pushReplacementNamed<T, TO>(
      routeName,
      arguments: arguments,
    );
  }

  /// التنقل إلى شاشة معينة ومسح كل الشاشات السابقة
  static Future<T?> pushNamedAndRemoveUntil<T extends Object?>(
    BuildContext context,
    String routeName, {
    Object? arguments,
    bool Function(Route<dynamic>)? predicate,
  }) {
    return Navigator.of(context).pushNamedAndRemoveUntil<T>(
      routeName,
      predicate ?? (route) => false,
      arguments: arguments,
    );
  }

  /// العودة إلى الشاشة السابقة
  static void pop<T extends Object?>(
    BuildContext context, [
    T? result,
  ]) {
    if (Navigator.canPop(context)) {
      Navigator.of(context).pop<T>(result);
    }
  }

  /// التحقق من إمكانية العودة
  static bool canPop(BuildContext context) {
    return Navigator.of(context).canPop();
  }

  /// العودة إلى الشاشة السابقة أو الخروج من التطبيق
  static void maybePop<T extends Object?>(
    BuildContext context, [
    T? result,
  ]) {
    Navigator.of(context).maybePop<T>(result);
  }
}

// 🔹 إضافة extension لتسهيل الاستخدام في الكود
extension AppRoutesExtension on BuildContext {
  /// التنقل إلى شاشة المنشورات
  Future<T?> toPosts<T extends Object?>() {
    return AppRoutes.pushNamed<T>(
      this,
      AppRoutes.posts,
    );
  }

  /// التنقل إلى شاشة تفاصيل المنشور
  Future<T?> toPostDetails<T extends Object?>({
    required String postId,
  }) {
    return AppRoutes.pushNamed<T>(
      this,
      AppRoutes.postDetails,
      arguments: postId,
    );
  }

  /// التنقل إلى شاشة المشاهدات لمنشور
  Future<T?> toPostViews<T extends Object?>({
    required String postId,
  }) {
    return AppRoutes.pushNamed<T>(
      this,
      AppRoutes.postViews,
      arguments: {'postId': postId},
    );
  }

  /// التنقل إلى شاشة مشاهدات الريل
  Future<T?> toReelViews<T extends Object?>({
    required String reelId,
  }) {
    return AppRoutes.pushNamed<T>(
      this,
      AppRoutes.reelViews,
      arguments: {'reelId': reelId},
    );
  }

  /// التنقل إلى شاشة التعليقات
  Future<T?> toComments<T extends Object?>({
    required String postId,
  }) {
    return AppRoutes.pushNamed<T>(
      this,
      AppRoutes.comments,
      arguments: {'postId': postId},
    );
  }

  /// التنقل إلى شاشة الرسائل (مع إمكانية مشاركة منشور)
  Future<T?> toMessages<T extends Object?>({
    Map<String, dynamic>? sharePost,
  }) {
    return AppRoutes.pushNamed<T>(
      this,
      AppRoutes.messages,
      arguments: sharePost != null ? {'sharePost': sharePost} : null,
    );
  }

  /// التنقل إلى الملف الشخصي
  Future<T?> toProfile<T extends Object?>({
    String? userId,
  }) {
    return AppRoutes.pushNamed<T>(
      this,
      AppRoutes.profile,
      arguments: userId,
    );
  }

  /// التنقل إلى إعدادات الملف الشخصي
  Future<T?> toProfileSettings<T extends Object?>() {
    return AppRoutes.pushNamed<T>(
      this,
      AppRoutes.profileSettings,
    );
  }

  /// التنقل إلى صفحة الـ Reels
  Future<T?> toReels<T extends Object?>() {
    return AppRoutes.pushNamed<T>(
      this,
      AppRoutes.reels,
    );
  }

  /// التنقل إلى صفحة رفع Reel
  Future<T?> toReelsUpload<T extends Object?>() {
    return AppRoutes.pushNamed<T>(
      this,
      AppRoutes.reelsUpload,
    );
  }

  /// التنقل إلى صفحة تعليقات Reel
  Future<T?> toReelsComments<T extends Object?>([
    Object? arguments,
  ]) {
    return AppRoutes.pushNamed<T>(
      this,
      AppRoutes.reelsComments,
      arguments: arguments,
    );
  }

  /// التنقل إلى صفحة الإشعارات
  Future<T?> toNotifications<T extends Object?>() {
    return AppRoutes.pushNamed<T>(
      this,
      AppRoutes.notifications,
    );
  }

  /// التنقل إلى صفحة المنشورات المحفوظة
  Future<T?> toSaved<T extends Object?>() {
    return AppRoutes.pushNamed<T>(
      this,
      AppRoutes.saved,
    );
  }

  /// التنقل إلى صفحة مشاهدة القصة
  Future<T?> toStoryViewer<T extends Object?>({
    required List<String> storyUrls,
    int initialIndex = 0,
  }) {
    return AppRoutes.pushNamed<T>(
      this,
      AppRoutes.storyViewer,
      arguments: {
        'storyUrls': storyUrls,
        'initialIndex': initialIndex,
      },
    );
  }

  /// التنقل إلى صفحة إعدادات المساعد الصوتي
  Future<T?> toVoiceSettings<T extends Object?>() {
    return AppRoutes.pushNamed<T>(
      this,
      AppRoutes.voiceSettings,
    );
  }

  /// العودة إلى الشاشة السابقة
  void popPage<T extends Object?>([T? result]) {
    AppRoutes.pop<T>(this, result);
  }

  /// العودة مع إرسال نتيجة
  void popWithResult<T extends Object?>(T result) {
    if (AppRoutes.canPop(this)) {
      AppRoutes.pop<T>(this, result);
    }
  }

  /// استبدال الشاشة الحالية بشاشة المنشورات
  Future<T?> replaceWithPosts<T extends Object?, TO extends Object?>() {
    return AppRoutes.pushReplacementNamed<T, TO>(
      this,
      AppRoutes.posts,
    );
  }

  /// استبدال الشاشة الحالية بشاشة الرسائل
  Future<T?> replaceWithMessages<T extends Object?, TO extends Object?>({
    Map<String, dynamic>? sharePost,
  }) {
    return AppRoutes.pushReplacementNamed<T, TO>(
      this,
      AppRoutes.messages,
      arguments: sharePost != null ? {'sharePost': sharePost} : null,
    );
  }

  /// استبدال الشاشة الحالية بشاشة الملف الشخصي
  Future<T?> replaceWithProfile<T extends Object?, TO extends Object?>({
    String? userId,
  }) {
    return AppRoutes.pushReplacementNamed<T, TO>(
      this,
      AppRoutes.profile,
      arguments: userId,
    );
  }

  /// العودة إلى الشاشة الرئيسية ومسح كل الشاشات
  Future<T?> goToHomeAndClearStack<T extends Object?>() {
    return AppRoutes.pushNamedAndRemoveUntil<T>(
      this,
      AppRoutes.posts,
    );
  }

  /// العودة إلى شاشة الرسائل ومسح كل الشاشات
  Future<T?> goToMessagesAndClearStack<T extends Object?>({
    Map<String, dynamic>? sharePost,
  }) {
    return AppRoutes.pushNamedAndRemoveUntil<T>(
      this,
      AppRoutes.messages,
      arguments: sharePost != null ? {'sharePost': sharePost} : null,
    );
  }
}