// lib/services/voice_assistant.dart
//
// ✅ متوافق مع الويب: يختار أقرب لغة مدعومة تلقائيًا + يتعامل مع partialResults.
// ✅ لا ينطق عند بدء الاستماع (تجنّب إيقاف STT على الويب).
// ✅ يوقِف STT أثناء TTS ثم يستأنف إذا كان الاستماع مستمرًا.
// ✅ استماع مستمر عند التفعيل (_enabled) + زر تبديل فوري (toggleListening).
// ✅ تطبيع عربي أقوى (إزالة التشكيل/التطويل وتحويل الأرقام العربية).
// ✅ Entity Registry: المساعد يفهم الأسماء الظاهرة على الشاشة (أصدقاء/محادثات/منتجات/منشورات) ويفتحها بالأوامر.
// ✅ يشمل كل الأوامر التي طلبتها للتمرير/اللايك/الحفظ/المشاركة/الإيقاف/التشغيل + السوق.

import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import 'package:flutter_tts/flutter_tts.dart';

typedef PostId = String;
typedef Id = String;

// ==== Entity model (كيانات ظاهرة على الشاشة) ====
class Entity {
  final String id;       // إن لم يوجد ID فعلي، مرّر display كـ id
  final String display;  // الاسم المعروض كما يظهر للمستخدم
  final Map<String, dynamic>? meta; // اختياري
  const Entity({required this.id, required this.display, this.meta});
}

typedef PostIdGetter = PostId? Function();
typedef PostAction = Future<void> Function(PostId postId);
typedef VoidAction = Future<void> Function();
typedef SearchAction = Future<void> Function(String query);
typedef NameAction = Future<void> Function(String name);
typedef SendMessageAction = Future<void> Function(String name, String message);
typedef IdAction = Future<void> Function(Id id);
typedef ThemeToggleAction = Future<void> Function(bool isDark);
typedef VolumeAction = Future<void> Function(double volume);

class VoiceAssistant {
  VoiceAssistant._();
  static final VoiceAssistant I = VoiceAssistant._();

  final stt.SpeechToText _stt = stt.SpeechToText();
  final FlutterTts _tts = FlutterTts();

  bool _available = false;
  bool _isListening = false;
  bool _enabled = false;     // الاستماع المستمر (auto-restart)
  bool _silentMode = false;  // إيقاف الردود الصوتية (TTS)
  String _locale = 'ar-IQ';
  String _lastHeard = '';
  GlobalKey<NavigatorState>? _navKey;

  // لا ننفّذ الأمر أكثر من مرة لنفس الجملة
  bool _handledUtterance = false;

  // ===== Public state (تستخدمها لوحة الإعدادات)
  bool get enabled => _enabled;
  bool get isListening => _isListening;
  bool get silentMode => _silentMode;
  String get localeId => _locale;
  String get lastHeard => _lastHeard;

  // ===== Callbacks (حسب هيكل مشروعك)
  PostIdGetter? getCurrentPostId;
  PostAction? onLike;
  PostAction? onSave;
  PostAction? onShare;
  PostAction? onDelete;
  PostAction? onEdit;
  PostAction? onReport;
  PostAction? onOpenComments;
  VoidAction? onCreatePost;
  VoidAction? onRefresh;
  IdAction? onOpenPostById;
  VoidAction? onNextPost;
  VoidAction? onPrevPost;
  VoidAction? onScrollUp;
  VoidAction? onScrollDown;

  VoidAction? onLogin;
  VoidAction? onLogout;
  ThemeToggleAction? onToggleTheme;

  NameAction? onOpenProfileByName;
  IdAction? onOpenProfileById;
  VoidAction? onShowEmail;
  VoidAction? onHideEmail;
  VoidAction? onShowPhone;
  VoidAction? onHidePhone;

  VoidAction? onChangeAvatar;
  VoidAction? onChangeCover;

  SearchAction? onSearch;

  // السوق
  IdAction? onOpenProductById;
  NameAction? onOpenProductByName;     // (اختياري) لو حبيت تفتحه بالاسم
  NameAction? onOpenCategoryByName;

  // موسيقى
  VoidAction? onMusicPlay;
  VoidAction? onMusicPause;
  VoidAction? onMusicStop;
  VoidAction? onMusicNext;
  VoidAction? onMusicPrev;
  VoidAction? onMusicMute;
  VoidAction? onMusicUnmute;
  VolumeAction? onMusicSetVolume;

  // محادثات/متابعة…
  NameAction? onOpenChatByName;
  SendMessageAction? onSendMessageByName;
  NameAction? onFollowByName;
  NameAction? onUnfollowByName;
  NameAction? onAddFriendByName;
  NameAction? onRemoveFriendByName;
  NameAction? onBlockByName;
  NameAction? onUnblockByName;
  NameAction? onCallByName;

  // Routes
  String routeProfile = '/profile';
  String routePosts = '/posts';
  String routeSettings = '/voice_settings';
  String routeNotifications = '/notifications';
  String routeMessages = '/messages';
  String routeSaved = '/saved';
  String routeFriends = '/friends/list';
  String routeStories = '/stories';
  String routeMarketplace = '/market';
  String routeCart = '/cart';
  String routeOrders = '/orders';
  String routeBlocked = '/blocked';
  String routePrivacy = '/settings/privacy';
  String routeAdmin = '/admin';

  // ===== Entity Registry (ذكاء الشاشة) =====
  // current scope: 'friends' | 'chats' | 'market' | 'posts' | 'profile' …
  String _currentScope = '';
  final Map<String, List<Entity>> _entitiesByScope = {};
  final Map<String, Set<String>> _visibleIdsByScope = {};

  void setCurrentScope(String scope) {
    _currentScope = scope;
  }

  void updateEntities(String scope, List<Entity> items) {
    _entitiesByScope[scope] = items;
  }

  void setVisibleEntities(String scope, List<String> visibleIds) {
    _visibleIdsByScope[scope] = visibleIds.toSet();
  }

  Future<bool> openEntityByName(String scope, String spokenName) async {
    final e = _bestEntityMatch(scope, spokenName);
    if (e == null) return false;

    switch (scope) {
      case 'friends':
        if (onOpenProfileById != null && e.id.isNotEmpty) {
          await onOpenProfileById!(e.id);
          return true;
        }
        if (onOpenProfileByName != null) {
          await onOpenProfileByName!(e.display);
          return true;
        }
        return false;

      case 'chats':
        if (onOpenChatByName != null) {
          await onOpenChatByName!(e.display);
          return true;
        }
        // fallback: افتح البروفايل لو مافي شات
        if (onOpenProfileById != null && e.id.isNotEmpty) {
          await onOpenProfileById!(e.id);
          return true;
        }
        if (onOpenProfileByName != null) {
          await onOpenProfileByName!(e.display);
          return true;
        }
        return false;

      case 'market':
        if (onOpenProductById != null && e.id.isNotEmpty) {
          await onOpenProductById!(e.id);
          return true;
        }
        if (onOpenProductByName != null) {
          await onOpenProductByName!(e.display);
          return true;
        }
        if (onOpenCategoryByName != null) {
          await onOpenCategoryByName!(e.display);
          return true;
        }
        return false;

      case 'posts':
        if (onOpenPostById != null && e.id.isNotEmpty) {
          await onOpenPostById!(e.id);
          return true;
        }
        return false;

      default:
        // جرّب بروفايل كخيار عام
        if (onOpenProfileById != null && e.id.isNotEmpty) {
          await onOpenProfileById!(e.id);
          return true;
        }
        if (onOpenProfileByName != null) {
          await onOpenProfileByName!(e.display);
          return true;
        }
        return false;
    }
  }

  Entity? _bestEntityMatch(String scope, String spokenName) {
    final items = _entitiesByScope[scope];
    if (items == null || items.isEmpty) return null;

    final normSpoken = _normalize(spokenName);
    final visible = _visibleIdsByScope[scope];
    final pool = (visible == null || visible.isEmpty)
        ? items
        : items.where((e) => visible.contains(e.id)).toList();

    int bestScore = -1;
    Entity? best;
    for (final e in pool) {
      final s = _scoreName(normSpoken, _normalize(e.display));
      if (s > bestScore) {
        bestScore = s;
        best = e;
      }
    }
    // لو ما لقى تطابق جيد، جرّب كل العناصر
    if (best == null && pool.length != items.length) {
      for (final e in items) {
        final s = _scoreName(normSpoken, _normalize(e.display));
        if (s > bestScore) {
          bestScore = s;
          best = e;
        }
      }
    }
    return bestScore >= 60 ? best : null; // عتبة قبول معقولة
  }

  int _scoreName(String a, String b) {
    if (a == b) return 100;
    if (b.startsWith(a)) return 95;
    if (b.contains(a)) return 90;
    // تغطية الكلمات
    final at = a.split(' ');
    final bt = b.split(' ');
    final allIn = at.every((t) => b.contains(t));
    if (allIn) return 85;
    // تشابه بسيط بالحروف (Jaccard)
    final sa = a.replaceAll(' ', '').split('').toSet();
    final sb = b.replaceAll(' ', '').split('').toSet();
    final inter = sa.intersection(sb).length;
    final uni = sa.union(sb).length;
    final j = (uni == 0) ? 0.0 : inter / uni;
    return (j * 80).round(); // 0..80
  }

  // ====== Init ======
  Future<void> init({
    required GlobalKey<NavigatorState> navigatorKey,
    String? preferredLocale,
  }) async {
    _navKey = navigatorKey;
    await _setupTts();

    try {
      _available = await _stt.initialize(
        debugLogging: kDebugMode,
        onError: (err) {
          _log('STT error: $err');
          _isListening = false;
          _speakIfNotSilent('تعذّر الاستماع');
        },
        onStatus: (status) async {
          _log('STT status: $status');
          if (status == 'listening') {
            _isListening = true;
            _handledUtterance = false;
          } else if (status == 'notListening' || status == 'done') {
            _isListening = false;
            if (_enabled) {
              await Future.delayed(const Duration(milliseconds: 120));
              if (_enabled) await startListening();
            }
          }
        },
      );
    } catch (e) {
      _available = false;
      _log('STT init failed: $e');
    }

    if (preferredLocale != null) _locale = preferredLocale.replaceAll('_', '-');

    await _ensureSupportedLocale();
    _log('VoiceAssistant ready. STT available: $_available, locale: $_locale');
  }

  Future<void> _ensureSupportedLocale() async {
    if (!_available) return;
    try {
      final locales = await _stt.locales();
      if (locales.isEmpty) return;
      final want = _locale.toLowerCase();
      final exact = locales.firstWhere(
        (l) => l.localeId.toLowerCase() == want,
        orElse: () => locales.first,
      );
      if (exact.localeId.toLowerCase() == want) {
        _locale = exact.localeId;
        return;
      }
      final ar = locales.where((l) => l.localeId.toLowerCase().startsWith('ar'));
      if (ar.isNotEmpty) { _locale = ar.first.localeId; return; }
      final en = locales.where((l) => l.localeId.toLowerCase().startsWith('en'));
      if (en.isNotEmpty) { _locale = en.first.localeId; }
      else { _locale = locales.first.localeId; }
    } catch (e) {
      _log('ensureSupportedLocale error: $e');
    }
  }

  // ====== Settings control ======
  Future<void> setEnabled(bool v) async {
    _enabled = v;
    if (!_available) {
      _speakIfNotSilent('الاستماع غير مُتاح على هذا الجهاز');
      return;
    }
    if (v) {
      await startListening();
    } else {
      await stopListening();
    }
  }

  void setSilentMode(bool v) { _silentMode = v; }

  Future<void> setLocale(String locale) async {
    _locale = locale.replaceAll('_', '-');
    await _ensureSupportedLocale();
    _log('Locale set to $_locale');
    if (!_silentMode) { await say('تم تغيير لغة الاستماع'); }
    if (_enabled) { await stopListening(); await startListening(); }
  }

  /// ✅ واجهة عامة مطلوبة من main.dart
  Future<void> speak(String text) async {
    await _speakIfNotSilent(text);
  }

  Future<void> say(String text) async { if (_silentMode) return; await _speak(text); }

  Future<void> toggleListening() async {
    if (!_available) { await _speakIfNotSilent('الاستماع غير مُتاح على هذا الجهاز'); return; }
    if (_isListening) { await stopListening(); } else { await startListening(); }
  }

  // ====== Context wiring ======
  void updateContext({
    // منشورات
    PostIdGetter? getCurrentPostId,
    PostAction? onLike,
    PostAction? onSave,
    PostAction? onShare,
    PostAction? onDelete,
    PostAction? onEdit,
    PostAction? onReport,
    PostAction? onOpenComments,
    VoidAction? onCreatePost,
    VoidAction? onRefresh,
    IdAction? onOpenPostById,
    VoidAction? onNextPost,
    VoidAction? onPrevPost,
    VoidAction? onScrollUp,
    VoidAction? onScrollDown,
    // حساب/مظهر
    VoidAction? onLogin,
    VoidAction? onLogout,
    ThemeToggleAction? onToggleTheme,
    NameAction? onOpenProfileByName,
    IdAction? onOpenProfileById,
    VoidAction? onShowEmail,
    VoidAction? onHideEmail,
    VoidAction? onShowPhone,
    VoidAction? onHidePhone,
    // صورة الملف/الغلاف
    VoidAction? onChangeAvatar,
    VoidAction? onChangeCover,
    // بحث
    SearchAction? onSearch,
    // سوق
    IdAction? onOpenProductById,
    NameAction? onOpenProductByName,
    NameAction? onOpenCategoryByName,
    // موسيقى
    VoidAction? onMusicPlay,
    VoidAction? onMusicPause,
    VoidAction? onMusicStop,
    VoidAction? onMusicNext,
    VoidAction? onMusicPrev,
    VoidAction? onMusicMute,
    VoidAction? onMusicUnmute,
    VolumeAction? onMusicSetVolume,
    // موجّهة بالاسم
    NameAction? onOpenChatByName,
    SendMessageAction? onSendMessageByName,
    NameAction? onFollowByName,
    NameAction? onUnfollowByName,
    NameAction? onAddFriendByName,
    NameAction? onRemoveFriendByName,
    NameAction? onBlockByName,
    NameAction? onUnblockByName,
    NameAction? onCallByName,
  }) {
    if (getCurrentPostId != null) this.getCurrentPostId = getCurrentPostId;
    if (onLike != null) this.onLike = onLike;
    if (onSave != null) this.onSave = onSave;
    if (onShare != null) this.onShare = onShare;
    if (onDelete != null) this.onDelete = onDelete;
    if (onEdit != null) this.onEdit = onEdit;
    if (onReport != null) this.onReport = onReport;
    if (onOpenComments != null) this.onOpenComments = onOpenComments;
    if (onCreatePost != null) this.onCreatePost = onCreatePost;
    if (onRefresh != null) this.onRefresh = onRefresh;
    if (onOpenPostById != null) this.onOpenPostById = onOpenPostById;
    if (onNextPost != null) this.onNextPost = onNextPost;
    if (onPrevPost != null) this.onPrevPost = onPrevPost;
    if (onScrollUp != null) this.onScrollUp = onScrollUp;
    if (onScrollDown != null) this.onScrollDown = onScrollDown;

    if (onLogin != null) this.onLogin = onLogin;
    if (onLogout != null) this.onLogout = onLogout;
    if (onToggleTheme != null) this.onToggleTheme = onToggleTheme;
    if (onOpenProfileByName != null) this.onOpenProfileByName = onOpenProfileByName;
    if (onOpenProfileById != null) this.onOpenProfileById = onOpenProfileById;
    if (onShowEmail != null) this.onShowEmail = onShowEmail;
    if (onHideEmail != null) this.onHideEmail = onHideEmail;
    if (onShowPhone != null) this.onShowPhone = onShowPhone;
    if (onHidePhone != null) this.onHidePhone = onHidePhone;

    if (onChangeAvatar != null) this.onChangeAvatar = onChangeAvatar;
    if (onChangeCover != null) this.onChangeCover = onChangeCover;

    if (onSearch != null) this.onSearch = onSearch;

    if (onOpenProductById != null) this.onOpenProductById = onOpenProductById;
    if (onOpenProductByName != null) this.onOpenProductByName = onOpenProductByName;
    if (onOpenCategoryByName != null) this.onOpenCategoryByName = onOpenCategoryByName;

    if (onMusicPlay != null) this.onMusicPlay = onMusicPlay;
    if (onMusicPause != null) this.onMusicPause = onMusicPause;
    if (onMusicStop != null) this.onMusicStop = onMusicStop;
    if (onMusicNext != null) this.onMusicNext = onMusicNext;
    if (onMusicPrev != null) this.onMusicPrev = onMusicPrev;
    if (onMusicMute != null) this.onMusicMute = onMusicMute;
    if (onMusicUnmute != null) this.onMusicUnmute = onMusicUnmute;
    if (onMusicSetVolume != null) this.onMusicSetVolume = onMusicSetVolume;

    if (onOpenChatByName != null) this.onOpenChatByName = onOpenChatByName;
    if (onSendMessageByName != null) this.onSendMessageByName = onSendMessageByName;
    if (onFollowByName != null) this.onFollowByName = onFollowByName;
    if (onUnfollowByName != null) this.onUnfollowByName = onUnfollowByName;
    if (onAddFriendByName != null) this.onAddFriendByName = onAddFriendByName;
    if (onRemoveFriendByName != null) this.onRemoveFriendByName = onRemoveFriendByName;
    if (onBlockByName != null) this.onBlockByName = onBlockByName;
    if (onUnblockByName != null) this.onUnblockByName = onUnblockByName;
    if (onCallByName != null) this.onCallByName = onCallByName;
  }

  // ====== Listening ======
  Future<void> startListening() async {
    if (!_available) return;
    if (_isListening) return;

    await _ensureSupportedLocale();

    try {
      _handledUtterance = false;
      _isListening = true;

      await _stt.listen(
        localeId: _locale,
        listenMode: stt.ListenMode.dictation,
        partialResults: true,
        onResult: (r) async {
          final text = (r.recognizedWords).trim();
          if (text.isEmpty) return;

          if (_handledUtterance) return;
          if (!r.finalResult && kIsWeb) {
            // على الويب قد لا يصل finalResult — ننفّذ على أول نتيجة غير فارغة
          }

          _handledUtterance = true;
          _lastHeard = text;
          final norm = _normalize(text);
          _log('Heard: $text');
          _log('Normalized: $norm');

          try { await _stt.stop(); } catch (_) {}
          _isListening = false;

          await _handleCommand(norm);
        },
      );

      _log('Listening…');
    } catch (e) {
      _isListening = false;
      _log('startListening error: $e');
    }
  }

  Future<void> stopListening() async {
    try { await _stt.stop(); } catch (_) {}
    _isListening = false;
    _log('Stopped listening');
  }

  // ====== TTS ======
  Future<void> _setupTts() async {
    try {
      await _tts.setLanguage('ar');
      await _tts.setSpeechRate(0.9);
      await _tts.setPitch(1.0);
      try { await _tts.awaitSpeakCompletion(true); } catch (_) {}
    } catch (e) {
      _log('TTS setup error: $e');
    }
  }

  Future<void> _speak(String text) async {
    try {
      final needRestart = _isListening || _enabled;
      if (_isListening) { try { await _stt.stop(); } catch (_) {} _isListening = false; }
      await _tts.stop();
      await _tts.speak(text);
      if (needRestart && _enabled) {
        await Future.delayed(const Duration(milliseconds: 120));
        await startListening();
      }
    } catch (e) {
      _log('TTS speak error: $e');
    }
  }

  // ===== Helpers for scrolling intensity =====
  Future<bool> _scrollDownTimes(int times, {int delayMs = 60}) async {
    if (onScrollDown == null) return false;
    for (var i = 0; i < times; i++) {
      await onScrollDown!();
      if (delayMs > 0) await Future.delayed(Duration(milliseconds: delayMs));
    }
    return true;
  }

  Future<bool> _scrollUpTimes(int times, {int delayMs = 60}) async {
    if (onScrollUp == null) return false;
    for (var i = 0; i < times; i++) {
      await onScrollUp!();
      if (delayMs > 0) await Future.delayed(Duration(milliseconds: delayMs));
    }
    return true;
  }

  // ====== Commands ======
  Future<void> _handleCommand(String cmd) async {
    // ----- تشغيل/إيقاف المساعد -----
    if (_match(cmd, [
      r'^(?:توقف|هاهيه|هاهي|انتهى|كافي)$',
      r'^(?:توقف\s*فوراً|توقف\s*فورا)$'
    ])) { await setEnabled(false); return _ok('توقفت'); }

    if (_match(cmd, [
      r'^(?:اشتغل|اعمل|ابدأ|ابدا)(?:\s*فوراً|\s*فورا)?$',
      r'^(?:شغّل|شغل)\s*(?:المساعد)?$'
    ])) { await setEnabled(true); return _ok('بدأت العمل'); }

    // ----- أوامر فتح “الموجود قدّامي” بحسب الشاشة/السوق/الدردشة -----
    // عام: "افتح صفحة <الاسم> قدامي/أمامي"
    final openFront = RegExp(r'^(?:افتح|عرض)\s*(?:صفحه|صفحة)?\s+(.+?)\s*(?:قدامي|امامي)$', caseSensitive: false).firstMatch(cmd);
    if (openFront != null) {
      final name = openFront.group(1)!.trim();
      final ok = await openEntityByName(_currentScope.isEmpty ? 'friends' : _currentScope, name);
      return ok ? _ok('فتحته') : _fail('لم أجد ما تطلبه أمامك');
    }

    // الدردشة: "افتح المحادثة مع <الاسم> (قدامي)"
    final openChat = RegExp(r'^(?:افتح|عرض)\s*(?:محادثه|محادثة|دردشه|دردشة|شات)\s*(?:مع)?\s+(.+?)(?:\s*(?:قدامي|امامي))?$', caseSensitive: false).firstMatch(cmd);
    if (openChat != null) {
      final name = openChat.group(1)!.trim();
      final ok = await openEntityByName('chats', name);
      return ok ? _ok('فتحت المحادثة') : _fail('لم أجد المحادثة');
    }

    // السوق: "افتح منتج <اسم|ID> (قدامي)" أو "افتح <اسم> من السوق"
    final openMarket1 = RegExp(r'^(?:افتح|عرض)\s*(?:منتج|بضاعه|سلعه)\s+(.+?)(?:\s*(?:قدامي|امامي))?$', caseSensitive: false).firstMatch(cmd);
    if (openMarket1 != null) {
      final name = openMarket1.group(1)!.trim();
      final ok = await openEntityByName('market', name);
      return ok ? _ok('فتحت المنتج') : _fail('لم أجد المنتج');
    }
    final openMarket2 = RegExp(r'^(?:افتح|عرض)\s+(.+?)\s*(?:من)?\s*(?:السوق|المتجر|الماركت|الماركت\s*بليس)$', caseSensitive: false).firstMatch(cmd);
    if (openMarket2 != null) {
      final name = openMarket2.group(1)!.trim();
      final ok = await openEntityByName('market', name);
      return ok ? _ok('فتحت من السوق') : _fail('لم أجد المطلوب في السوق');
    }

    // ----- تنقّل -----
    if (_match(cmd, [
      r'(?:افتح|روح|انتقل|اذهب)\s*(?:الى|إلى)?\s*(?:ملفي|حسابي|الملف\s*الشخصي|بروفايلي)',
      r'الملف\s*الشخصي|حسابي|بروفايلي'
    ])) { setCurrentScope('profile'); return _navigateOk(routeProfile, 'فتحت الملف الشخصي'); }

    if (_match(cmd, [
      r'(?:افتح|روح|اذهب)\s*(?:الى|إلى)?\s*(?:المنشورات|الرئيسيه|الهوم|البوستات)',
      r'المنشورات|الرئيسيه|الهوم|بوستات'
    ])) { setCurrentScope('posts'); return _navigateOk(routePosts, 'فتحت صفحة المنشورات'); }

    if (_match(cmd, [
      r'(?:افتح|روح).*(?:الاعدادات|الإعدادات|اعدادات\s*الحساب|إعدادات\s*الحساب)',
      r'(?:الاعدادات|الإعدادات)(?:\s*الحساب)?'
    ])) { return _navigateOk(routeSettings, 'فتحت إعدادات المساعد'); }

    if (_match(cmd, [
      r'(?:الاشعارات|الإشعارات|التنبيهات)',
      r'(?:افتح|روح).*(?:الاشعارات|الإشعارات|التنبيهات)'
    ])) { return _navigateOk(routeNotifications, 'فتحت الإشعارات'); }

    if (_match(cmd, [
      r'(?:رسائل|شات|دردشه|دردشة)|(?:افتح|روح).*(?:الرسائل|الدردشه|الدردشة|الشات)'
    ])) { setCurrentScope('chats'); return _navigateOk(routeMessages, 'فتحت الرسائل'); }

    if (_match(cmd, [
      r'(?:المحفوظات|المنشورات\s*المحفوظ[هة]|سيف)',
      r'(?:افتح|روح).*(?:المحفوظات|المحفوظ)'
    ])) { return _navigateOk(routeSaved, 'فتحت المنشورات المحفوظة'); }

    if (_match(cmd, [r'(?:طلبات\s*الصداقة|الأصدقاء|الاصدقاء|قائمة\s*(?:الأصدقاء|الاصدقاء))'])) {
      setCurrentScope('friends'); return _navigateOk(routeFriends, 'فتحت الأصدقاء');
    }

    if (_match(cmd, [r'(?:القصص|ستوري|قصتي|قصصي)'])) { return _navigateOk(routeStories, 'فتحت القصص'); }

    if (_match(cmd, [r'(?:السوق|المتجر|الماركت|الماركت\s*بليس|market)'])) {
      setCurrentScope('market'); return _navigateOk(routeMarketplace, 'فتحت السوق');
    }

    if (_match(cmd, [r'(?:السله|السلة|الكارت|عربة\s*الشراء)'])) { return _navigateOk(routeCart, 'فتحت السلة'); }
    if (_match(cmd, [r'(?:الطلبات|مشترياتي|اوردرات|orders)'])) { return _navigateOk(routeOrders, 'فتحت الطلبات'); }
    if (_match(cmd, [r'(?:المحظورين|قائمة\s*المحظورين|blocked)'])) { return _navigateOk(routeBlocked, 'فتحت قائمة المحظورين'); }
    if (_match(cmd, [r'(?:الخصوصيه|خصوصيه|اعدادات\s*الخصوصيه|إعدادات\s*الخصوصيه|privacy)'])) { return _navigateOk(routePrivacy, 'فتحت إعدادات الخصوصية'); }
    if (_match(cmd, [r'(?:لوحه\s*التحكم|لوحة\s*التحكم|الاداره|الإدارة|ادمن|admin)'])) { return _navigateOk(routeAdmin, 'فتحت لوحة التحكم'); }

    if (_match(cmd, [r'(?:رجوع|عوده|عودة|ارجع|ارجعي|ارجع\s*للخلف)'])) { _pop(); return _ok('رجعنا للخلف'); }

    // ----- منشورات -----
    final pid = getCurrentPostId?.call();

    // لايك/قلب "في النصف"
    if (_match(cmd, [
      r'(?:اضغط|اعطي|اعطِ|أعطي)\s*(?:لايك|قلب)\s*(?:لل)?(?:منشور)?\s*(?:في)?\s*(?:النصف)$',
      r'^(?:قلب|لايك)\s*(?:في)?\s*(?:النصف)$'
    ])) {
      if (pid != null && onLike != null) { await onLike!(pid); return _ok('تم الإعجاب'); }
      return _fail('لا أستطيع عمل إعجاب الآن');
    }

    // حفظ "في النصف"
    if (_match(cmd, [
      r'^(?:احفظ)\s*(?:ال)?(?:منشور)?\s*(?:في)?\s*(?:النصف)$',
      r'^(?:احفظ\s*المنشور\s*في\s*النصف)$'
    ])) {
      if (pid != null && onSave != null) { await onSave!(pid); return _ok('تم الحفظ'); }
      return _fail('لا أستطيع حفظ المنشور الآن');
    }

    // مشاركة "في النصف" (+ خيار انزل بعدها)
    if (_match(cmd, [r'(?:شارك|مشاركه|مشاركة)\s*(?:ال)?(?:منشور)?\s*(?:في)?\s*(?:النصف)'])) {
      if (pid != null && onShare != null) {
        await onShare!(pid);
        if (_match(cmd, [r'(?:انزل|نزل|حدر)'])) { await _scrollDownTimes(2); }
        return _ok('تمت المشاركة');
      }
      return _fail('لا أستطيع مشاركة المنشور الآن');
    }

    if (_match(cmd, [r'(?:تعليق|افتح\s*التعليقات|شوف\s*التعليقات|عرض\s*التعليقات)'])) {
      if (pid != null && onOpenComments != null) { await onOpenComments!(pid); return _ok('فتحت التعليقات'); }
      return _fail('لا أستطيع فتح التعليقات الآن');
    }
    if (_match(cmd, [r'(?:احذف\s*المنشور|حذف\s*المنشور|امسح\s*المنشور)'])) {
      if (pid != null && onDelete != null) { await onDelete!(pid); return _ok('حُذف المنشور'); }
      return _fail('لا أستطيع حذف المنشور الآن');
    }
    if (_match(cmd, [r'(?:عدّل|تعديل|تحرير)\s*(?:المنشور)?'])) {
      if (pid != null && onEdit != null) { await onEdit!(pid); return _ok('فتح تعديل المنشور'); }
      return _fail('لا أستطيع تعديل المنشور الآن');
    }
    if (_match(cmd, [r'(?:ابلاغ|تبليغ|بلغ)\s*(?:عن)?\s*(?:المنشور)?'])) {
      if (pid != null && onReport != null) { await onReport!(pid); return _ok('تم إرسال البلاغ'); }
      return _fail('لا أستطيع الإبلاغ الآن');
    }
    if (_match(cmd, [r'(?:اكتب|انشر|أكتب)\s*(?:منشور|بوست)?', r'(?:منشور|بوست)\s*جديد'])) {
      if (onCreatePost != null) { await onCreatePost!(); return _ok('جاهز لكتابة منشور جديد'); }
      return _fail('لا أستطيع فتح إنشاء منشور الآن');
    }
    if (_match(cmd, [r'(?:حدث|تحديث|رفريش|حدث\s*الصفحه|حدث\s*الصفحة|أعد\s*التحديث)'])) {
      if (onRefresh != null) { await onRefresh!(); return _ok('تم التحديث'); }
      return _fail('لا أستطيع التحديث الآن');
    }
    if (_match(cmd, [r'(?:البوست|المنشور)\s*(?:التالي|الجاي|next)'])) {
      if (onNextPost != null) { await onNextPost!(); return _ok('انتقلت للمنشور التالي'); }
      return _fail('لا أستطيع الانتقال الآن');
    }
    if (_match(cmd, [r'(?:البوست|المنشور)\s*(?:السابق|اللي قبل|previous|prev)'])) {
      if (onPrevPost != null) { await onPrevPost!(); return _ok('رجعت للمنشور السابق'); }
      return _fail('لا أستطيع الرجوع الآن');
    }

    // ----- Scroll Down -----
    if (_match(cmd, [
      r'(?:انزل|نزل|حدر)\s*(?:لل?اسفل|جوه|جوة)?\s*(?:بسرعه|بسرعة)$',
      r'^(?:انزل|نزل|حدر)\s*بسرعه$'
    ])) {
      final ok = await _scrollDownTimes(6, delayMs: 35);
      return ok ? _ok('نزلت بسرعة') : _fail('لا أستطيع التمرير الآن');
    }
    if (_match(cmd, [
      r'(?:انزل|نزل|حدر)\s*(?:لل?اسفل|جوه|جوة)?\s*(?:ببط[ءئ]|ببطئ|على?\s*الكي?ف|علكيف|علكيفك)$',
      r'^(?:انزل\s*ببط[ءئ]|انزل\s*علكيف|انزل\s*علكيفك)$',
      r'^(?:حدر\s*جوه\s*ببط[ءئ])$'
    ])) {
      final ok = await _scrollDownTimes(1, delayMs: 80);
      return ok ? _ok('نزلت ببطء') : _fail('لا أستطيع التمرير الآن');
    }
    if (_match(cmd, [
      r'^(?:انزل|نزل|حدر)(?:\s*(?:لل?اسفل|جوه|جوة))?$',
      r'^(?:انزل\s*للاسفل|حدر\s*للاسفل)$',
      r'^(?:انزل\s*جوه\s*بالمنشور(?:ات)?)$',
      r'^(?:انزل\s*جوه\s*بالمنشورات)$'
    ])) {
      final times = _match(cmd, [r'بالمنشورات']) ? 3 : 2;
      final ok = await _scrollDownTimes(times, delayMs: 50);
      return ok ? _ok('تم التمرير للأسفل') : _fail('لا أستطيع التمرير الآن');
    }
    if (_match(cmd, [r'(?:قلب|قلّب)\s*(?:في)?\s*(?:المنشور)\s*للاسفل'])) {
      final ok = await _scrollDownTimes(2, delayMs: 50);
      return ok ? _ok('تم التمرير للأسفل') : _fail('لا أستطيع التمرير الآن');
    }

    // ----- Scroll Up -----
    if (_match(cmd, [
      r'(?:اصعد|اطلع|اطلع\s*فوك|اصعد\s*فوك)\s*(?:بسرعه|بسرعة)$',
      r'^(?:اصعد\s*بسرعه|اصعد\s*بسرعة)$'
    ])) {
      final ok = await _scrollUpTimes(6, delayMs: 35);
      return ok ? _ok('صعدت بسرعة') : _fail('لا أستطيع التمرير الآن');
    }
    if (_match(cmd, [
      r'(?:اصعد|اطلع|اطلع\s*فوك|اصعد\s*فوك)\s*(?:ببط[ءئ]|ببطئ|على?\s*الكي?ف|علكيف|علكيفك)$',
      r'^(?:اصعد\s*علكيف|اصعد\s*علكيفك)$'
    ])) {
      final ok = await _scrollUpTimes(1, delayMs: 80);
      return ok ? _ok('صعدت ببطء') : _fail('لا أستطيع التمرير الآن');
    }
    if (_match(cmd, [
      r'^(?:اصعد|اطلع|اطلع\s*فوك|اصعد\s*فوك)$',
      r'^(?:اصعد\s*فوك\s*بالمنشورات)$'
    ])) {
      final times = _match(cmd, [r'بالمنشورات']) ? 3 : 2;
      final ok = await _scrollUpTimes(times, delayMs: 50);
      return ok ? _ok('تم التمرير للأعلى') : _fail('لا أستطيع التمرير الآن');
    }
    if (_match(cmd, [r'(?:قلب|قلّب)\s*(?:في)?\s*(?:المنشور)\s*للاع?لى'])) {
      final ok = await _scrollUpTimes(2, delayMs: 50);
      return ok ? _ok('تم التمرير للأعلى') : _fail('لا أستطيع التمرير الآن');
    }

    // افتح بوست بالمعرّف
    final postId = _extractFirst(cmd, r'(?:افتح|عرض)\s*(?:بوست|منشور)\s+([a-z0-9\-]+)');
    if (postId != null) {
      if (onOpenPostById != null) { await onOpenPostById!(postId); return _ok('فتحت المنشور $postId'); }
      return _fail('لا أستطيع فتح المنشور بهذا المعرّف الآن');
    }

    // ----- حساب -----
    if (_match(cmd, [r'(?:سجل|سجّل)\s*(?:دخول|الدخول)|(?:تسجيل\s*الدخول)'])) {
      if (onLogin != null) { await onLogin!(); return _ok('سجلت الدخول'); }
      return _fail('لا أستطيع تنفيذ تسجيل الدخول الآن');
    }
    if (_match(cmd, [r'(?:سجل|سجّل)\s*(?:خروج|الخروج)|(?:تسجيل\s*الخروج)'])) {
      if (onLogout != null) { await onLogout!(); return _ok('سجلت الخروج'); }
      return _fail('لا أستطيع تنفيذ تسجيل الخروج الآن');
    }

    // فتح حساب بالاسم/ID
    final profName = _extractFirst(cmd, r'(?:افتح|عرض|روح)\s*(?:الى|إلى)?\s*(?:حساب|ملف)\s+(.+)');
    if (profName != null && !_looksLikeId(profName)) {
      if (onOpenProfileByName != null) { await onOpenProfileByName!(profName); return _ok('فتحت حساب $profName'); }
      return _fail('لا أستطيع فتح الحساب بالاسم الآن');
    }
    final profId = _extractFirst(cmd, r'(?:افتح|عرض|روح)\s*(?:الى|إلى)?\s*(?:حساب|ملف)\s+([a-z0-9\-]+)');
    if (profId != null) {
      if (onOpenProfileById != null) { await onOpenProfileById!(profId); return _ok('فتحت الحساب $profId'); }
      return _fail('لا أستطيع فتح الحساب بالمعرّف الآن');
    }

    // إظهار/إخفاء بيانات التواصل
    if (_match(cmd, [r'(?:اظهر|أظهر|بين|أعرض)\s*(?:الايميل|الإيميل|البريد)'])) {
      if (onShowEmail != null) { await onShowEmail!(); return _ok('أظهرت البريد الإلكتروني'); }
      return _fail('لا أستطيع إظهار البريد الآن');
    }
    if (_match(cmd, [r'(?:اخف|أخف|اخفي|إخفاء)\s*(?:الايميل|الإيميل|البريد)'])) {
      if (onHideEmail != null) { await onHideEmail!(); return _ok('أخفيت البريد الإلكتروني'); }
      return _fail('لا أستطيع إخفاء البريد الآن');
    }
    if (_match(cmd, [r'(?:اظهر|أظهر|بين)\s*(?:الرقم|الهاتف|الموبايل)'])) {
      if (onShowPhone != null) { await onShowPhone!(); return _ok('أظهرت رقم الهاتف'); }
      return _fail('لا أستطيع إظهار الهاتف الآن');
    }
    if (_match(cmd, [r'(?:اخف|أخف|اخفي|إخفاء)\s*(?:الرقم|الهاتف|الموبايل)'])) {
      if (onHidePhone != null) { await onHidePhone!(); return _ok('أخفيت رقم الهاتف'); }
      return _fail('لا أستطيع إخفاء الهاتف الآن');
    }

    // صورة الملف والغلاف
    if (_match(cmd, [
      r'(?:غير|تغيير|بدل|بدّل)\s*(?:صوره|صورة)?\s*(?:الملف|البروفايل|الصوره\s*الشخصيه|الصورة\s*الشخصية)',
      r'(?:صوره|صورة)\s*(?:جديده|جديدة)\s*(?:ل)?(?:ملفي|لبروفايلي|للبروفايل)'
    ])) {
      if (onChangeAvatar != null) { await onChangeAvatar!(); return _ok('جاهز لتغيير صورة الملف'); }
      return _fail('لا أستطيع تغيير صورة الملف الآن');
    }

    if (_match(cmd, [
      r'(?:غير|تغيير|بدل|بدّل|عدّل|تعديل)\s*(?:الغلاف|الكفر|cover)',
      r'(?:حذف|امسح)\s*(?:الغلاف|الكفر)',
      r'(?:اعاده|اعادة|إعادة)\s*(?:ال)?تموضع\s*(?:الغلاف|الكفر)'
    ])) {
      if (onChangeCover != null) { await onChangeCover!(); return _ok('فتح إعدادات الغلاف'); }
      return _fail('لا أستطيع تعديل الغلاف الآن');
    }

    // ----- بحث -----
    final q = _extractFirst(cmd, r'(?:ابحث|بحث|فتش|دور)(?:\s+عن)?\s+(.+)');
    if (q != null) {
      if (onSearch != null) { await onSearch!(q); return _ok('بحثت عن $q'); }
      return _fail('لا أستطيع تنفيذ البحث الآن');
    }

    // ----- سوق مباشر بالـ ID -----
    final productId = _extractFirst(cmd, r'(?:افتح|عرض)\s*(?:منتج|بضاعه|سلعه)\s+([a-z0-9\-]+)');
    if (productId != null) {
      if (onOpenProductById != null) { await onOpenProductById!(productId); return _ok('فتحت المنتج $productId'); }
      return _fail('لا أستطيع فتح المنتج الآن');
    }

    await _speakIfNotSilent('لم أفهم الأمر، كرر لو سمحت');
    _log('Unknown command: "$cmd"');
  }

  // ====== Helpers ======
  Future<void> _navigateOk(String route, String msg) async {
    _navigate(route);
    await _ok(msg);
  }

  void _navigate(String route) {
    final nav = _navKey?.currentState;
    if (nav == null) return;
    nav.pushNamed(route);
  }

  void _pop() {
    final nav = _navKey?.currentState;
    if (nav == null) return;
    if (nav.canPop()) nav.pop();
  }

  Future<void> _ok(String msg) async { _log('OK: $msg'); await _speakIfNotSilent(msg); }
  Future<void> _fail(String msg) async { _log('FAIL: $msg'); await _speakIfNotSilent(msg); }

  Future<void> _speakIfNotSilent(String text) async { if (_silentMode) return; await _speak(text); }

  String _normalize(String s) {
    var t = s.toLowerCase().trim();
    const diacritics = ['َ','ً','ُ','ٌ','ِ','ٍ','ْ','ّ','ٰ'];
    for (final d in diacritics) { t = t.replaceAll(d, ''); }
    t = t
        .replaceAll('إ', 'ا')
        .replaceAll('أ', 'ا')
        .replaceAll('آ', 'ا')
        .replaceAll('ى', 'ي')
        .replaceAll('ة', 'ه')
        .replaceAll('ؤ', 'و')
        .replaceAll('ئ', 'ي');
    t = t.replaceAll('ـ', ''); // إزالة التطويل

    // أرقام عربية → لاتينية
    const arNums = ['٠','١','٢','٣','٤','٥','٦','٧','٨','٩'];
    for (var i = 0; i < arNums.length; i++) { t = t.replaceAll(arNums[i], '$i'); }

    t = t.replaceAll(RegExp(r'\s+'), ' ');
    return t;
  }

  bool _match(String text, List<String> patterns) {
    for (final p in patterns) {
      final re = RegExp(p, caseSensitive: false);
      if (re.hasMatch(text)) return true;
    }
    return false;
  }

  String? _extractFirst(String text, String pattern) {
    final re = RegExp(pattern, caseSensitive: false);
    final m = re.firstMatch(text);
    if (m != null && m.groupCount >= 1) return m.group(1)?.trim();
    return null;
  }

  bool _looksLikeId(String s) {
    return RegExp(r'^[a-z0-9\-]{6,}$').hasMatch(s.trim());
  }

  void _log(Object msg) {
    if (kDebugMode) {
      // ignore: avoid_print
      print('[VoiceAssistant] $msg');
    }
  }
}
