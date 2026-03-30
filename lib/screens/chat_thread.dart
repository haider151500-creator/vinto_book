// lib/screens/chat_thread.dart
import 'package:flutter/material.dart';
import 'package:flutter/services.dart'; // Clipboard + SystemMouseCursors
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../providers/message_provider.dart';
import '../services/privacy_service.dart';
import 'posts/post_details_screen.dart'; // ✅ تغيير إلى شاشة تفاصيل المنشور

class ChatThreadScreen extends StatefulWidget {
  static const String routeName = '/chat/thread';

  /// يمكن تمرير threadId أو otherUserId.
  /// لو تم تمرير الاثنين سيتم تفضيل threadId كما هو متوقع.
  final String? threadId;
  final String? otherUserId; // اختياري
  final String? otherName; // اختياري (للعرض المبدئي فقط)

  const ChatThreadScreen({
    super.key,
    this.threadId,
    this.otherUserId,
    this.otherName,
  });

  /// يدعم:
  /// - {'threadId': '...'}
  /// - {'otherUserId': '...', 'otherName'?: '...'}
  /// - أو تمرير otherUserId كسلسلة لوحدها
  static ChatThreadScreen fromRouteSettings(RouteSettings settings) {
    final args = settings.arguments;
    if (args is Map) {
      final threadId = args['threadId'] as String?;
      final otherUserId = args['otherUserId'] as String?;
      final otherName = args['otherName'] as String?;
      if ((threadId != null && threadId.isNotEmpty) ||
          (otherUserId != null && otherUserId.isNotEmpty)) {
        return ChatThreadScreen(
          threadId: threadId,
          otherUserId: otherUserId,
          otherName: otherName,
        );
      }
    } else if (args is String && args.isNotEmpty) {
      // سماح بتمرير userId خام لفتح/إنشاء DM مباشرة
      return ChatThreadScreen(otherUserId: args);
    }
    throw ArgumentError(
      'ChatThreadScreen requires one of: {threadId: String} OR {otherUserId: String}',
    );
  }

  @override
  State<ChatThreadScreen> createState() => _ChatThreadScreenState();
}

class _ChatThreadScreenState extends State<ChatThreadScreen> {
  final _controller = TextEditingController();
  final _listController = ScrollController();

  bool _sending = false;
  bool _loading = true;

  // Supabase / خصوصية
  final _sb = Supabase.instance.client;
  final _privacy = PrivacyService();
  RealtimeChannel? _privacyCh;

  // معرّف الخيط الفعلي الموحّد (قد يأتي من threadId أو يُنشأ من otherUserId)
  String? _tid;

  // معلومات الطرف الآخر
  String? _peerUserId; // يُستنتج من threads_users إن لم يُمرَّر
  String? _otherName; // اسم العرض النهائي
  String? _otherAvatarUrl; // رابط صورة https إن وُجد
  bool _otherLockedMessages = false; // لو عندك حقل مماثل

  // صلاحيات
  bool _canMessage = true;
  bool _iBlockedOther = false;
  bool _blockedMe = false;

  // UI
  bool _showScrollToBottom = false;
  int _lastMsgCount = 0;

  // ===== وضع بديل إذا فشل المزوّد بسبب أعمدة غير موجودة =====
  bool _usingFallback = false;
  final List<ChatMessage> _fallbackMessages = [];
  RealtimeChannel? _fallbackCh;

  @override
  void initState() {
    super.initState();
    _otherName = widget.otherName; // عرض اسم مبدئي لو متاح
    _resolveAndOpen();

    _listController.addListener(() {
      final atBottom = !_listController.hasClients
          ? true
          : _listController.offset >=
              (_listController.position.maxScrollExtent - 48);
      if (_showScrollToBottom == atBottom) return;
      setState(() => _showScrollToBottom = !atBottom);
    });

    // ✅ التمرير إلى الأسفل بعد بناء الواجهة بالكامل مع تأخير أطول
    WidgetsBinding.instance.addPostFrameCallback((_) {
      Future.delayed(const Duration(milliseconds: 300), () {
        _scrollToBottom();
      });
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    _listController.dispose();
    _teardownPrivacyRealtime();
    _teardownFallbackRealtime();
    super.dispose();
  }

  // يحوّل مسار Storage إلى رابط عام (احتياطي؛ المزوّد أصلاً يحوّل)
  String? _toPublicUrl(String? value) {
    if (value == null || value.trim().isEmpty) return null;
    final v = value.trim();
    if (v.startsWith('http://') || v.startsWith('https://')) return v;
    final parts = v.split('/');
    if (parts.length < 2) return null;
    final bucket = parts.first;
    final path = parts.skip(1).join('/');
    try {
      return _sb.storage.from(bucket).getPublicUrl(path);
    } catch (_) {
      return null;
    }
  }

  /// يضمن وجود صف للمستخدم الحالي في profiles بدون الكتابة فوق اسم موجود.
  Future<void> _ensureCurrentUserProfile() async {
    final user = _sb.auth.currentUser;
    if (user == null) return;

    final existing = await _sb
        .from('profiles')
        .select('id,name,avatar_url')
        .eq('id', user.id)
        .maybeSingle();

    final meta = user.userMetadata ?? const {};
    final metaName = (meta['name'] as String?)?.trim();
    final metaAvatar = (meta['avatar_url'] as String?)?.trim();

    if (existing == null) {
      final insert = <String, dynamic>{'id': user.id};
      if (metaName != null && metaName.isNotEmpty) insert['name'] = metaName;
      if (metaAvatar != null && metaAvatar.isNotEmpty) {
        insert['avatar_url'] = metaAvatar;
      }
      await _sb.from('profiles').insert(insert);
    } else {
      final currentName = (existing['name'] as String?)?.trim();
      final currentAvatar = (existing['avatar_url'] as String?)?.trim();
      final update = <String, dynamic>{};

      if ((currentName == null || currentName.isEmpty) &&
          (metaName != null && metaName.isNotEmpty)) {
        update['name'] = metaName;
      }
      if (metaAvatar != null &&
          metaAvatar.isNotEmpty &&
          metaAvatar != currentAvatar) {
        update['avatar_url'] = metaAvatar;
      }
      if (update.isNotEmpty) {
        await _sb.from('profiles').update(update).eq('id', user.id);
      }
    }
  }

  bool _looksMissingColumnError(Object e) {
    final s = e.toString().toLowerCase();
    // رمز Postgres 42703 أو رسالة "does not exist"
    return s.contains('42703') || s.contains('does not exist');
  }

  Future<void> _resolveAndOpen() async {
    try {
      await _ensureCurrentUserProfile();

      final prov = context.read<MessageProvider>();

      // 1) حلّ المعرّف: إمّا threadId مباشر، أو إنشاء/استرجاع DM من otherUserId
      if (widget.threadId != null && widget.threadId!.isNotEmpty) {
        _tid = widget.threadId!;
      } else if (widget.otherUserId != null && widget.otherUserId!.isNotEmpty) {
        // هذا يضمن الحصول على نفس الخيط دائمًا
        _tid = await prov.openOrCreateDmWith(widget.otherUserId!);
      } else {
        throw StateError('لا يوجد threadId ولا otherUserId لفتح المحادثة.');
      }

      // 2) افتح الخيط وفعّل Realtime عبر المزوّد
      try {
        await prov.openThread(_tid!);
        _usingFallback = false;
      } catch (e) {
        // لو المزوّد فشل بسبب أعمدة غير موجودة => فعّل الوضع البديل
        if (_looksMissingColumnError(e)) {
          _usingFallback = true;
          await _loadMessagesFallback();
          _watchMessagesFallback(_tid!);
        } else {
          rethrow;
        }
      }

      // 3) جهّز عنوان الهيدر (الاسم/الصورة) عبر المزوّد
      await _ensureHeaderFromProvider();

      // 4) ✅ تأخير أطول ثم التمرير إلى الأسفل (آخر رسالة)
      if (mounted) {
        await Future.delayed(const Duration(milliseconds: 500));
        _scrollToBottom();
      }

      // 5) احسب الخصوصية والبنرات (إن وجد peer)
      await _computePrivacyAndBlocks();
      _setupPrivacyRealtime();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('خطأ في فتح المحادثة: $e'),
          backgroundColor: Colors.red,
        ),
      );
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// يجلب otherUserId والاسم/الصورة عبر MessageProvider (موحّد)
  Future<void> _ensureHeaderFromProvider() async {
    final prov = context.read<MessageProvider>();

    // حدّد peerId:
    _peerUserId =
        widget.otherUserId ?? await prov.fetchOtherUserIdForThread(_tid!);

    // جلب البروفايل
    if (_peerUserId != null && _peerUserId!.isNotEmpty) {
      final p = await prov.fetchUserProfile(_peerUserId!);
      setState(() {
        _otherName = (p?.name?.trim().isNotEmpty ?? false)
            ? p!.name!.trim()
            : (widget.otherName ?? 'محادثة');
        _otherAvatarUrl = _toPublicUrl(p?.avatarUrl) ?? p?.avatarUrl;
      });
    } else {
      setState(() {
        _otherName = widget.otherName ?? 'محادثة';
        _otherAvatarUrl = null;
      });
    }
  }

  Future<void> _computePrivacyAndBlocks() async {
    final me = _sb.auth.currentUser?.id;
    final other = _peerUserId;
    if (me == null || other == null || other.isEmpty) return;

    try {
      final canMsg = await _privacy.canMessageUser(ownerId: other, viewerId: me);

      final blk = await _sb
          .from('blocks')
          .select('blocker_id,blocked_id')
          .or(
            'and(blocker_id.eq.$me,blocked_id.eq.$other),and(blocker_id.eq.$other,blocked_id.eq.$me)',
          );

      bool iBlocked = false;
      bool heBlocked = false;
      for (final r in (blk as List)) {
        if (r['blocker_id'] == me && r['blocked_id'] == other) iBlocked = true;
        if (r['blocker_id'] == other && r['blocked_id'] == me) heBlocked = true;
      }

      if (mounted) {
        setState(() {
          _canMessage = canMsg && !iBlocked && !heBlocked && !_otherLockedMessages;
          _iBlockedOther = iBlocked;
          _blockedMe = heBlocked;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _canMessage = !_otherLockedMessages);
    }
  }

  void _setupPrivacyRealtime() {
    _teardownPrivacyRealtime();
    final me = _sb.auth.currentUser?.id;
    final other = _peerUserId;
    if (me == null || other == null || other.isEmpty) return;

    _privacyCh = _privacy.watchFlags(other, onData: (_) async {
      await _computePrivacyAndBlocks();
    });
  }

  void _teardownPrivacyRealtime() {
    if (_privacyCh != null) {
      _sb.removeChannel(_privacyCh!);
      _privacyCh = null;
    }
  }

  // ===== تحميل/Realtime بديلين بأعمدة موجودة فقط =====
  Future<void> _loadMessagesFallback() async {
    final rows = await _sb
        .from('messages')
        .select('id,thread_id,sender_id,body,attachment_url,created_at,sent_at,read_at,payload')
        .eq('thread_id', _tid!)
        .order('created_at', ascending: true); // ✅ ترتيب تصاعدي (الأقدم أولاً)

    _fallbackMessages
      ..clear()
      ..addAll((rows as List).map((e) => ChatMessage.fromMap(
            Map<String, dynamic>.from(e as Map),
          )));
    setState(() {}); // حدث الشاشة
  }

  void _watchMessagesFallback(String threadId) {
    _teardownFallbackRealtime();

    _fallbackCh = _sb.channel('messages_thread_fallback_$threadId');

    _fallbackCh!
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'public',
          table: 'messages',
          callback: (payload) {
            final newRow = payload.newRecord;
            if (newRow == null) return;
            final row = Map<String, dynamic>.from(newRow as Map);
            if (row['thread_id']?.toString() != threadId) return;

            final msg = ChatMessage.fromMap(row);
            if (_fallbackMessages.any((m) => m.id == msg.id)) return;

            setState(() {
              _fallbackMessages.add(msg); // ✅ إضافة في النهاية
            });
            
            // ✅ التمرير إلى الأسفل عند إضافة رسالة جديدة
            WidgetsBinding.instance.addPostFrameCallback((_) {
              _scrollToBottom();
            });
          },
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.update,
          schema: 'public',
          table: 'messages',
          callback: (payload) {
            final newRow = payload.newRecord;
            if (newRow == null) return;
            final row = Map<String, dynamic>.from(newRow as Map);
            if (row['thread_id']?.toString() != threadId) return;

            final id = (row['id'] ?? '').toString();
            final i = _fallbackMessages.indexWhere((m) => m.id == id);
            if (i != -1) {
              setState(() {
                _fallbackMessages[i] = ChatMessage.fromMap(row);
              });
            }
          },
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.delete,
          schema: 'public',
          table: 'messages',
          callback: (payload) {
            final oldRow = payload.oldRecord;
            if (oldRow == null) return;
            final row = Map<String, dynamic>.from(oldRow as Map);
            if (row['thread_id']?.toString() != threadId) return;

            final id = (row['id'] ?? '').toString();
            setState(() {
              _fallbackMessages.removeWhere((m) => m.id == id);
            });
          },
        )
        .subscribe();
  }

  void _teardownFallbackRealtime() {
    if (_fallbackCh != null) {
      _sb.removeChannel(_fallbackCh!);
      _fallbackCh = null;
    }
  }

  Future<void> _send() async {
    final txt = _controller.text;
    if (txt.trim().isEmpty) return;

    if (!_canMessage) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('لا يمكنك الإرسال: المستخدم مقفل الرسائل أو يوجد حظر.'),
          backgroundColor: Colors.orange,
        ),
      );
      return;
    }

    setState(() => _sending = true);
    try {
      // الإرسال على الخيط الحالي صراحةً (الموحّد)
      await context.read<MessageProvider>().sendText(
            txt.trim(),
            threadId: _tid!,
          );
      _controller.clear();

      // ✅ تأخير أطول ثم التمرير إلى الأسفل بعد الإرسال
      await Future.delayed(const Duration(milliseconds: 200));
      if (mounted && _listController.hasClients) {
        _scrollToBottom();
      }
    } catch (e) {
      if (_looksMissingColumnError(e)) {
        // حتى في وضع المزوّد؛ لو فشل الإرسال بسبب أعمدة، نحدّث يدويًا بعد نجاح الإدراج من الـ RPC الداخلي
        await _loadMessagesFallback();
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('تعذّر الإرسال: $e'),
          backgroundColor: Colors.red,
        ),
      );
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  void _goToMessagesList() {
    Navigator.of(context).pushNamed('/messages_ps');
  }

  void _openOtherProfile() {
    final target = _peerUserId;
    if (target == null || target.isEmpty) return;
    Navigator.of(context).pushNamed('/profile', arguments: target);
  }

  /// ✅ دالة للتنقل إلى المنشور - معدلة لاستخدام شاشة تفاصيل المنشور
  void _navigateToPost(String postId) {
    if (postId.isEmpty) return;
    
    // ✅ استخدام المسار الجديد لشاشة تفاصيل المنشور
    Navigator.of(context).pushNamed(
      '/post-details', 
      arguments: postId,
    );
  }

  /// ✅ دالة لعرض محتوى المنشور المشارك (مصممة بشكل أنيق للوضع الليلي)
  Widget _buildSharedPostContent(ChatMessage message) {
    final payload = message.payload;
    if (payload == null) return const SizedBox.shrink();
    
    final postId = payload['post_id']?.toString() ?? '';
    final content = payload['content']?.toString() ?? '';
    final mediaUrl = payload['media_url']?.toString();
    final authorName = payload['authorName']?.toString() ?? 'مستخدم';
    final isMine = message.senderId == context.read<MessageProvider>().currentUserId;
    
    return Container(
      margin: const EdgeInsets.only(bottom: 4),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: isMine
              ? [Colors.blue.shade900.withOpacity(0.3), Colors.blue.shade800.withOpacity(0.5)]
              : [Colors.grey.shade800, Colors.grey.shade700],
        ),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () => _navigateToPost(postId),
          borderRadius: BorderRadius.circular(16),
          child: Container(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // رأس المنشور
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        color: isMine ? Colors.blue : Colors.grey,
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.share,
                        size: 12,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'منشور من $authorName',
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 13,
                          color: Colors.white,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                
                // محتوى المنشور
                if (content.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: Colors.white.withOpacity(0.1),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      content,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13,
                        color: Colors.white70,
                      ),
                    ),
                  ),
                ],
                
                // الصورة إن وجدت
                if (mediaUrl != null && mediaUrl.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: Image.network(
                      mediaUrl,
                      height: 100,
                      width: double.infinity,
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => Container(
                        height: 100,
                        color: Colors.grey[800],
                        child: const Center(
                          child: Icon(Icons.broken_image, size: 40, color: Colors.white54),
                        ),
                      ),
                    ),
                  ),
                ],
                
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: isMine ? Colors.blue : Colors.grey,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Text(
                    'اضغط لعرض المنشور',
                    style: TextStyle(
                      fontSize: 10,
                      color: Colors.white,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// ✅ دالة إظهار قائمة الخيارات عند الضغط المطول على الرسالة (مع تعديل الألوان)
  void _showMessageOptions(ChatMessage message) {
    final isMine = message.senderId == context.read<MessageProvider>().currentUserId;
    
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.grey[900],
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Wrap(
            children: [
              Container(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: Container(
                        width: 40,
                        height: 4,
                        decoration: BoxDecoration(
                          color: Colors.grey[600],
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    
                    // نسخ النص
                    if ((message.body ?? '').isNotEmpty)
                      ListTile(
                        leading: Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: Colors.blue.withOpacity(0.2),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: const Icon(Icons.copy, color: Colors.blue),
                        ),
                        title: const Text(
                          'نسخ النص',
                          style: TextStyle(color: Colors.white),
                        ),
                        subtitle: Text(
                          'نسخ محتوى الرسالة',
                          style: TextStyle(color: Colors.grey[400]),
                        ),
                        onTap: () {
                          Navigator.pop(ctx);
                          Clipboard.setData(ClipboardData(text: message.body!));
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('تم نسخ النص'),
                              backgroundColor: Colors.blue,
                            ),
                          );
                        },
                      ),
                    
                    // تعديل الرسالة (للمستخدم فقط)
                    if (isMine && (message.body ?? '').isNotEmpty)
                      ListTile(
                        leading: Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: Colors.green.withOpacity(0.2),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: const Icon(Icons.edit, color: Colors.green),
                        ),
                        title: const Text(
                          'تعديل الرسالة',
                          style: TextStyle(color: Colors.white),
                        ),
                        subtitle: Text(
                          'تغيير محتوى الرسالة',
                          style: TextStyle(color: Colors.grey[400]),
                        ),
                        onTap: () {
                          Navigator.pop(ctx);
                          _showEditMessageDialog(message);
                        },
                      ),
                    
                    // حذف الرسالة (للمستخدم فقط)
                    if (isMine)
                      ListTile(
                        leading: Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: Colors.red.withOpacity(0.2),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: const Icon(Icons.delete_outline, color: Colors.red),
                        ),
                        title: const Text(
                          'حذف الرسالة',
                          style: TextStyle(color: Colors.white),
                        ),
                        subtitle: Text(
                          'إزالة هذه الرسالة بشكل دائم',
                          style: TextStyle(color: Colors.grey[400]),
                        ),
                        onTap: () {
                          Navigator.pop(ctx);
                          _showDeleteMessageConfirmation(message);
                        },
                      ),
                    
                    // معلومات الرسالة
                    ListTile(
                      leading: Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: Colors.purple.withOpacity(0.2),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: const Icon(Icons.info_outline, color: Colors.purple),
                      ),
                      title: const Text(
                        'معلومات الرسالة',
                        style: TextStyle(color: Colors.white),
                      ),
                      subtitle: Text(
                        'أرسلت في ${_fmtDateTime(message.createdAt)}',
                        style: TextStyle(color: Colors.grey[400]),
                      ),
                      onTap: () {
                        Navigator.pop(ctx);
                        _showMessageInfo(message);
                      },
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  /// ✅ دالة عرض نافذة تعديل الرسالة (مع تعديل الألوان)
  void _showEditMessageDialog(ChatMessage message) {
    final TextEditingController editController = TextEditingController(text: message.body);
    
    showDialog(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          backgroundColor: Colors.grey[900],
          title: const Text(
            'تعديل الرسالة',
            style: TextStyle(color: Colors.white),
          ),
          content: TextField(
            controller: editController,
            maxLines: 3,
            style: const TextStyle(color: Colors.white),
            decoration: InputDecoration(
              hintText: 'اكتب الرسالة الجديدة...',
              hintStyle: TextStyle(color: Colors.grey[400]),
              border: const OutlineInputBorder(),
              enabledBorder: OutlineInputBorder(
                borderSide: BorderSide(color: Colors.grey[700]!),
              ),
              focusedBorder: OutlineInputBorder(
                borderSide: BorderSide(color: Colors.blue.shade700),
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text(
                'إلغاء',
                style: TextStyle(color: Colors.grey),
              ),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.green,
              ),
              onPressed: () async {
                final newText = editController.text.trim();
                if (newText.isEmpty) return;
                
                Navigator.pop(ctx);
                
                try {
                  final prov = context.read<MessageProvider>();
                  await prov.editMessage(
                    messageId: message.id,
                    newText: newText,
                  );
                  
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('تم تعديل الرسالة'),
                        backgroundColor: Colors.green,
                      ),
                    );
                  }
                } catch (e) {
                  if (!mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text('خطأ في التعديل: $e'),
                      backgroundColor: Colors.red,
                    ),
                  );
                }
              },
              child: const Text('حفظ'),
            ),
          ],
        );
      },
    );
  }

  /// ✅ دالة تأكيد حذف الرسالة (مع تعديل الألوان)
  void _showDeleteMessageConfirmation(ChatMessage message) {
    showDialog(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          backgroundColor: Colors.grey[900],
          title: const Text(
            'حذف الرسالة',
            style: TextStyle(color: Colors.white),
          ),
          content: const Text(
            'هل أنت متأكد من حذف هذه الرسالة؟ لا يمكن التراجع عن هذا الإجراء.',
            style: TextStyle(color: Colors.white70),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text(
                'إلغاء',
                style: TextStyle(color: Colors.grey),
              ),
            ),
            TextButton(
              style: TextButton.styleFrom(foregroundColor: Colors.red),
              onPressed: () async {
                Navigator.pop(ctx);
                
                try {
                  final prov = context.read<MessageProvider>();
                  await prov.deleteMessage(message.id);
                  
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('تم حذف الرسالة'),
                        backgroundColor: Colors.red,
                      ),
                    );
                  }
                } catch (e) {
                  if (!mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text('خطأ في الحذف: $e'),
                      backgroundColor: Colors.red,
                    ),
                  );
                }
              },
              child: const Text('حذف'),
            ),
          ],
        );
      },
    );
  }

  /// ✅ دالة عرض معلومات الرسالة (مع تعديل الألوان)
  void _showMessageInfo(ChatMessage message) {
    final isMine = message.senderId == context.read<MessageProvider>().currentUserId;
    
    showDialog(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          backgroundColor: Colors.grey[900],
          title: const Text(
            'معلومات الرسالة',
            style: TextStyle(color: Colors.white),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildInfoRow('المعرف', message.id),
              _buildInfoRow('المرسل', isMine ? 'أنت' : _otherName ?? 'مستخدم آخر'),
              _buildInfoRow('التاريخ', _fmtDateTime(message.createdAt)),
              if (message.sentAt != null)
                _buildInfoRow('وقت الإرسال', _fmtDateTime(message.sentAt!)),
              if (message.readAt != null)
                _buildInfoRow('وقت القراءة', _fmtDateTime(message.readAt!)),
              _buildInfoRow('الحالة', message.readAt != null ? 'مقروءة' : 'غير مقروءة'),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text(
                'إغلاق',
                style: TextStyle(color: Colors.blue),
              ),
            ),
          ],
        );
      },
    );
  }

  /// ✅ دالة مساعدة لبناء صف المعلومات (مع تعديل الألوان)
  Widget _buildInfoRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 80,
            child: Text(
              '$label:',
              style: const TextStyle(
                fontWeight: FontWeight.bold,
                color: Colors.blue,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(
                fontSize: 12,
                color: Colors.white70,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// ✅ دالة تنسيق التاريخ والوقت
  String _fmtDateTime(DateTime dt) {
    return '${dt.year}/${dt.month}/${dt.day} ${dt.hour}:${dt.minute.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final prov = context.watch<MessageProvider>();
    final msgs = _usingFallback ? _fallbackMessages : prov.messages;

    // تمرير تلقائي إلى الأسفل عند تغيّر عدد الرسائل (Realtime)
    if (msgs.length != _lastMsgCount) {
      _lastMsgCount = msgs.length;
      // ✅ استخدام jumpTo للتمرير الفوري إلى الأسفل مع تأخير
      WidgetsBinding.instance.addPostFrameCallback((_) {
        Future.delayed(const Duration(milliseconds: 100), () {
          if (_listController.hasClients) {
            _listController.jumpTo(_listController.position.maxScrollExtent);
          }
        });
      });
    }

    final blockedBanner = _blockedMe
        ? 'لا يمكنك التراسل: قام الطرف الآخر بحظرك.'
        : (_iBlockedOther ? 'لا يمكنك التراسل: قمتَ بحظر هذا المستخدم.' : null);

    return Scaffold(
      backgroundColor: Colors.black, // ✅ خلفية سوداء للصفحة
      appBar: AppBar(
        backgroundColor: Colors.black, // ✅ خلفية سوداء للـ AppBar
        iconTheme: const IconThemeData(color: Colors.white), // ✅ أيقونات بيضاء
        elevation: 0, // ✅ إزالة الظل
        titleSpacing: 0,
        title: InkWell(
          mouseCursor: SystemMouseCursors.click,
          onTap: _openOtherProfile,
          child: Row(
            children: [
              CircleAvatar(
                radius: 16,
                backgroundImage: _otherAvatarUrl != null && _otherAvatarUrl!.isNotEmpty
                    ? NetworkImage(_otherAvatarUrl!)
                    : null,
                backgroundColor: Colors.grey[800],
                child: (_otherAvatarUrl == null || _otherAvatarUrl!.isEmpty)
                    ? const Icon(Icons.person, size: 18, color: Colors.white)
                    : null,
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  (_otherName?.trim().isNotEmpty ?? false)
                      ? _otherName!.trim()
                      : 'محادثة',
                  style: const TextStyle(
                    color: Colors.white, // ✅ اسم المستخدم أبيض
                    fontWeight: FontWeight.bold,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
        actions: [
          // ✅ زر الاتصال الصوتي
          IconButton(
            mouseCursor: SystemMouseCursors.click,
            tooltip: 'اتصال صوتي',
            onPressed: () {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text('قريباً: مكالمات صوتية'),
                  backgroundColor: Colors.green,
                ),
              );
            },
            icon: const Icon(Icons.call, color: Colors.white),
          ),
          IconButton(
            mouseCursor: SystemMouseCursors.click,
            tooltip: 'الرسائل',
            onPressed: _goToMessagesList,
            icon: const Icon(Icons.forum_outlined, color: Colors.white),
          ),
        ],
      ),
      body: Column(
        children: [
          if (blockedBanner != null || _otherLockedMessages || !_canMessage)
            Container(
              width: double.infinity,
              color: Colors.grey[900],
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  const Icon(Icons.lock_outline, color: Colors.orange),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      blockedBanner ??
                          'قام المستخدم بقفل الرسائل — لا يمكنك إرسال رسائل جديدة.',
                      style: const TextStyle(
                        color: Colors.white70,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          Expanded(
            child: _loading
                ? const Center(
                    child: CircularProgressIndicator(
                      color: Colors.white,
                    ),
                  )
                : Stack(
                    children: [
                      ListView.builder(
                        controller: _listController,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 8),
                        itemCount: msgs.length,
                        itemBuilder: (_, i) {
                          final m = msgs[i];
                          final isMine = m.senderId == prov.currentUserId;
                          
                          // ✅ التحقق مما إذا كانت الرسالة تحتوي منشور مشارك
                          final isSharedPost = m.payload != null && 
                              m.payload!['type'] == 'shared_post';
                          
                          return Align(
                            alignment: isMine
                                ? Alignment.centerRight
                                : Alignment.centerLeft,
                            child: MouseRegion(
                              cursor: SystemMouseCursors.click,
                              child: GestureDetector(
                                onLongPress: () => _showMessageOptions(m),
                                child: Container(
                                  margin: const EdgeInsets.symmetric(
                                      vertical: 4, horizontal: 8),
                                  padding: const EdgeInsets.symmetric(
                                      vertical: 8, horizontal: 12),
                                  constraints:
                                      const BoxConstraints(maxWidth: 320),
                                  decoration: BoxDecoration(
                                    color: isMine
                                        ? Colors.blue.shade900.withOpacity(0.3)
                                        : Colors.grey.shade800.withOpacity(0.5),
                                    borderRadius: BorderRadius.circular(16),
                                    boxShadow: [
                                      BoxShadow(
                                        color: Colors.black.withOpacity(0.3),
                                        blurRadius: 4,
                                        offset: const Offset(0, 2),
                                      ),
                                    ],
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      // ✅ عرض محتوى المنشور المشارك
                                      if (isSharedPost)
                                        _buildSharedPostContent(m)
                                      else ...[
                                        if ((m.body ?? '').isNotEmpty)
                                          Text(
                                            m.body!,
                                            textAlign: isMine
                                                ? TextAlign.right
                                                : TextAlign.left,
                                            style: const TextStyle(
                                              fontSize: 14,
                                              color: Colors.white, // ✅ نص الرسالة أبيض
                                            ),
                                          )
                                        else if ((m.attachmentUrl ?? '')
                                            .isNotEmpty)
                                          Text(
                                            'مرفق: ${m.attachmentUrl}',
                                            style: TextStyle(
                                              fontStyle: FontStyle.italic,
                                              color: Colors.grey[400],
                                            ),
                                          ),
                                      ],
                                      const SizedBox(height: 4),
                                      Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Text(
                                            _fmtRelativeTime(m.createdAt),
                                            style: TextStyle(
                                              color: Colors.grey[400],
                                              fontSize: 11,
                                            ),
                                          ),
                                          if (m.readAt != null && isMine) ...[
                                            const SizedBox(width: 4),
                                            const Icon(
                                              Icons.done_all,
                                              size: 12,
                                              color: Colors.blue,
                                            ),
                                          ] else if (isMine) ...[
                                            const SizedBox(width: 4),
                                            const Icon(
                                              Icons.done,
                                              size: 12,
                                              color: Colors.grey,
                                            ),
                                          ],
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                      if (_showScrollToBottom)
                        Positioned(
                          right: 12,
                          bottom: 12,
                          child: FloatingActionButton.small(
                            backgroundColor: Colors.grey[800],
                            mouseCursor: SystemMouseCursors.click,
                            onPressed: () {
                              if (_listController.hasClients) {
                                _scrollToBottom();
                              }
                            },
                            child: const Icon(
                              Icons.keyboard_arrow_down,
                              color: Colors.white,
                            ),
                          ),
                        ),
                    ],
                  ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                  horizontal: 8.0, vertical: 6.0),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      mouseCursor: SystemMouseCursors.text,
                      controller: _controller,
                      enabled: _canMessage,
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) => _send(),
                      style: const TextStyle(color: Colors.white), // ✅ نص الإدخال أبيض
                      decoration: InputDecoration(
                        hintText:
                            _canMessage ? 'اكتب رسالتك…' : 'لا يمكنك الإرسال',
                        hintStyle: TextStyle(color: Colors.grey[400]),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(24),
                          borderSide: BorderSide.none,
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(24),
                          borderSide: BorderSide(color: Colors.grey[700]!),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(24),
                          borderSide: BorderSide(color: Colors.blue.shade700),
                        ),
                        filled: true,
                        fillColor: Colors.grey[900],
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 12,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: _canMessage ? Colors.blue : Colors.grey,
                    ),
                    child: IconButton(
                      mouseCursor: (_sending || !_canMessage)
                          ? SystemMouseCursors.forbidden
                          : SystemMouseCursors.click,
                      onPressed:
                          (_sending || !_canMessage) ? null : _send,
                      icon: _sending
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.send, color: Colors.white),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ✅ دالة التمرير إلى الأسفل (آخر رسالة) - مع محاولات متعددة
  void _scrollToBottom() {
    if (!_listController.hasClients) return;
    
    try {
      // استخدام jumpTo للتمرير الفوري
      _listController.jumpTo(_listController.position.maxScrollExtent);
      
      // تأكيد التمرير بعد تأخير صغير (للتأكد)
      Future.delayed(const Duration(milliseconds: 100), () {
        if (_listController.hasClients) {
          _listController.animateTo(
            _listController.position.maxScrollExtent,
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOut,
          );
        }
      });
    } catch (e) {
      print('خطأ في التمرير: $e');
    }
  }

  String _fmtRelativeTime(DateTime time) {
    final now = DateTime.now();
    Duration diff = now.difference(time);
    if (diff.isNegative) diff = Duration.zero;

    final mins = diff.inMinutes;
    final hrs = diff.inHours;
    final days = diff.inDays;

    if (diff.inSeconds < 45) return 'الآن';
    if (mins == 1) return 'منذ دقيقة';
    if (mins < 60) return 'منذ $mins دقيقة';
    if (hrs == 1) return 'منذ ساعة';
    if (hrs < 24) {
      final remMins = mins % 60;
      return remMins == 0 ? 'منذ $hrs ساعة' : 'منذ $hrs ساعة و $remMins دقيقة';
    }
    if (days == 1) return 'منذ يوم';
    if (days < 7) return 'منذ $days يوم';
    if (days < 30) {
      final weeks = (days / 7).floor();
      final remDays = days % 7;
      return remDays == 0 ? 'منذ $weeks أسبوع' : 'منذ $weeks أسبوع و $remDays يوم';
    }
    if (days < 365) {
      final months = (days / 30).floor();
      final remDays = days % 30;
      return remDays == 0 ? 'منذ $months شهر' : 'منذ $months شهر و $remDays يوم';
    }
    final years = (days / 365).floor();
    final remMonths = ((days % 365) / 30).floor();
    return remMonths == 0 ? 'منذ $years سنة' : 'منذ $years سنة و $remMonths شهر';
  }
}