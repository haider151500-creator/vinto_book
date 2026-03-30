// ✅ lib/screens/root_shell.dart
// 🔥 نسخة معدلة بالكامل - Dark Premium Ambient Glass UI
// مع جميع الاستيرادات اللازمة وإصلاح خطأ margin

import 'dart:ui'; // ✅ مهم جداً لـ ImageFilter
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:google_fonts/google_fonts.dart'; // ✅ مهم جداً لـ GoogleFonts

// استيرادات التصميم
import '../core/theme/colors.dart';
import '../core/theme/shadows.dart';
import '../core/ambient/ambient_light_controller.dart';

// استيرادات الشاشات
import 'messages_screen.dart';
import './posts/posts_screen.dart';
import 'profile_screen.dart';
import 'reels/reels_page.dart';

// استيرادات الـ Providers
import '../providers/cart_provider.dart';
import '../providers/message_provider.dart';
import '../providers/user_provider.dart';

class RootShell extends StatefulWidget {
  final int initialIndex;
  
  const RootShell({super.key, this.initialIndex = 2}); // يبدأ من المنشورات

  @override
  State<RootShell> createState() => _RootShellState();
}

class _RootShellState extends State<RootShell> with WidgetsBindingObserver {
  late int _index;
  bool _inited = false;
  
  // مفاتيح فريدة لكل صفحة
  late UniqueKey _marketKey;
  late UniqueKey _messagesKey;
  late UniqueKey _postsKey;
  late UniqueKey _reelsKey;
  late UniqueKey _profileKey;

  String? _avatarUrl;
  
  // متغيرات الإضاءة الذكية
  late AmbientLightController _ambientController;
  Color _currentNavColor = AppColors.ambientBlue;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _index = widget.initialIndex.clamp(0, 4);
    _generateNewKeys();
    _ensureAvatarLoaded();
    
    // الحصول على متحكم الإضاءة
    _ambientController = AmbientLightController();
    _ambientController.initialize().then((_) {
      if (mounted) {
        setState(() {
          _currentNavColor = _ambientController.currentAmbientColor;
        });
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _generateNewKeys() {
    _marketKey = UniqueKey();
    _messagesKey = UniqueKey();
    _postsKey = UniqueKey();
    _reelsKey = UniqueKey();
    _profileKey = UniqueKey();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {}

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_inited) {
      _inited = true;
      final user = context.read<UserProvider>();
      context.read<MessageProvider>().initRealtime(user);
      _ensureAvatarLoaded();
    }
  }

  Future<void> _ensureAvatarLoaded() async {
    final up = context.read<UserProvider>() as dynamic;
    String? pick(dynamic v) {
      if (v == null) return null;
      final s = v.toString().trim();
      return s.isEmpty ? null : s;
    }

    String? local;
    try {
      local = pick(up.avatarUrl);
    } catch (_) {}
    local ??=
        pick(Supabase.instance.client.auth.currentUser?.userMetadata?['avatar_url']);
    if (local != null && mounted) {
      setState(() => _avatarUrl = local);
      return;
    }

    try {
      final uid = Supabase.instance.client.auth.currentUser?.id;
      if (uid != null) {
        final rows = await Supabase.instance.client
            .from('profiles')
            .select('avatar_url')
            .eq('id', uid)
            .limit(1);
        if (rows is List && rows.isNotEmpty) {
          final url = pick((rows.first as Map)['avatar_url']);
          if (mounted && url != null) setState(() => _avatarUrl = url);
        }
      }
    } catch (_) {}
  }

  // 🔥 صفحة السوق بتصميم زجاجي داكن
  Widget _buildMarketPlaceholder() {
    return Container(
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color(0xFF0E0F13),
            Color(0xFF12141A),
            Color(0xFF0A0B0F),
          ],
        ),
      ),
      child: Center(
        child: _GlassCard(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                Icons.storefront_outlined,
                size: 80,
                color: AppColors.ambientPurple.withOpacity(0.8),
              ).animate().fadeIn(duration: 600.ms).scale(delay: 200.ms),
              
              const SizedBox(height: 20),
              
              Text(
                'صفحة السوق',
                style: GoogleFonts.cairo(
                  fontSize: 24,
                  fontWeight: FontWeight.bold,
                  color: AppColors.textPrimary,
                ),
              ).animate().fadeIn(duration: 600.ms, delay: 300.ms),
              
              const SizedBox(height: 10),
              
              Text(
                'قيد التطوير حالياً',
                style: GoogleFonts.cairo(
                  fontSize: 16,
                  color: AppColors.textSecondary,
                ),
              ).animate().fadeIn(duration: 600.ms, delay: 400.ms),
              
              const SizedBox(height: 30),
              
              ElevatedButton(
                onPressed: () {
                  setState(() {
                    _index = 2;
                  });
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.ambientBlue,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 30, vertical: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(30),
                  ),
                  elevation: 0,
                ),
                child: const Text('العودة للمنشورات'),
              ).animate().fadeIn(duration: 600.ms, delay: 500.ms),
            ],
          ),
        ),
      ),
    );
  }

  // 🔥 بطاقة زجاجية للعناصر
  Widget _GlassCard({required Widget child}) {
    return Container(
      margin: const EdgeInsets.all(20),
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: AppColors.bgGlass,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(
          color: Colors.white.withOpacity(0.1),
          width: 0.5,
        ),
        boxShadow: AppShadows.glassCard,
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(22),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
          child: child,
        ),
      ),
    );
  }

  Widget _buildCurrentPage() {
    switch (_index) {
      case 0:
        return _buildMarketPlaceholder();
      case 1:
        return const MessagesScreen();
      case 2:
        return PostsScreen(key: _postsKey);
      case 3:
        // تمرير pageVisible = true لأن الصفحة الحالية مرئية
        return ReelsPage(
          key: _reelsKey,
          pageVisible: true,
        );
      case 4:
        return ProfileScreen(key: _profileKey);
      default:
        return const SizedBox.shrink();
    }
  }

  // 🔥 أيقونة التنقل المخصصة
  Widget _buildNavIcon({
    required IconData icon,
    required bool selected,
    required int index,
    int? badgeCount,
  }) {
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Container(
          width: 48,
          height: 48,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: selected 
                ? _currentNavColor.withOpacity(0.15)
                : Colors.transparent,
            boxShadow: selected ? [
              BoxShadow(
                color: _currentNavColor.withOpacity(0.3),
                blurRadius: 15,
                spreadRadius: 2,
              ),
            ] : null,
          ),
          child: Icon(
            icon,
            color: selected 
                ? _currentNavColor 
                : AppColors.textSecondary,
            size: 24,
          ),
        ),
        if (badgeCount != null && badgeCount > 0)
          Positioned(
            right: 2,
            top: 2,
            child: Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: Colors.redAccent,
                shape: BoxShape.circle,
                border: Border.all(color: AppColors.bgPrimary, width: 1.5),
                boxShadow: AppShadows.soft,
              ),
              constraints: const BoxConstraints(minWidth: 18, minHeight: 18),
              child: Text(
                badgeCount > 99 ? '99+' : '$badgeCount',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 10,
                  fontWeight: FontWeight.bold,
                ),
                textAlign: TextAlign.center,
              ),
            ),
          ),
      ],
    );
  }

  // 🔥 صورة الأفاتار للتنقل
  Widget _buildNavAvatar({required bool selected}) {
    final url = _avatarUrl;
    
    return Container(
      width: 48,
      height: 48,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: selected ? _currentNavColor : Colors.transparent,
          width: 2,
        ),
        boxShadow: selected ? [
          BoxShadow(
            color: _currentNavColor.withOpacity(0.3),
            blurRadius: 15,
            spreadRadius: 2,
          ),
        ] : null,
      ),
      child: CircleAvatar(
        backgroundColor: AppColors.bgSecondary,
        backgroundImage: (url != null && url.isNotEmpty)
            ? NetworkImage(url) as ImageProvider
            : null,
        child: (url == null || url.isEmpty)
            ? Icon(
                Icons.person,
                color: selected ? _currentNavColor : AppColors.textSecondary,
                size: 24,
              )
            : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cartCount = context.watch<CartProvider>().items.length;
    final user = context.watch<UserProvider>();
    final msgProv = context.watch<MessageProvider>();

    final int msgCount =
        user.isAdmin ? msgProv.adminUnreadByUser.length : msgProv.userPendingUnread;

    final dynamic up = context.watch<UserProvider>();
    String? upAvatar;
    try {
      upAvatar = up.avatarUrl?.toString();
    } catch (_) {}
    if (upAvatar != null && upAvatar.isNotEmpty && upAvatar != _avatarUrl) {
      _avatarUrl = upAvatar;
    }

    return WillPopScope(
      onWillPop: () async {
        if (_index != 2) {
          setState(() {
            _index = 2;
            _generateNewKeys();
          });
          return false;
        }
        return true;
      },
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: _buildCurrentPage(),
        
        // 🔥 شريط تنقل زجاجي داكن مع إضاءة ذكية
        bottomNavigationBar: Container(
          decoration: BoxDecoration(
            color: AppColors.bgGlass,
            border: Border(
              top: BorderSide(
                color: Colors.white.withOpacity(0.1),
                width: 0.5,
              ),
            ),
            boxShadow: AppShadows.soft,
          ),
          child: ClipRRect(
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
              child: SafeArea(
                child: Container(
                  height: 64,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceAround,
                    children: [
                      // السوق
                      IconButton(
                        onPressed: () {
                          if (_index != 0) {
                            setState(() {
                              _index = 0;
                              _generateNewKeys();
                            });
                          }
                        },
                        icon: _buildNavIcon(
                          icon: Icons.storefront_outlined,
                          selected: _index == 0,
                          index: 0,
                        ),
                      ),
                      
                      // دردشة
                      IconButton(
                        onPressed: () {
                          if (_index != 1) {
                            setState(() {
                              _index = 1;
                              _generateNewKeys();
                            });
                          }
                        },
                        icon: _buildNavIcon(
                          icon: Icons.chat_bubble_outline,
                          selected: _index == 1,
                          index: 1,
                          badgeCount: msgCount,
                        ),
                      ),
                      
                      // منشورات (وسطي مميز) - ✅ تم إصلاح الخطأ هنا
                      Container(
                        margin: EdgeInsets.zero, // ✅ margin غير سالب
                        child: FloatingActionButton(
                          onPressed: () {
                            if (_index != 2) {
                              setState(() {
                                _index = 2;
                                _generateNewKeys();
                              });
                            }
                          },
                          backgroundColor: AppColors.ambientBlue,
                          elevation: 8,
                          child: const Icon(
                            Icons.article,
                            color: Colors.white,
                          ),
                        ),
                      ),
                      
                      // ريلز
                      IconButton(
                        onPressed: () {
                          if (_index != 3) {
                            setState(() {
                              _index = 3;
                              _generateNewKeys();
                            });
                          }
                        },
                        icon: _buildNavIcon(
                          icon: Icons.smart_display_outlined,
                          selected: _index == 3,
                          index: 3,
                        ),
                      ),
                      
                      // حسابي
                      IconButton(
                        onPressed: () {
                          if (_index != 4) {
                            setState(() {
                              _index = 4;
                              _generateNewKeys();
                            });
                          }
                        },
                        icon: _buildNavAvatar(selected: _index == 4),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ).animate().slideY(
          begin: 1,
          end: 0,
          duration: 400.ms,
          curve: Curves.easeOutCubic,
        ),
      ),
    );
  }
}