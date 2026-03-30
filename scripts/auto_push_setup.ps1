# ===== Supabase + FCM one-shot setup (ASCII only) =====
# This script asks ONLY for SERVICE_ROLE_KEY. Everything else is autodetected.
$ErrorActionPreference = "Stop"

# Project constants
$ProjectRef  = "argrjkyhwjatasminliw"
$SupabaseUrl = "https://$ProjectRef.supabase.co"

function Say($t){ Write-Host $t -ForegroundColor Cyan }
function Ok($t){ Write-Host $t -ForegroundColor Green }
function Warn($t){ Write-Host $t -ForegroundColor Yellow }
function Fail($t){ Write-Host $t -ForegroundColor Red; exit 1 }

Say "Checking Supabase CLI..."
try { supabase --version | Out-Null } catch { Fail "Supabase CLI is not installed. Install it first." }

# Link to project if not already linked
try { $null = supabase status 2>$null } catch { $null = supabase link --project-ref $ProjectRef }

# Find Firebase service account JSON
Say "Looking for Firebase service-account JSON..."
$saFile = Get-ChildItem -Path . -Filter "*firebase-adminsdk*.json" -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
if (-not $saFile) {
  $p = Read-Host "Path to your service-account JSON"
  if (!(Test-Path $p)) { Fail "File not found: $p" }
  $saFile = Get-Item $p
}
Say ("Using: " + $saFile.FullName)

# Read JSON and extract values
$sa = Get-Content -Raw $saFile.FullName | ConvertFrom-Json
$FCM_PROJECT_ID   = $sa.project_id
$FCM_CLIENT_EMAIL = $sa.client_email
$FCM_PRIVATE_KEY  = ($sa.private_key -replace "`r`n","`n")  # LF only

if (-not $FCM_PROJECT_ID -or -not $FCM_CLIENT_EMAIL -or -not $FCM_PRIVATE_KEY) {
  Fail "Bad service-account JSON."
}

# Ask only for SERVICE_ROLE_KEY (you paste it)
$SERVICE_ROLE_KEY = Read-Host "Paste SERVICE_ROLE_KEY (Project Settings > API)"

# Set Edge Function secrets (strict NAME="value" form)
Say "Setting secrets..."
$pairs = @(
  "SUPABASE_URL=$SupabaseUrl",
  "SERVICE_ROLE_KEY=$SERVICE_ROLE_KEY",
  "FCM_PROJECT_ID=$FCM_PROJECT_ID",
  "FCM_CLIENT_EMAIL=$FCM_CLIENT_EMAIL",
  "FCM_PRIVATE_KEY=$FCM_PRIVATE_KEY"
)
foreach ($kv in $pairs) { supabase secrets set $kv | Out-Null }
Ok "Secrets set."

# Deploy the edge function 'push'
Say "Deploying edge function 'push'..."
supabase functions deploy push
Ok "Deployed."

# Optional quick test: try to fetch last device token and send a test push
Say "Trying to fetch latest device token for a quick test..."
$headers = @{ apikey = $SERVICE_ROLE_KEY; Authorization = "Bearer $SERVICE_ROLE_KEY" }
try {
  $latest = Invoke-RestMethod -Method Get `
    -Uri "$SupabaseUrl/rest/v1/device_tokens?select=user_id,token,created_at&order=created_at.desc&limit=1" `
    -Headers $headers
} catch { $latest = $null }

if ($latest -and $latest[0] -and $latest[0].user_id) {
  $uid = $latest[0].user_id
  $payload = @{
    user_id = $uid
    title   = "CLI Test"
    body    = "Hello from script"
    data    = @{ action = "like"; postId = "TEST123"; actor_name = "Tester" }
  } | ConvertTo-Json -Depth 6

  Say "Sending test push..."
  try {
    $resp = Invoke-RestMethod -Method Post -Uri "$SupabaseUrl/functions/v1/push" -ContentType "application/json" -Body $payload
    Ok ("Test push response: " + ($resp | ConvertTo-Json -Depth 6))
  } catch {
    Warn "Test push failed. Check function logs below."
  }
} else {
  Warn "No device_tokens found to test. Skipping test send."
}

Say "Function logs (last 10 minutes):"
supabase functions logs push --since 10m
Ok "Done."
