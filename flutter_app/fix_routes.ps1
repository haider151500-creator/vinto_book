$ErrorActionPreference = 'Stop'

function Find-PubspecRoot {
  $p = (Get-Location).Path
  while ($true) {
    if (Test-Path (Join-Path $p 'pubspec.yaml')) { return $p }
    $parent = Split-Path $p -Parent
    if ($parent -eq $p) { return $null }
    $p = $parent
  }
}

function Write-Utf8NoBom([string]$Path,[string]$Text){
  $utf8 = New-Object System.Text.UTF8Encoding($false)
  [IO.File]::WriteAllText($Path,$Text,$utf8)
  Write-Output "Wrote: $Path"
}

# 1) project root
$root = Find-PubspecRoot
if (-not $root) { throw "pubspec.yaml not found. Open PowerShell inside your Flutter project." }
Set-Location $root
$lib = Join-Path $root 'lib'
if (-not (Test-Path $lib)) { throw "lib/ folder not found." }

# 2) find the file that contains the App widget
$pattern = '(MaterialApp|GetMaterialApp|CupertinoApp)\s*\('
$target = $null
foreach ($f in (Get-ChildItem $lib -Recurse -Filter *.dart | Sort-Object FullName)) {
  $c = Get-Content $f.FullName -Raw -Encoding UTF8
  if ($c -match $pattern) { $target = $f.FullName; break }
}
if (-not $target) { throw "No MaterialApp/GetMaterialApp/CupertinoApp found under lib/." }
Write-Output "Target app file: $target"

# 3) inject imports + routes
$src = Get-Content $target -Raw -Encoding UTF8

if ($src -notmatch "screens/profile_screen\.dart") { $src = "import 'screens/profile_screen.dart';`r`n" + $src }
if ($src -notmatch "screens/sign_up_screen\.dart") { $src = "import 'screens/sign_up_screen.dart';`r`n" + $src }

$appMatch = [regex]::Match($src, $pattern)
if (-not $appMatch.Success) { throw "Unexpected: app match failed." }

if ($src -match 'routes\s*:\s*\{') {
  if ($src -notmatch "[\"']/profile[\"']\s*:") {
    $src = [regex]::Replace($src, 'routes\s*:\s*\{', "routes: {`r`n      '/profile': (ctx) => const ProfileScreen(),", 1)
  }
  if ($src -notmatch "[\"']/signup[\"']\s*:") {
    $src = [regex]::Replace($src, 'routes\s*:\s*\{', "routes: {`r`n      '/signup': (ctx) => const SignUpScreen(),", 1)
  }
} else {
  $idx = $appMatch.Index + $appMatch.Length
  $inject = "`r`n      routes: { '/profile': (ctx) => const ProfileScreen(), '/signup': (ctx) => const SignUpScreen(), },"
  $src = $src.Insert($idx, $inject)
}

Write-Utf8NoBom $target $src

# 4) pub get (best-effort)
try { flutter pub get | Out-Host } catch { Write-Output "flutter pub get failed (ignored): $_" }

Write-Output ""
Write-Output "DONE. Routes injected in:"
Write-Output "  $target"
Write-Output "Open '/signup' to create an account, and '/profile' to view profile."
exit 0
