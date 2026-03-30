import 'package:supabase_flutter/supabase_flutter.dart';

class FriendsService {
  final _sb = Supabase.instance.client;

  Future<List<Map<String, dynamic>>> incomingRequests() async {
    final uid = _sb.auth.currentUser?.id;
    if (uid == null) return [];
    final rs = await _sb
        .from('friend_requests')
        .select('id, from_id, status, created_at')
        .eq('to_id', uid)
        .eq('status', 'pending')
        .order('created_at');
    return (rs as List).cast<Map<String, dynamic>>();
  }

  /// ط¨ط­ط« ط¯ظ‚ظٹظ‚ ط¨ط§ظ„ط§ط³ظ… (طھط·ط§ط¨ظ‚ ظƒط§ظ…ظ„)
  Future<List<Map<String, dynamic>>> exactSearchByName(String name) async {
    final rs = await _sb.from('profiles').select('id, name, avatar_url').eq('name', name).limit(20);
    return (rs as List).cast<Map<String, dynamic>>();
  }
}
