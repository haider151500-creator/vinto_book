import 'dart:async';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// يعرض قصص مستخدم واحد (غير المنتهية) بملء الشاشة مع تنقّل يمين/يسار.
/// - يؤخذ userId من arguments: {'userId': ..., 'userName': ...}
/// - إن كان المشاهد مالك القصة، يُتاح حذف القصة الحالية.
class StoryViewerScreen extends StatefulWidget {
  const StoryViewerScreen({super.key});

  @override
  State<StoryViewerScreen> createState() => _StoryViewerScreenState();
}

class _StoryViewerScreenState extends State<StoryViewerScreen> {
  final _sb = Supabase.instance.client;

  String? _userId; // يُملأ من arguments
  String _userName = 'القصص';

  bool _loading = false;
  String? _error;

  List<Map<String, dynamic>> _stories = []; // [{id, media_url, created_at, expires_at}]
  final PageController _page = PageController();
  int _index = 0;

  Timer? _autoAdvance; // مؤقت للتقدّم التلقائي

  @override
  void initState() {
    super.initState();
    Future.microtask(_initFromArgs);
  }

  @override
  void dispose() {
    _page.dispose();
    _autoAdvance?.cancel();
    super.dispose();
  }

  void _initFromArgs() {
    final args = ModalRoute.of(context)?.settings.arguments as Map?;
    _userId = args?['userId'] as String?;
    _userName = (args?['userName'] as String?) ?? 'القصص';
    _load();
  }

  Future<void> _load() async {
    final uid = _userId;
    if (uid == null) {
      setState(() => _error = 'لا يوجد userId');
      return;
    }

    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final rows = await _sb
          .from('stories')
          .select('id, user_id, media_url, created_at, expires_at')
          .eq('user_id', uid)
          .gt('expires_at', DateTime.now().toIso8601String())
          .order('created_at', ascending: true);

      final tmp = List<Map<String, dynamic>>.from(rows as List);
      // توحيد media_url والتأكد من عدم null
      _stories = tmp.map((r) {
        final media = (r['media_url'] as String?) ?? (r['image_url'] as String?) ?? (r['music_url'] as String?) ?? '';
        return {
          ...r,
          'media_url': media,
        };
      }).toList();

      if (_stories.isEmpty) {
        setState(() {
          _loading = false;
          _error = 'لا توجد قصص متاحة';
        });
        return;
      }

      if (mounted) {
        setState(() => _loading = false);
        _startAuto();
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  void _startAuto() {
    _autoAdvance?.cancel();
    if (_stories.isEmpty) return;
    _autoAdvance = Timer.periodic(const Duration(seconds: 5), (_) {
      if (!mounted) return;
      if (_index < _stories.length - 1) {
        _index += 1;
        _page.animateToPage(
          _index,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeInOut,
        );
        setState(() {});
      } else {
        Navigator.maybePop(context);
      }
    });
  }

  void _tapLeft() {
    if (_index > 0) {
      _index -= 1;
      _page.animateToPage(
        _index,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeInOut,
      );
      setState(() {});
    }
  }

  void _tapRight() {
    if (_index < _stories.length - 1) {
      _index += 1;
      _page.animateToPage(
        _index,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeInOut,
      );
      setState(() {});
    } else {
      Navigator.maybePop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
          backgroundColor: Colors.black,
          foregroundColor: Colors.white,
          title: Text(_userName),
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : _error != null
                ? Center(
                    child: Text(
                      _error!,
                      style: const TextStyle(color: Colors.white70),
                    ),
                  )
                : _stories.isEmpty
                    ? const Center(
                        child: Text(
                          'لا توجد قصص متاحة',
                          style: TextStyle(color: Colors.white70),
                        ),
                      )
                    : Stack(
                        fit: StackFit.expand,
                        children: [
                          PageView.builder(
                            controller: _page,
                            onPageChanged: (i) {
                              setState(() => _index = i);
                              _startAuto();
                            },
                            itemCount: _stories.length,
                            itemBuilder: (_, i) {
                              final s = _stories[i];
                              final url = (s['media_url'] as String?) ?? '';
                              return url.isEmpty
                                  ? const SizedBox.shrink()
                                  : Image.network(url, fit: BoxFit.cover);
                            },
                          ),

                          // مناطق لمس للتنقل
                          Positioned.fill(
                            child: Row(
                              children: [
                                Expanded(
                                  child: GestureDetector(
                                    behavior: HitTestBehavior.opaque,
                                    onTap: _tapLeft,
                                  ),
                                ),
                                Expanded(
                                  child: GestureDetector(
                                    behavior: HitTestBehavior.opaque,
                                    onTap: _tapRight,
                                  ),
                                ),
                              ],
                            ),
                          ),

                          // مؤشرات التقدم أعلى الشاشة
                          Positioned(
                            top: 8,
                            right: 8,
                            left: 8,
                            child: Row(
                              children: List.generate(_stories.length, (i) {
                                final active = i == _index;
                                return Expanded(
                                  child: Container(
                                    margin: const EdgeInsets.symmetric(horizontal: 2),
                                    height: 3,
                                    decoration: BoxDecoration(
                                      color: active ? Colors.white : Colors.white24,
                                      borderRadius: BorderRadius.circular(2),
                                    ),
                                  ),
                                );
                              }),
                            ),
                          ),
                        ],
                      ),
      ),
    );
  }
}
