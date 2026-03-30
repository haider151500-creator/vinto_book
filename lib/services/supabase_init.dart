import 'package:flutter/widgets.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class Supa {
  static SupabaseClient get client => Supabase.instance.client;

  static Future<void> init() async {
    WidgetsFlutterBinding.ensureInitialized();
    const url  = String.fromEnvironment('SUPABASE_URL');
    const anon = String.fromEnvironment('SUPABASE_ANON');
    await Supabase.initialize(url: url, anonKey: anon);
  }
}

