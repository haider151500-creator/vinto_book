// lib/screens/reels/reels_comments_screen.dart
import 'dart:async';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class ReelsCommentsScreen extends StatefulWidget {
  const ReelsCommentsScreen({super.key});

  @override
  State<ReelsCommentsScreen> createState() => _ReelsCommentsScreenState();
}

class _ReelsCommentsScreenState extends State<ReelsCommentsScreen> {
  late final String _reelId;
  final _inputCtrl = TextEditingController();
  bool _sending = false;

  // مصدر البيانات
  StreamSubscription<List<Map<String, dynamic>>>? _sub;
  List<Map<String, dynamic>> _comments = [];
  bool _loading = true;
  String? _error;

  // كاش للأسماء/الصور
  final Map<String, Map<String, dynamic>> _profileCache = {};
  final Set<String> _fetchingProfiles = {};

  // حالة الإعجابات المتفائلة
  final Set<String> _likedNow = {};

  // تلميح لاسم عمود نص التعليق بعد اكتشافه (مثلاً: content أو text ...)
  String? _textColumnHint;

  @override
  void initState() {
    super.initState();
    // استرجاع reelId من arguments
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final args = ModalRoute.of(context)?.settings.arguments;
      final id = (args is Map ? args['reelId'] : null)?.toString();
      if (id == null || id.isEmpty) {
        setState(() {
          _loading = false;
          _error = 'لم يصل معرف الريل.';
        });
        return;
      }
      _reelId = id;
      await _detectTextColumnHint();
      _subscribe();
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    _inputCtrl.dispose();
    super.dispose();
  }

  // ——— فتح ملف شخصي ———
  void _openProfile(String userId) {
    if (userId.isEmpty) return;
    Navigator.of(context).pushNamed('/profile', arguments: {'userId': userId}).catchError((_) {});
  }

  // ——— اكتشاف اسم عمود نص التعليق (اختياري) ———
  Future<void> _detectTextColumnHint() async {
    try {
      final rows = await Supabase.instance.client
          .from('reels_comments')
          .select('*')
          .eq('reel_id', _reelId)
          .limit(1);
      if (rows is List && rows.isNotEmpty) {
        final keys = (rows.first as Map).keys.map((e) => e.toString()).toSet();
        for (final k in const ['content', 'text', 'body', 'comment', 'message']) {
          if (keys.contains(k)) {
            _textColumnHint = k;
            break;
          }
        }
      }
    } catch (_) {
      // تجاهل — سنستمر بمحاولات الإرسال المتسلسلة لاحقًا
    }
  }

  // ——— بث التعليقات ———
  void _subscribe() {
    setState(() {
      _loading = true;
      _error = null;
    });

    final client = Supabase.instance.client;
    _sub?.cancel();
    _sub = client
        .from('reels_comments')
        .stream(primaryKey: ['id'])
        .eq('reel_id', _reelId)
        .order('created_at', ascending: true)
        .listen((rows) {
      // PostgREST يبث كامل الصف
      final list = rows.map((e) => Map<String, dynamic>.from(e)).toList();
      setState(() {
        _comments = list;
        _loading = false;
      });
      _prefetchProfilesFor(list);
    }, onError: (e) {
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    });
  }

  // ——— ملفات شخصية ———
  void _prefetchProfilesFor(List<Map<String, dynamic>> list) {
    for (final r in list) {
      final uid = (r['user_id'] ?? r['author_id'] ?? '').toString();
      if (uid.isEmpty ||
          _profileCache.containsKey(uid) ||
          _fetchingProfiles.contains(uid)) {
        continue;
      }
      _fetchingProfiles.add(uid);
      Supabase.instance.client
          .from('profiles')
          .select('id, name, avatar_url')
          .eq('id', uid)
          .maybeSingle()
          .then((row) {
        if (row != null) {
          _profileCache[uid] = Map<String, dynamic>.from(row);
          if (mounted) setState(() {});
        }
      }).whenComplete(() {
        _fetchingProfiles.remove(uid);
      });
    }
  }

  // ==== صيغة الوقت العربية: دقائق → ساعات → أيام → أسابيع → سنوات ====
  String _formatAgoArabic(DateTime when) {
    final now = DateTime.now().toUtc();
    final w = when.isUtc ? when : when.toUtc();
    Duration diff = now.difference(w);
    if (diff.isNegative) diff = Duration.zero;

    String plural(String one, String two, String many, int n) {
      if (n == 0) return 'الآن';
      if (n == 1) return 'منذ $one';
      if (n == 2) return 'منذ $two';
      if (n >= 3 && n <= 10) return 'منذ $n $many';
      return 'منذ $n $many';
    }

    final minutes = diff.inMinutes;
    if (minutes < 60) {
      final n = max(1, minutes);
      return plural('دقيقة', 'دقيقتين', 'دقائق', n);
    }

    final hours = diff.inHours;
    if (hours < 24) {
      final n = hours;
      return plural('ساعة', 'ساعتين', 'ساعات', n);
    }

    final days = diff.inDays;
    if (days < 7) {
      final n = days;
      if (n == 2) return 'منذ يومان'; // حسب الصيغة المطلوبة
      return plural('يوم', 'يومان', 'أيام', n);
    }

    final weeks = (days / 7).floor();
    if (weeks < 52) {
      final n = max(1, weeks);
      return plural('أسبوع', 'أسبوعين', 'أسابيع', n);
    }

    final years = (days / 365).floor();
    final n = max(1, years);
    return plural('سنة', 'سنتين', 'سنوات', n);
  }

  // ——— استخراج نص التعليق من أي عمود متاح ———
  String _extractText(Map<String, dynamic> row) {
    // أعطِ أولوية للتلميح إن وُجد
    if (_textColumnHint != null) {
      final v = row[_textColumnHint!];
      if (v != null && v.toString().trim().isNotEmpty) {
        return v.toString();
      }
    }
    for (final k in const ['content', 'text', 'body', 'comment', 'message']) {
      final v = row[k];
      if (v != null && v.toString().trim().isNotEmpty) return v.toString();
    }
    return '';
  }

  // مفتاح عداد الإعجاب الموجود في الصف (إن وُجد)
  String _likeCountKey(Map<String, dynamic> row) {
    if (row.containsKey('like_count')) return 'like_count';
    if (row.containsKey('likes')) return 'likes';
    return 'like_count'; // افتراضي
  }

  // ——— إضافة تعليق ———
  Future<void> _send() async {
    final text = _inputCtrl.text.trim();
    if (text.isEmpty || _sending) return;
    final me = Supabase.instance.client.auth.currentUser?.id;
    if (me == null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('سجل الدخول أولًا.')));
      return;
    }
    setState(() => _sending = true);

    // جرّب أعمدة متعددة حتى ينجح الإدخال
    final candidates = <String>[
      if (_textColumnHint != null) _textColumnHint!,
      'content',
      'text',
      'body',
      'comment',
      'message',
    ].toSet().toList();

    Object? lastErr;
    for (final col in candidates) {
      try {
        await Supabase.instance.client.from('reels_comments').insert({
          'reel_id': _reelId,
          'user_id': me,
          col: text,
          'created_at': DateTime.now().toUtc().toIso8601String(),
        });
        _inputCtrl.clear();
        setState(() => _sending = false);
        return;
      } catch (e) {
        lastErr = e;
        continue;
      }
    }

    if (mounted) {
      setState(() => _sending = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('تعذر الإرسال: تحقق من اسم عمود نص التعليق. $lastErr')),
      );
    }
  }

  // ——— حذف تعليقك فقط ———
  Future<void> _delete(String commentId, String ownerId) async {
    final me = Supabase.instance.client.auth.currentUser?.id;
    if (me == null || me != ownerId) return;
    final ok = await showDialog<bool>(
          context: context,
          builder: (_) => AlertDialog(
            title: const Text('حذف التعليق؟'),
            content: const Text('لا يمكن التراجع عن الحذف.'),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(context, false),
                  child: const Text('إلغاء')),
              FilledButton(
                  onPressed: () => Navigator.pop(context, true),
                  child: const Text('حذف')),
            ],
          ),
        ) ??
        false;
    if (!ok) return;
    try {
      await Supabase.instance.client
          .from('reels_comments')
          .delete()
          .eq('id', commentId)
          .eq('user_id', me);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('تعذر الحذف: $e')));
    }
  }

  // ——— إعجاب/إلغاء إعجاب بالتعليق + عدّاد متفائل ———
  Future<void> _toggleLike(int index) async {
    final row = _comments[index];
    final commentId = row['id'].toString();
    final me = Supabase.instance.client.auth.currentUser?.id;
    if (me == null) return;

    final liked = _likedNow.contains(commentId);
    final countKey = _likeCountKey(row);

    // متفائل: عدّل الواجهة فورًا
    setState(() {
      final curr = (row[countKey] as num?)?.toInt() ?? 0;
      row[countKey] = (curr + (liked ? -1 : 1)).clamp(0, 1 << 31);
      if (liked) {
        _likedNow.remove(commentId);
      } else {
        _likedNow.add(commentId);
      }
    });

    // نحاول أولاً عبر RPC إن وُجد، ثم جداول مختلفة كـ fallback
    try {
      await Supabase.instance.client
          .rpc('rpc_toggle_like_comment', params: {'p_comment_id': commentId});
    } catch (_) {
      Future<void> tryTable(String table) async {
        if (liked) {
          await Supabase.instance.client
              .from(table)
              .delete()
              .eq('comment_id', commentId)
              .eq('user_id', me);
        } else {
          await Supabase.instance.client.from(table).upsert({
            'comment_id': commentId,
            'user_id': me,
          }, onConflict: 'comment_id,user_id');
        }
      }

      Object? lastErr;
      for (final t in const ['reel_comment_likes', 'reels_comment_likes', 'comment_likes']) {
        try {
          await tryTable(t);
          lastErr = null;
          break;
        } catch (e) {
          lastErr = e;
          continue;
        }
      }

      if (lastErr != null) {
        // رجوع عند الفشل
        setState(() {
          final curr = (row[countKey] as num?)?.toInt() ?? 0;
          row[countKey] = (curr + (liked ? 1 : -1)).clamp(0, 1 << 31);
          if (liked) {
            _likedNow.add(commentId);
          } else {
            _likedNow.remove(commentId);
          }
        });
      }
    }
  }

  // ——— عنصر تعليق ———
  Widget _item(int index) {
    final r = _comments[index];
    final uid = (r['user_id'] ?? r['author_id'] ?? '').toString();
    final profile = _profileCache[uid];
    final name = (profile?['name'] ?? 'مستخدم').toString();
    final avatar = (profile?['avatar_url'] ?? '').toString();
    final content = _extractText(r);
    final createdAtStr = r['created_at']?.toString() ?? '';
    final createdAt = DateTime.tryParse(createdAtStr) ?? DateTime.now();
    final myId = Supabase.instance.client.auth.currentUser?.id;
    final mine = myId != null && myId == uid;

    final liked = _likedNow.contains(r['id'].toString());
    final countKey = _likeCountKey(r);
    final likes = (r[countKey] as num?)?.toInt() ?? 0;

    return InkWell(
      onLongPress: mine ? () => _delete(r['id'].toString(), uid) : null,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            GestureDetector(
              onTap: uid.isEmpty ? null : () => _openProfile(uid),
              child: CircleAvatar(
                radius: 16,
                backgroundColor: Colors.grey.shade300,
                backgroundImage: avatar.isNotEmpty ? NetworkImage(avatar) : null,
                child: avatar.isEmpty ? const Icon(Icons.person, size: 18) : null,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: GestureDetector(
                          onTap: uid.isEmpty ? null : () => _openProfile(uid),
                          child: Text(
                            name,
                            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        _formatAgoArabic(createdAt),
                        style: TextStyle(color: Colors.grey.shade600, fontSize: 11),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(content, style: const TextStyle(fontSize: 14)),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Material(
                        color: Colors.transparent,
                        child: InkWell(
                          borderRadius: BorderRadius.circular(6),
                          onTap: () => _toggleLike(index),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                            child: Row(
                              children: [
                                Icon(
                                  liked ? Icons.favorite : Icons.favorite_border,
                                  size: 18,
                                  color: liked ? Colors.redAccent : Colors.grey[700],
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  likes > 0 ? likes.toString() : 'إعجاب',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: liked ? Colors.redAccent : Colors.grey[700],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      if (mine) ...[
                        const SizedBox(width: 8),
                        TextButton.icon(
                          onPressed: () => _delete(r['id'].toString(), uid),
                          icon: const Icon(Icons.delete_outline, size: 18),
                          label: const Text('حذف', style: TextStyle(fontSize: 12)),
                          style: TextButton.styleFrom(
                            foregroundColor: Colors.redAccent,
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                        ),
                      ]
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ——— واجهة ———
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('التعليقات'),
      ),
      body: Column(
        children: [
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _error != null
                    ? Center(child: Text('خطأ: $_error'))
                    : _comments.isEmpty
                        ? const Center(child: Text('لا توجد تعليقات بعد.'))
                        : ListView.builder(
                            padding: const EdgeInsets.only(bottom: 8),
                            itemCount: _comments.length,
                            itemBuilder: (_, i) => _item(i),
                          ),
          ),
          SafeArea(
            top: false,
            child: Container(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surface,
                boxShadow: const [
                  BoxShadow(color: Colors.black12, blurRadius: 6, offset: Offset(0, -2))
                ],
              ),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _inputCtrl,
                      minLines: 1,
                      maxLines: 4,
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) => _send(),
                      decoration: const InputDecoration(
                        hintText: 'أضف تعليقًا…',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    onPressed: _sending ? null : _send,
                    icon: const Icon(Icons.send),
                    label: const Text('إرسال'),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
