// lib/screens/messages_screen.dart
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'dart:async'; // ✅ لـ Timer

import '../providers/message_provider.dart';
import '../widgets/email_auth_dialog.dart';
import 'chat_thread.dart';
import 'posts/post_details_screen.dart'; // ✅ إضافة استيراد شاشة تفاصيل المنشور

// ✅ لا تعيد تعريف ThreadSummary - استخدم الذي من message_provider

class MessagesScreen extends StatefulWidget {
  final Map<String, dynamic>? sharePost; // ✅ إضافة دعم المشاركة
  
  const MessagesScreen({super.key, this.sharePost});

  @override
  State<MessagesScreen> createState() => _MessagesScreenState();
}

class _MessagesScreenState extends State<MessagesScreen> with WidgetsBindingObserver, AutomaticKeepAliveClientMixin {
  final _sb = Supabase.instance.client;

  bool _loading = false;
  bool _initialized = false;
  bool _isFirstLoad = true;

  // معلومات الطرف الآخر لكل خيط
  final Map<String, _Peer> _peersByThread = {}; // threadId -> peer
  MessageProvider? _prov; // للاشتراك في تغيّر الخيوط
  String _threadsSignature = ''; // بصمة لمعرفة تغير قائمة الخيوط

  // ✅ إضافة TextEditingController للبحث
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  Timer? _searchDebounce;
  
  // ✅ إضافة متغير للمشاركة المعلقة
  Map<String, dynamic>? _pendingSharePost;

  @override
  bool get wantKeepAlive => true; // ✅ للحفاظ على حالة الصفحة عند التبديل

  @override
  void initState() {
    super.initState();
    
    WidgetsBinding.instance.addObserver(this);
    
    // ✅ عرض المحتوى فوراً ثم التحديث في الخلفية
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _prov = context.read<MessageProvider>();
      _prov!.addListener(_onProviderChanged);
      
      // ✅ تحميل البيانات في الخلفية بدون إظهار loading
      _loadDataInBackground();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _prov?.removeListener(_onProviderChanged);
    _searchDebounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      // ✅ إعادة تحميل البيانات في الخلفية عند العودة للتطبيق
      if (_initialized) {
        _loadDataInBackground();
      }
    }
  }

  // ✅ تحميل البيانات في الخلفية بدون إظهار loading
  Future<void> _loadDataInBackground() async {
    if (!mounted) return;
    
    try {
      await _ensureCurrentUserProfile();
      await _prov!.loadThreads();
      await _loadPeers();
      
      // ✅ التحقق من وجود مشاركة في الـ arguments
      await _checkForShareInArguments();
      
      // ✅ التحقق من وجود sharePost في الـ widget
      if (widget.sharePost != null) {
        await _handleSharePost(widget.sharePost!);
      }
      
      _initialized = true;
      _isFirstLoad = false;
      
      // ✅ تحديث الواجهة بعد التحميل
      if (mounted) setState(() {});
    } catch (e) {
      print('❌ MessagesScreen background load error: $e');
      _initialized = true;
      _isFirstLoad = false;
    }
  }

  void _onProviderChanged() {
    // عندما تتغيّر قائمة الخيوط، أعِد تحميل معلومات الأطراف في الخلفية
    final sig = _sigForThreads(_prov?.threads ?? []);
    if (sig != _threadsSignature) {
      _threadsSignature = sig;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _loadPeers();
      });
    }
  }

  String _sigForThreads(List<ThreadSummary> list) {
    // بصمة نصّية مرتّبة من IDs
    final ids = list.map((t) => t.threadId).toList()..sort();
    return ids.join('|');
  }

  /// ينشئ/يحدّث صف الـ profiles للمستخدم الحالي (لو ناقص) بدون الكتابة فوق اسم سابق.
  Future<void> _ensureCurrentUserProfile() async {
    final user = _sb.auth.currentUser;
    if (user == null) return;

    try {
      final existing = await _sb
          .from('profiles')
          .select('id,name,avatar_url')
          .eq('id', user.id)
          .maybeSingle();

      final meta = user.userMetadata ?? const {};
      final metaName = (meta['name']?.toString() ?? '').trim();
      final metaAvatar = (meta['avatar_url']?.toString() ?? '').trim();

      if (existing == null) {
        final displayName =
            metaName.isNotEmpty ? metaName : (user.email ?? '').trim();

        final insert = <String, dynamic>{'id': user.id};
        if (displayName.isNotEmpty) insert['name'] = displayName;
        if (metaAvatar.isNotEmpty) insert['avatar_url'] = metaAvatar;

        await _sb.from('profiles').insert(insert);
      } else {
        final currentName = (existing['name']?.toString() ?? '').trim();
        final currentAvatar = (existing['avatar_url']?.toString() ?? '').trim();
        final update = <String, dynamic>{};

        if (currentName.isEmpty && metaName.isNotEmpty) update['name'] = metaName;
        if (metaAvatar.isNotEmpty && metaAvatar != currentAvatar) {
          update['avatar_url'] = metaAvatar;
        }
        if (update.isNotEmpty) {
          await _sb.from('profiles').update(update).eq('id', user.id);
        }
      }
    } catch (e) {
      print('⚠️ Error ensuring profile: $e');
    }
  }

  Future<void> _refresh() async {
    if (!mounted) return;
    
    setState(() => _loading = true);
    try {
      final prov = context.read<MessageProvider>();
      await prov.loadThreads();
      await _loadPeers();
    } catch (e) {
      print('❌ Refresh error: $e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  // ===== جلب الطرف الآخر لكل خيط (الاسم + الصورة) بالاعتماد على المزود =====
  Future<void> _loadPeers() async {
    if (!mounted) return;
    
    final prov = context.read<MessageProvider>();
    final threads = prov.threads;
    if (threads.isEmpty) {
      setState(() => _peersByThread.clear());
      return;
    }

    // نبني الخريطة على دفعة واحدة
    final Map<String, _Peer> built = {};
    
    for (final t in threads) {
      try {
        final p = await prov.fetchPeerProfileForThread(t.threadId);
        if (p != null) {
          built[t.threadId] = _Peer(
            userId: p.userId as String,
            name: p.name as String?,
            avatarUrl: p.avatarUrl as String?,
          );
        }
      } catch (e) {
        print('⚠️ Error loading peer for thread ${t.threadId}: $e');
      }
    }

    if (!mounted) return;
    setState(() {
      _peersByThread
        ..clear()
        ..addAll(built);
      _threadsSignature = _sigForThreads(threads);
    });
  }

  /// التحقق من وجود مشاركة في Arguments
  Future<void> _checkForShareInArguments() async {
    final args = ModalRoute.of(context)?.settings.arguments;
    if (args is Map) {
      final sharePost = args['sharePost'];
      if (sharePost != null && sharePost is Map<String, dynamic>) {
        await _handleSharePost(sharePost);
      }
    }
  }

  /// ✅ معالجة المشاركة - المعدلة
  Future<void> _handleSharePost(Map<String, dynamic> sharePost) async {
    if (!mounted) return;
    
    // ✅ استخراج معلومات المنشور
    final postId = sharePost['id']?.toString();
    final content = sharePost['content']?.toString() ?? '';
    final mediaUrl = sharePost['mediaUrl']?.toString();
    final authorName = sharePost['authorName']?.toString() ?? 'مستخدم';
    final authorId = sharePost['authorId']?.toString();
    
    if (authorId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('لا يمكن مشاركة هذا المنشور')),
      );
      return;
    }
    
    try {
      // ✅ تخزين معلومات المنشور للمشاركة (بدون فتح محادثة مع صاحب المنشور)
      _pendingSharePost = {
        'postId': postId,
        'content': content,
        'mediaUrl': mediaUrl,
        'authorName': authorName,
        'authorId': authorId,
      };
      
      // ✅ عرض رسالة للمستخدم
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('اختر محادثة لإرسال المنشور'),
          duration: Duration(seconds: 2),
        ),
      );
      
      print('✅ Pending share post saved: $_pendingSharePost');
      
    } catch (e) {
      print('❌ Error preparing share: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('خطأ في المشاركة: $e')),
        );
      }
    }
  }

  /// قراءة الوسائط من الراوتر وفتح الخيط المناسب
  Future<void> _maybeOpenThreadFromArgs() async {
    final args = ModalRoute.of(context)?.settings.arguments;
    if (args is! Map) return;

    final map = Map<Object?, Object?>.from(args);
    final String? threadId = map['threadId']?.toString();
    final String? otherUserId = (map['otherUserId'] ?? map['openWithUserId'])?.toString();
    final String? otherName = map['otherName']?.toString();

    final prov = context.read<MessageProvider>();

    try {
      String tid;
      String? ouid = otherUserId;

      if (threadId != null && threadId.trim().isNotEmpty) {
        tid = threadId.trim();
        await prov.openThread(tid);
        ouid ??= await prov.fetchOtherUserIdForThread(tid);
      } else if (ouid != null && ouid.trim().isNotEmpty) {
        tid = await prov.openOrCreateDmWith(ouid.trim());
      } else {
        return;
      }

      // خزّن نظير الخيط فورًا
      if (mounted) {
        setState(() {
          _peersByThread[tid] = _Peer(userId: ouid ?? '', name: otherName);
        });
      }

      // حسّن الاسم/الصورة عبر المزوّد
      final p = await prov.fetchPeerProfileForThread(tid);
      if (p != null && mounted) {
        setState(() {
          _peersByThread[tid] = _Peer(
            userId: p.userId as String,
            name: p.name as String?,
            avatarUrl: p.avatarUrl as String?,
          );
        });
      }

      if (!mounted) return;
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => ChatThreadScreen(
            threadId: tid,
            otherUserId: _peersByThread[tid]?.userId.isNotEmpty == true
                ? _peersByThread[tid]!.userId
                : null,
            otherName: _peersByThread[tid]?.name ?? otherName,
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('تعذّر فتح المحادثة: $e')),
      );
    }
  }

  String _relativeTime(DateTime? t) {
    if (t == null) return '';
    final now = DateTime.now();
    final d = now.difference(t);
    if (d.inSeconds < 45) return 'الآن';
    if (d.inMinutes < 1) return 'منذ ${d.inSeconds} ث';
    if (d.inMinutes == 1) return 'منذ دقيقة';
    if (d.inMinutes < 60) return 'منذ ${d.inMinutes} دقيقة';
    if (d.inHours == 1) return 'منذ ساعة';
    if (d.inHours < 24) return 'منذ ${d.inHours} ساعة';
    if (d.inDays == 1) return 'أمس';
    if (d.inDays < 7) return 'منذ ${d.inDays} يوم';
    if (d.inDays < 30) {
      final w = (d.inDays / 7).floor();
      return w == 1 ? 'منذ أسبوع' : 'منذ $w أسابيع';
    }
    if (d.inDays < 365) {
      final m = (d.inDays / 30).floor();
      return m == 1 ? 'منذ شهر' : 'منذ $m أشهر';
    }
    final y = (d.inDays / 365).floor();
    return y == 1 ? 'منذ سنة' : 'منذ $y سنوات';
  }

  // ======== بدء محادثة جديدة مع أي مستخدم ========
  Future<void> _openNewChatDialog() async {
    if (_sb.auth.currentUser == null) {
      final ok = await showEmailAuthDialog(context);
      if (!ok) return;
    }

    await _ensureCurrentUserProfile();

    final controller = TextEditingController();
    List<Map<String, String>> results = [];
    bool searching = false;
    String? error;

    await showDialog<void>(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (BuildContext ctx, StateSetter setSt) {
            Future<void> doSearch() async {
              final q = controller.text.trim();
              if (q.isEmpty) return;
              setSt(() {
                searching = true;
                error = null;
                results = [];
              });
              try {
                final rows = await _sb
                    .from('profiles')
                    .select('id,name,avatar_url')
                    .ilike('name', '%$q%')
                    .limit(20);

                final list = <Map<String, String>>[];
                if (rows is List) {
                  for (final r in rows) {
                    final m = Map<String, dynamic>.from(r as Map);
                    final id = (m['id'] ?? '').toString();
                    final name = (m['name'] ?? '').toString();
                    if (id.isNotEmpty) list.add({'id': id, 'name': name});
                  }
                }
                setSt(() => results = list);
              } catch (e) {
                setSt(() => error = e.toString());
              } finally {
                setSt(() => searching = false);
              }
            }

            return AlertDialog(
              title: const Text('بدء محادثة جديدة'),
              content: SizedBox(
                width: double.maxFinite,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: controller,
                      textInputAction: TextInputAction.search,
                      onSubmitted: (_) => doSearch(),
                      decoration: const InputDecoration(
                        hintText: 'اكتب اسم المستخدم للبحث…',
                        isDense: true,
                        border: OutlineInputBorder(),
                        suffixIcon: Icon(Icons.search),
                      ),
                    ),
                    const SizedBox(height: 10),
                    if (searching) const LinearProgressIndicator(),
                    if (error != null) ...[
                      const SizedBox(height: 8),
                      Text(error!, style: const TextStyle(color: Colors.red)),
                    ],
                    const SizedBox(height: 8),
                    Flexible(
                      child: results.isEmpty && !searching
                          ? const Text('أدخل اسماً ثم اضغط بحث')
                          : ListView.separated(
                              shrinkWrap: true,
                              itemCount: results.length,
                              separatorBuilder: (_, __) =>
                                  const Divider(height: 1),
                              itemBuilder: (_, i) {
                                final it = results[i];
                                final id = it['id']!;
                                final name = (it['name'] ?? '').isEmpty
                                    ? id.substring(0, 8)
                                    : it['name']!;
                                return ListTile(
                                  leading: CircleAvatar(
                                    backgroundImage: it['avatar_url'] != null && it['avatar_url']!.isNotEmpty
                                        ? NetworkImage(it['avatar_url']!)
                                        : null,
                                    child: it['avatar_url'] == null || it['avatar_url']!.isEmpty
                                        ? const Icon(Icons.person, size: 20)
                                        : null,
                                  ),
                                  title: Text(name),
                                  subtitle: Text(id),
                                  onTap: () async {
                                    try {
                                      Navigator.of(ctx).pop();

                                      final prov = context.read<MessageProvider>();
                                      final threadId = await prov.openOrCreateDmWith(id);

                                      if (mounted) {
                                        setState(() {
                                          _peersByThread[threadId] =
                                              _Peer(userId: id, name: name);
                                        });
                                      }
                                      
                                      final p = await prov.fetchPeerProfileForThread(threadId);
                                      if (p != null && mounted) {
                                        setState(() {
                                          _peersByThread[threadId] = _Peer(
                                            userId: p.userId as String,
                                            name: p.name as String?,
                                            avatarUrl: p.avatarUrl as String?,
                                          );
                                        });
                                      }

                                      if (!mounted) return;
                                      Navigator.of(context).push(
                                        MaterialPageRoute(
                                          builder: (_) => ChatThreadScreen(
                                            threadId: threadId,
                                            otherUserId: id,
                                            otherName: name,
                                          ),
                                        ),
                                      );
                                    } catch (e) {
                                      if (!mounted) return;
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        SnackBar(content: Text('تعذّر فتح المحادثة: $e')),
                                      );
                                    }
                                  },
                                );
                              },
                            ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: const Text('إغلاق'),
                ),
                TextButton(
                  onPressed: doSearch,
                  child: const Text('بحث'),
                ),
              ],
            );
          },
        );
      },
    );

    controller.dispose();
  }

  // ======== دالة البحث في الخيوط ========
  List<ThreadSummary> _filterThreads(List<ThreadSummary> threads) {
    if (_searchQuery.isEmpty) return threads;
    
    return threads.where((t) {
      final peer = _peersByThread[t.threadId];
      final peerName = peer?.name?.toLowerCase() ?? '';
      final peerId = peer?.userId.toLowerCase() ?? '';
      final threadId = t.threadId.toLowerCase();
      final query = _searchQuery.toLowerCase();
      
      return peerName.contains(query) || 
             peerId.contains(query) || 
             threadId.contains(query);
    }).toList();
  }

  // ===============================================

  @override
  Widget build(BuildContext context) {
    super.build(context); // ✅ مهم لـ AutomaticKeepAliveClientMixin
    
    final prov = context.watch<MessageProvider>();
    final threads = prov.threads;

    // ✅ ترتيب الخيوط بحيث الأحدث في المحادثة يظهر أولاً (موجود مسبقاً)
    final sortedThreads = List<ThreadSummary>.from(threads)
      ..sort((a, b) {
        final aTime = a.lastAt ?? DateTime.fromMillisecondsSinceEpoch(0);
        final bTime = b.lastAt ?? DateTime.fromMillisecondsSinceEpoch(0);
        return bTime.compareTo(aTime); // الأحدث أولاً
      });

    // ✅ اعرض فقط الخيوط التي تملك طرفًا آخر معروفًا
    final List<ThreadSummary> visibleThreads = _peersByThread.isEmpty
        ? sortedThreads
        : sortedThreads.where((t) => _peersByThread.containsKey(t.threadId)).toList();
    
    // ✅ تطبيق البحث
    final filteredThreads = _filterThreads(visibleThreads);

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: Colors.black, // ✅ خلفية سوداء للصفحة
        appBar: AppBar(
          title: const Text(
            'الرسائل',
            style: TextStyle(color: Colors.white), // ✅ نص أبيض
          ),
          backgroundColor: Colors.black, // ✅ خلفية سوداء للـ AppBar
          iconTheme: const IconThemeData(color: Colors.white), // ✅ أيقونات بيضاء
          elevation: 0, // ✅ إزالة الظل
          actions: [
            IconButton(
              tooltip: 'محادثة جديدة',
              icon: const Icon(Icons.person_add_alt_1, color: Colors.white), // ✅ أيقونة بيضاء
              onPressed: _openNewChatDialog,
            ),
          ],
        ),
        body: RefreshIndicator(
          onRefresh: _refresh,
          color: Colors.white, // ✅ لون مؤشر التحديث أبيض
          backgroundColor: Colors.grey[800], // ✅ خلفية مؤشر التحديث رمادي غامق
          child: Column(
            children: [
              // ✅ شريط البحث بتصميم أنيق للوضع الليلي
              Padding(
                padding: const EdgeInsets.all(12.0),
                child: Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(16),
                    color: Colors.grey[900], // ✅ خلفية سوداء مائلة للرمادي
                  ),
                  child: TextField(
                    controller: _searchController,
                    style: const TextStyle(color: Colors.white), // ✅ نص البحث أبيض
                    decoration: InputDecoration(
                      hintText: 'بحث في المحادثات...',
                      hintStyle: TextStyle(color: Colors.grey[400]), // ✅ نص تلميح رمادي فاتح
                      prefixIcon: const Icon(Icons.search, color: Colors.grey), // ✅ أيقونة بحث رمادية
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(16),
                        borderSide: BorderSide.none,
                      ),
                      filled: true,
                      fillColor: Colors.grey[900], // ✅ خلفية سوداء للحقل
                      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                    ),
                    onChanged: (value) {
                      _searchDebounce?.cancel();
                      _searchDebounce = Timer(const Duration(milliseconds: 300), () {
                        if (mounted) {
                          setState(() {
                            _searchQuery = value;
                          });
                        }
                      });
                    },
                  ),
                ),
              ),
              
              // ✅ قائمة المحادثات
              Expanded(
                child: _isFirstLoad && filteredThreads.isEmpty
                    ? const Center(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            CircularProgressIndicator(
                              color: Colors.white, // ✅ مؤشر التحميل أبيض
                            ),
                            SizedBox(height: 16),
                            Text(
                              'جاري تحميل المحادثات...',
                              style: TextStyle(color: Colors.white), // ✅ نص أبيض
                            ),
                          ],
                        ),
                      )
                    : filteredThreads.isEmpty
                        ? Center(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(
                                  Icons.chat_bubble_outline,
                                  size: 80,
                                  color: Colors.grey[600], // ✅ أيقونة رمادية
                                ),
                                const SizedBox(height: 16),
                                const Text(
                                  'لا توجد محادثات بعد',
                                  style: TextStyle(
                                    fontSize: 18,
                                    fontWeight: FontWeight.bold,
                                    color: Colors.white, // ✅ نص أبيض
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  'ابدأ محادثة جديدة من الأعلى',
                                  style: TextStyle(color: Colors.grey[400]), // ✅ نص رمادي فاتح
                                ),
                              ],
                            ),
                          )
                        : ListView.separated(
                            padding: const EdgeInsets.all(12),
                            itemCount: filteredThreads.length,
                            separatorBuilder: (_, __) => const SizedBox(height: 8),
                            itemBuilder: (ctx, i) {
                              final t = filteredThreads[i];
                              final peer = _peersByThread[t.threadId];

                              // ✅ عنوان: اسم الطرف الآخر فقط - إذا لم يتوفر الاسم، لا نعرض أي شيء
                              final String title = (() {
                                if (peer != null && (peer.name?.trim().isNotEmpty ?? false)) {
                                  return peer.name!.trim();
                                }
                                return ''; // ✅ نص فارغ تماماً
                              })();

                              // ✅ نص تحت العنوان: آخر رسالة + وقت نسبي
                              String sub;
                              if ((t.lastText ?? '').trim().isNotEmpty) {
                                sub = t.lastText!.trim();
                              } else if (t.lastAt != null) {
                                sub = 'آخر نشاط';
                              } else {
                                sub = 'لا توجد رسائل بعد';
                              }
                              final when = _relativeTime(t.lastAt);
                              if (when.isNotEmpty) sub = '$sub • $when';

                              return Container(
                                decoration: BoxDecoration(
                                  color: Colors.grey[900], // ✅ خلفية رمادية غامقة للبطاقة
                                  borderRadius: BorderRadius.circular(16),
                                ),
                                child: ListTile(
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                                  leading: CircleAvatar( // ✅ إزالة Container واستخدام CircleAvatar مباشرة
                                    radius: 24,
                                    backgroundImage: peer?.avatarUrl != null && peer!.avatarUrl!.isNotEmpty
                                        ? NetworkImage(peer.avatarUrl!)
                                        : null,
                                    backgroundColor: Colors.grey[800], // ✅ خلفية رمادية للصورة
                                    child: peer?.avatarUrl == null || peer!.avatarUrl!.isEmpty
                                        ? const Icon(Icons.person_outline, size: 24, color: Colors.white)
                                        : null,
                                  ),
                                  title: Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          title, // ✅ إذا كان فارغاً، لن يظهر أي شيء
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w600,
                                            fontSize: 16,
                                            color: Colors.white, // ✅ اسم المستخدم أبيض
                                          ),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                      // ✅ زر الاتصال الصوتي داخل رسالة المستخدم - يظهر فقط إذا كان هناك اسم
                                      if (title.isNotEmpty)
                                        IconButton(
                                          icon: const Icon(Icons.call, color: Colors.green, size: 20),
                                          onPressed: () {
                                            ScaffoldMessenger.of(context).showSnackBar(
                                              SnackBar(
                                                content: Text('جارٍ الاتصال بـ $title...'),
                                                backgroundColor: Colors.green,
                                              ),
                                            );
                                          },
                                          padding: EdgeInsets.zero,
                                          constraints: const BoxConstraints(),
                                        ),
                                    ],
                                  ),
                                  subtitle: Text(
                                    sub,
                                    style: TextStyle(
                                      color: Colors.grey[400], // ✅ نص الرسالة رمادي فاتح
                                      fontSize: 13,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  trailing: t.unreadCount > 0
                                      ? Container(
                                          padding: const EdgeInsets.all(6),
                                          decoration: BoxDecoration(
                                            color: Colors.blue,
                                            shape: BoxShape.circle,
                                          ),
                                          child: Text(
                                            '${t.unreadCount}',
                                            style: const TextStyle(
                                              color: Colors.white,
                                              fontSize: 10,
                                              fontWeight: FontWeight.bold,
                                            ),
                                          ),
                                        )
                                      : null,
                                  onTap: () async {
                                    try {
                                      await prov.openThread(t.threadId);
                                      
                                      // ✅ التحقق من وجود مشاركة معلقة
                                      if (_pendingSharePost != null) {
                                        print('📤 Sending pending share post to thread ${t.threadId}');
                                        
                                        // إرسال المنشور باستخدام الدالة الجديدة
                                        await prov.sendMessageWithPost(
                                          threadId: t.threadId,
                                          content: _pendingSharePost!['content'] ?? '',
                                          postId: _pendingSharePost!['postId'],
                                          mediaUrl: _pendingSharePost!['mediaUrl'],
                                          extraData: {
                                            'authorId': _pendingSharePost!['authorId'],
                                            'authorName': _pendingSharePost!['authorName'],
                                          },
                                        );
                                        
                                        // مسح المشاركة المعلقة بعد الإرسال
                                        _pendingSharePost = null;
                                        
                                        if (!mounted) return;
                                        
                                        // فتح شاشة المحادثة
                                        Navigator.of(context).push(
                                          MaterialPageRoute(
                                            builder: (_) => ChatThreadScreen(
                                              threadId: t.threadId,
                                              otherUserId: peer?.userId,
                                              otherName: peer?.name,
                                            ),
                                          ),
                                        );
                                      } else {
                                        // بدون مشاركة - افتح المحادثة فقط
                                        if (!mounted) return;
                                        Navigator.of(context).push(
                                          MaterialPageRoute(
                                            builder: (_) => ChatThreadScreen(
                                              threadId: t.threadId,
                                              otherUserId: peer?.userId,
                                              otherName: peer?.name,
                                            ),
                                          ),
                                        );
                                      }
                                    } catch (e) {
                                      print('❌ Error opening thread: $e');
                                      if (!mounted) return;
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        SnackBar(
                                          content: Text('خطأ في فتح المحادثة: $e'),
                                          backgroundColor: Colors.red,
                                        ),
                                      );
                                    }
                                  },
                                  onLongPress: () {
                                    _showThreadOptions(context, t, peer);
                                  },
                                ),
                              );
                            },
                          ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ✅ دالة إظهار خيارات المحادثة عند الضغط المطول (مع تعديل الألوان للوضع الليلي)
  void _showThreadOptions(BuildContext context, ThreadSummary thread, _Peer? peer) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.grey[900], // ✅ خلفية غامقة للـ BottomSheet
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
                    const Text(
                      'خيارات المحادثة',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        color: Colors.white, // ✅ نص أبيض
                      ),
                    ),
                    const SizedBox(height: 8),
                    Divider(color: Colors.grey[700]),
                    ListTile(
                      leading: Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: Colors.blue.withOpacity(0.2),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: const Icon(Icons.archive_outlined, color: Colors.blue),
                      ),
                      title: const Text(
                        'أرشفة المحادثة',
                        style: TextStyle(color: Colors.white), // ✅ نص أبيض
                      ),
                      subtitle: Text(
                        'نقل المحادثة إلى الأرشيف',
                        style: TextStyle(color: Colors.grey[400]), // ✅ نص رمادي فاتح
                      ),
                      onTap: () {
                        Navigator.pop(ctx);
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: const Text('تم أرشفة المحادثة'),
                            backgroundColor: Colors.blue,
                          ),
                        );
                      },
                    ),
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
                        'حذف المحادثة',
                        style: TextStyle(color: Colors.white), // ✅ نص أبيض
                      ),
                      subtitle: Text(
                        'حذف جميع رسائل هذه المحادثة',
                        style: TextStyle(color: Colors.grey[400]), // ✅ نص رمادي فاتح
                      ),
                      onTap: () {
                        Navigator.pop(ctx);
                        _showDeleteConfirmation(context, thread);
                      },
                    ),
                    if (peer != null)
                      ListTile(
                        leading: Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: Colors.orange.withOpacity(0.2),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: const Icon(Icons.block_outlined, color: Colors.orange),
                        ),
                        title: Text(
                          'حظر المستخدم',
                          style: const TextStyle(color: Colors.white), // ✅ نص أبيض
                        ),
                        subtitle: Text(
                          'حظر ${peer.name ?? 'هذا المستخدم'}',
                          style: TextStyle(color: Colors.grey[400]), // ✅ نص رمادي فاتح
                        ),
                        onTap: () {
                          Navigator.pop(ctx);
                          _showBlockConfirmation(context, peer);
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

  // ✅ دالة تأكيد الحذف (مع تعديل الألوان)
  void _showDeleteConfirmation(BuildContext context, ThreadSummary thread) {
    showDialog(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          backgroundColor: Colors.grey[900], // ✅ خلفية غامقة
          title: const Text(
            'حذف المحادثة',
            style: TextStyle(color: Colors.white), // ✅ نص أبيض
          ),
          content: const Text(
            'هل أنت متأكد من حذف هذه المحادثة؟ لا يمكن التراجع عن هذا الإجراء.',
            style: TextStyle(color: Colors.white70), // ✅ نص أبيض شفاف
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text(
                'إلغاء',
                style: TextStyle(color: Colors.grey), // ✅ نص رمادي
              ),
            ),
            TextButton(
              style: TextButton.styleFrom(foregroundColor: Colors.red),
              onPressed: () async {
                Navigator.pop(ctx);
                
                try {
                  final prov = context.read<MessageProvider>();
                  await prov.deleteThread(thread.threadId);
                  
                  if (mounted) {
                    setState(() {
                      _peersByThread.remove(thread.threadId);
                    });
                    
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('تم حذف المحادثة بنجاح'),
                        backgroundColor: Colors.red,
                      ),
                    );
                  }
                } catch (e) {
                  if (!mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text('خطأ في حذف المحادثة: $e'),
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

  // ✅ دالة تأكيد الحظر (مع تعديل الألوان)
  void _showBlockConfirmation(BuildContext context, _Peer peer) {
    showDialog(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          backgroundColor: Colors.grey[900], // ✅ خلفية غامقة
          title: const Text(
            'حظر المستخدم',
            style: TextStyle(color: Colors.white), // ✅ نص أبيض
          ),
          content: Text(
            'هل أنت متأكد من حظر ${peer.name ?? 'هذا المستخدم'}؟ لن تتمكن من رؤية رسائله بعد الآن.',
            style: const TextStyle(color: Colors.white70), // ✅ نص أبيض شفاف
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text(
                'إلغاء',
                style: TextStyle(color: Colors.grey), // ✅ نص رمادي
              ),
            ),
            TextButton(
              style: TextButton.styleFrom(foregroundColor: Colors.orange),
              onPressed: () {
                Navigator.pop(ctx);
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text('تم حظر ${peer.name ?? 'المستخدم'}'),
                    backgroundColor: Colors.orange,
                  ),
                );
              },
              child: const Text('حظر'),
            ),
          ],
        );
      },
    );
  }
}

// ===== نماذج/ويدجت صغيرة مساعدة =====
class _Peer {
  final String userId;
  final String? name;
  final String? avatarUrl;
  _Peer({required this.userId, this.name, this.avatarUrl});
}