import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class BlocksProvider extends ChangeNotifier {
  final String uid;
  final _sb = Supabase.instance.client;

  final Set<String> _blocked = {}; // blockee ids

  BlocksProvider(this.uid);

  bool isBlocked(String other) => _blocked.contains(other);
  List<String> get blockedIds => _blocked.toList(growable: false);

  Future<void> refresh() async {
    final rows = await _sb
        .from('blocks')
        .select('blockee')
        .eq('blocker', uid);
    _blocked
      ..clear()
      ..addAll((rows as List).map((e) => (e as Map)['blockee'] as String));
    notifyListeners();
  }

  Future<void> block(String otherId) async {
    if (otherId == uid) return;
    await _sb.from('blocks').insert({'blocker': uid, 'blockee': otherId});
    _blocked.add(otherId);
    notifyListeners();
  }

  Future<void> unblock(String otherId) async {
    await _sb
        .from('blocks')
        .delete()
        .match({'blocker': uid, 'blockee': otherId});
    _blocked.remove(otherId);
    notifyListeners();
  }
}
