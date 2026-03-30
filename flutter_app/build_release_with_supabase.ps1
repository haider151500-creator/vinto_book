# Usage: pwsh .\build_release_with_supabase.ps1
flutter build apk --release --dart-define=SUPABASE_URL=$env:SUPABASE_URL --dart-define=SUPABASE_ANON=$env:SUPABASE_ANON