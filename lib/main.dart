// lib/main.dart
// ✅ نسخة مُعدّلة مع دعم كامل لوضع Offline وشاشة عارض الفيديو
// 🔧 تم إزالة جميع الإشارات إلى ReelsViewerProfile (ملف محذوف)
// ✅ إضافة مسار VideoPlayerScreen

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart'
    show kIsWeb, defaultTargetPlatform, TargetPlatform;
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';

// ===================================
// 🔥 استيرادات إضافية للتصميم
// ===================================
import 'package:google_fonts/google_fonts.dart';

// ===================================
// 🔥 استيرادات النظام الجديد (Dark Premium Ambient)
// ===================================
import 'core/ambient/ambient_light_controller.dart';
import 'core/background/soft_ambient_background.dart';
import 'core/theme/colors.dart';
import 'core/theme/shadows.dart';
import 'core/theme/radius.dart';
// ===================================

import 'screens/sign_up_screen.dart';
import 'screens/profile_screen.dart';
import 'screens/root_shell.dart';
import 'screens/messages_screen.dart';
import 'screens/profile_setup_screen.dart';
import 'screens/profile/profile_settings_screen.dart';
import 'screens/posts/post_details_screen.dart';
import 'screens/player/video_player_screen.dart';  // ✅ إضافة import شاشة عارض الفيديو
import 'widgets/auth_gate.dart';
import 'providers/product_provider.dart';
import 'providers/user_provider.dart';
import 'providers/cart_provider.dart';
import 'providers/message_provider.dart';
import 'providers/posts_provider.dart';
import 'providers/notifications_provider.dart';
import 'providers/friends_provider.dart';
import 'providers/comments_provider.dart';
import 'providers/likes_provider.dart';
import 'screens/friends/friend_requests_screen.dart';
import 'screens/friends/friends_list_screen.dart';
import 'screens/notifications_screen.dart';
import 'screens/story_viewer_screen.dart';
import 'screens/saved_posts_screen.dart';
import 'screens/admin/reports_screen.dart';
import 'widgets/comments_section.dart' show PostCommentsScreen;
import 'screens/posts/post_views_screen.dart';
import 'services/voice_assistant.dart';
import 'widgets/voice_settings_panel.dart';
import 'services/scroll_coordinator.dart';
import 'screens/reels/reels_page.dart';
import 'screens/reels/reel_uploader.dart';
import 'screens/reels/reels_comments_screen.dart';
import 'services/media_cache.dart';
import 'services/offline_cache.dart';

final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();
final ValueNotifier<ThemeMode> themeModeNotifier =
    ValueNotifier(ThemeMode.dark);

// 🔥 إضافة متغير عام للتحكم بالإضاءة الذكية
final AmbientLightController ambientController = AmbientLightController();

class NetworkWatchdog {
  NetworkWatchdog._();
  static final I = NetworkWatchdog._();
  final ValueNotifier<bool> offline = ValueNotifier(false);
  StreamSubscription? _sub;

  bool _isOffline(dynamic v) {
    if (v is ConnectivityResult) return v == ConnectivityResult.none;
    if (v is List<ConnectivityResult>) {
      return v.isEmpty || v.contains(ConnectivityResult.none);
    }
    return false;
  }

  Future<void> init() async {
    try {
      final res = await Connectivity().checkConnectivity();
      offline.value = _isOffline(res);
      _sub = Connectivity().onConnectivityChanged.listen((e) {
        offline.value = _isOffline(e);
      });
    } catch (e) {
      print('⚠️ NetworkWatchdog init error: $e');
    }
  }

  void dispose() {
    _sub?.cancel();
    _sub = null;
  }
}

@pragma('vm:entry-point')
Future<void> _firebaseMessagingBackgroundHandler(RemoteMessage msg) async {
  if (kIsWeb) return;
  try {
    await Firebase.initializeApp();
  } catch (e) {
    print('⚠️ Firebase background handler error: $e');
  }
}

Future<void> _ensureNotificationPermission() async {
  if (kIsWeb) return;
  try {
    final status = await Permission.notification.status;
    if (status.isDenied) await Permission.notification.request();
  } catch (e) {
    print('⚠️ Notification permission error: $e');
  }
}

Future<void> _registerFcmToken() async {
  if (kIsWeb) return;
  
  try {
    final uid = Supabase.instance.client.auth.currentUser?.id;
    if (uid == null) return;

    final fcm = FirebaseMessaging.instance;
    final token = await fcm.getToken();
    if (token == null) return;

    final platformStr =
        defaultTargetPlatform == TargetPlatform.iOS ? 'ios' : 'android';
    await Supabase.instance.client.from('device_tokens').upsert({
      'user_id': uid,
      'token': token,
      'platform': platformStr,
    }, onConflict: 'user_id,token');
  } catch (e) {
    print('⚠️ FCM token registration error: $e');
  }
}

Future<void> _safeInitSupabase() async {
  try {
    await Supabase.initialize(
      url: 'https://argrjkyhwjatasminliw.supabase.co',
      anonKey:
          'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6ImFyZ3Jqa3lod2phdGFzbWlubGl3Iiwicm9sZSI6ImFub24iLCJpYXQiOjE3NTY3NzUxNTYsImV4cCI6MjA3MjM1MTE1Nn0.-iaqnj5gwFs7gp33fd822Z2KeXuNyu1NUmPtmIf_vg0',
    );
    print('✅ Supabase initialized');
  } catch (e) {
    print('❌ Supabase init error: $e');
  }
}

Future<void> _safeInitFirebase() async {
  if (kIsWeb) return;
  try {
    await Firebase.initializeApp();
    FirebaseMessaging.onBackgroundMessage(
        _firebaseMessagingBackgroundHandler);
    print('✅ Firebase initialized');
  } catch (e) {
    print('⚠️ Firebase init error: $e');
  }
}

// 🔥 تهيئة الإضاءة الذكية
Future<void> _initAmbientLighting() async {
  try {
    await ambientController.initialize();
    
    if (!kIsWeb && defaultTargetPlatform != TargetPlatform.windows) {
      try {
        final status = await Permission.locationWhenInUse.status;
        if (status.isDenied) {
          await Permission.locationWhenInUse.request();
        }
      } catch (_) {}
    }
    print('✅ Ambient lighting initialized');
  } catch (e) {
    print('⚠️ Ambient lighting init error: $e');
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  
  print('🚀 Starting application...');
  
  try {
    await MediaCache.I.init();
    await OfflineCache.I.init();
    await _initAmbientLighting();
    await NetworkWatchdog.I.init();
    await _safeInitSupabase();
    await _safeInitFirebase();
    await _ensureNotificationPermission();
    
    print('✅ All systems initialized');
  } catch (e) {
    print('❌ Error during initialization: $e');
  }
  
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    final me = Supabase.instance.client.auth.currentUser?.id;

    return MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => UserProvider()),
        ChangeNotifierProvider(create: (_) => ProductProvider()),
        ChangeNotifierProvider(create: (_) => CartProvider()),
        ChangeNotifierProvider(create: (_) => MessageProvider()),
        ChangeNotifierProvider(create: (_) => PostsProvider()),
        ChangeNotifierProvider(create: (_) => NotificationsProvider()),
        ChangeNotifierProvider(
            create: (_) => FriendsProvider(currentUserId: me ?? '')),
        ChangeNotifierProvider(create: (_) => CommentsProvider()),
        ChangeNotifierProvider(create: (_) => LikesProvider()),
        
        ChangeNotifierProvider<AmbientLightController>.value(
          value: ambientController,
        ),
      ],
      child: ValueListenableBuilder<ThemeMode>(
        valueListenable: themeModeNotifier,
        builder: (context, mode, _) {
          return ValueListenableBuilder<bool>(
            valueListenable: NetworkWatchdog.I.offline,
            builder: (context, isOffline, __) {
              return MaterialApp(
                navigatorKey: navigatorKey,
                debugShowCheckedModeBanner: false,
                title: 'Vinto Book',
                locale: const Locale('ar'),
                supportedLocales: const [Locale('ar'), Locale('en')],
                localizationsDelegates: const [
                  GlobalMaterialLocalizations.delegate,
                  GlobalWidgetsLocalizations.delegate,
                  GlobalCupertinoLocalizations.delegate,
                ],
                themeMode: mode,
                
                theme: ThemeData(
                  useMaterial3: true, 
                  brightness: Brightness.light,
                  scaffoldBackgroundColor: AppColors.bgPrimary,
                  fontFamily: GoogleFonts.cairo().fontFamily,
                  textTheme: const TextTheme(
                    bodyLarge: TextStyle(color: AppColors.textPrimary),
                    bodyMedium: TextStyle(color: AppColors.textSecondary),
                    titleLarge: TextStyle(color: AppColors.textPrimary),
                  ),
                ),
                
                darkTheme: ThemeData(
                  useMaterial3: true, 
                  brightness: Brightness.dark,
                  scaffoldBackgroundColor: AppColors.bgPrimary,
                  fontFamily: GoogleFonts.cairo().fontFamily,
                  textTheme: const TextTheme(
                    bodyLarge: TextStyle(color: AppColors.textPrimary),
                    bodyMedium: TextStyle(color: AppColors.textSecondary),
                    titleLarge: TextStyle(color: AppColors.textPrimary),
                  ),
                ),
                
                routes: {
                  '/friends/requests': (_) => const FriendRequestsScreen(),
                  '/friends/list': (_) => const FriendsListScreen(),
                  '/signup': (_) => const SignUpScreen(),
                  '/profile': (_) => const ProfileScreen(),
                  ProfileSettingsScreen.route: (_) => ProfileSettingsScreen(),
                  '/messages': (_) => const MessagesScreen(),
                  '/notifications': (_) => const NotificationsScreen(),
                  '/story_viewer': (_) => const StoryViewerScreen(),
                  '/saved': (_) => const SavedPostsScreen(),
                  '/admin/reports': (_) => const ReportsScreen(),
                  '/posts': (_) => const RootShell(initialIndex: 2),
                  '/posts/views': (_) => const PostViewsScreen(),
                  '/voice_settings': (_) => Scaffold(
                        appBar: AppBar(title: const Text('إعدادات المساعد الصوتي')),
                        body: const VoiceSettingsPanel(),
                      ),
                  '/reels': (_) => const ReelsPage(),
                  '/reels/upload': (_) => ReelUploaderScreen(),
                  '/reels/comments': (_) => const ReelsCommentsScreen(),
                },
                
                onGenerateRoute: (settings) {
                  print('📍 Generating route: ${settings.name}');
                  
                  if (settings.name == '/posts/comments') {
                    String postId = '';
                    final args = settings.arguments;
                    if (args is String) postId = args;
                    if (args is Map && args['postId'] is String) {
                      postId = args['postId'];
                    }
                    return MaterialPageRoute(
                      builder: (_) => PostCommentsScreen(postId: postId),
                      settings: settings,
                    );
                  }

                  // ✅ إضافة مسار شاشة عارض الفيديو
                  if (settings.name == '/video_player') {
                    Map<String, dynamic> post = {};
                    final args = settings.arguments;
                    if (args is Map<String, dynamic>) {
                      post = args;
                    }
                    return MaterialPageRoute(
                      builder: (_) => VideoPlayerScreen(post: post),
                      settings: settings,
                    );
                  }

                  // ❌ تم إزالة مسار '/reels_profile' بالكامل (ملف محذوف)
                  
                  if (settings.name == '/post-details') {
                    String postId = '';
                    final args = settings.arguments;
                    if (args is String) {
                      postId = args;
                    } else if (args is Map && args['postId'] is String) {
                      postId = args['postId'];
                    }
                    
                    if (postId.isNotEmpty) {
                      return MaterialPageRoute(
                        builder: (_) => PostDetailsScreen(postId: postId),
                        settings: settings,
                      );
                    }
                  }
                  
                  return MaterialPageRoute(
                    builder: (_) => Scaffold(
                      body: Center(
                        child: Text('الصفحة غير موجودة: ${settings.name}'),
                      ),
                    ),
                  );
                },
                
                builder: (context, child) {
                  return SoftAmbientBackground(
                    child: child ?? const SizedBox.shrink(),
                  );
                },
                
                home: const AuthGate(child: ProfileSetupFlow()),
              );
            },
          );
        },
      ),
    );
  }
}

// ✅ الكود المعدل بالكامل - مشكلة Offline محلولة
class ProfileSetupFlow extends StatefulWidget {
  const ProfileSetupFlow({super.key});
  @override
  State<ProfileSetupFlow> createState() => _ProfileSetupFlowState();
}

class _ProfileSetupFlowState extends State<ProfileSetupFlow> {
  bool _checking = true;
  bool _hasConnection = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _decideNext();
    });
  }

  // ✅ التحقق من حالة الاتصال
  Future<bool> _checkConnectivity() async {
    try {
      final connectivityResult = await Connectivity().checkConnectivity();
      return connectivityResult != ConnectivityResult.none;
    } catch (e) {
      return false;
    }
  }

  Future<void> _decideNext() async {
    if (!mounted) return;
    
    try {
      // ✅ التحقق من الاتصال بالإنترنت
      _hasConnection = await _checkConnectivity();
      
      final sb = Supabase.instance.client;
      final uid = sb.auth.currentUser?.id;
      
      if (uid == null) {
        _checking = false;
        if (mounted) setState(() {});
        return;
      }

      bool hasName = false;
      
      if (_hasConnection) {
        // ✅ متصل بالإنترنت: تحقق من Supabase
        try {
          final row = await sb
              .from('profiles')
              .select('id,name')
              .eq('id', uid)
              .maybeSingle();
          
          hasName = row != null &&
              (row['name'] as String?)?.trim().isNotEmpty == true;
          
          // ✅ إذا كان لديه اسم، احفظه محلياً للاستخدام المستقبلي
          if (hasName) {
            await OfflineCache.I.upsertProfile(
              userId: uid,
              name: row['name'],
              prefetchAvatar: false,
            );
          }
        } catch (e) {
          print('⚠️ Error checking profile online: $e');
          // ✅ إذا فشل الاتصال، حاول من التخزين المحلي
          hasName = await _checkLocalProfile(uid);
        }
      } else {
        // ✅ غير متصل: تحقق من التخزين المحلي فقط
        hasName = await _checkLocalProfile(uid);
      }

      // ✅ اتخاذ القرار بناءً على النتيجة
      if (!hasName && mounted) {
        // ✅ الملف الشخصي غير مكتمل → اذهب إلى شاشة الإكمال
        navigatorKey.currentState?.pushReplacement(
          MaterialPageRoute(builder: (_) => const ProfileSetupScreen()),
        );
      }
      // ✅ إذا كان مكتملاً، ابق في RootShell (الافتراضي)
      
    } catch (e) {
      print('⚠️ ProfileSetupFlow error: $e');
    } finally {
      _checking = false;
      if (mounted) setState(() {});
    }
  }

  // ✅ التحقق من الملف الشخصي محلياً
  Future<bool> _checkLocalProfile(String uid) async {
    try {
      final profile = await OfflineCache.I.getProfile(uid);
      return profile != null && profile.name.trim().isNotEmpty;
    } catch (e) {
      print('⚠️ Error checking local profile: $e');
      return false;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_checking) {
      return Scaffold(
        body: Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                AppColors.bgPrimary,
                AppColors.bgSecondary,
              ],
            ),
          ),
          child: Center(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                // ✅ أيقونة تحميل مع رسالة حالة
                Container(
                  width: 80,
                  height: 80,
                  decoration: BoxDecoration(
                    color: AppColors.bgGlass,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: Colors.white.withOpacity(0.1),
                    ),
                  ),
                  child: const Center(
                    child: CircularProgressIndicator(
                      strokeWidth: 3,
                    ),
                  ),
                ),
                const SizedBox(height: 24),
                Text(
                  'جاري التحقق من حسابك...',
                  style: GoogleFonts.cairo(
                    fontSize: 16,
                    color: AppColors.textSecondary,
                  ),
                ),
                if (!_hasConnection) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.orange.withOpacity(0.1),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: Colors.orange.withOpacity(0.3),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.wifi_off,
                          size: 16,
                          color: Colors.orange.shade300,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          'وضع عدم الاتصال',
                          style: GoogleFonts.cairo(
                            fontSize: 14,
                            color: Colors.orange.shade300,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    }
    
    // ✅ إذا اكتمل التحقق، انتقل إلى RootShell
    return const RootShell(initialIndex: 2);
  }
}