import "package:supabase_flutter/supabase_flutter.dart";

class Supa {
  static Future<void> init() async {
    await Supabase.initialize(
      url: "https://argrjkyhwjatasminliw.supabase.co",
      anonKey: "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6ImFyZ3Jqa3lod2phdGFzbWlubGl3Iiwicm9sZSI6ImFub24iLCJpYXQiOjE3NTY3NzUxNTYsImV4cCI6MjA3MjM1MTE1Nn0.-iaqnj5gwFs7gp33fd822Z2KeXuNyu1NUmPtmIf_vg0",
      // ظ…ظ„ط§ط­ط¸ط©: ظ„ط§ ط­ط§ط¬ط© ظ„ظ€ flowType ط£ظˆ persistSession ظپظٹ 2.9.0
      // ط¥ظ† ط±ط؛ط¨طھ ط¨طھط®ط²ظٹظ† ظ…ط­ظ„ظٹ ظ…ط®طµطµ ظ„ط§ط­ظ‚ظ‹ط§:
      // authOptions: const FlutterAuthClientOptions(),
    );
  }

  static SupabaseClient get client => Supabase.instance.client;
}

