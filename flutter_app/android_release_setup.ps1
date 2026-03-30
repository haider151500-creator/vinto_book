param(
  [string]$ProjectPath = "C:\Users\324\Desktop\New folder (2)\flutter_app_skeleton\flutter_app",
  [string]$StorePass = "Haider#2468_store",
  [string]$KeyPass = "Haider#2468_key",
  [string]$Alias = "upload"
)

Write-Host "== Android release setup ==" -ForegroundColor Cyan
Write-Host "ProjectPath: $ProjectPath"

if (!(Test-Path $ProjectPath)) {
  Write-Error "ProjectPath not found: $ProjectPath"
  exit 1
}

$KeyPath = Join-Path $env:USERPROFILE "upload-keystore.jks"
$DName = "CN=Haider,O=MyShop,L=Baghdad,S=Baghdad,C=IQ"

# Find keytool
function Get-Keytool {
  $cmd = (Get-Command keytool -ErrorAction SilentlyContinue)
  if ($cmd) { return $cmd.Source }
  if ($env:JAVA_HOME) {
    $javaKeytool = Join-Path $env:JAVA_HOME "bin\keytool.exe"
    if (Test-Path $javaKeytool) { return $javaKeytool }
  }
  $studioKeytool = "C:\Program Files\Android\Android Studio\jbr\bin\keytool.exe"
  if (Test-Path $studioKeytool) { return $studioKeytool }
  return $null
}

$keytool = Get-Keytool
if (-not $keytool) {
  Write-Error "keytool not found. Install JDK or Android Studio, or set JAVA_HOME."
  exit 1
}
Write-Host "Using keytool: $keytool"

# Generate keystore if missing
if (Test-Path $KeyPath) {
  Write-Host "Keystore already exists at $KeyPath"
} else {
  & $keytool -genkeypair -noprompt -alias $Alias -keyalg RSA -keysize 2048 -validity 10000 `
    -keystore $KeyPath -storetype JKS -storepass $StorePass -keypass $KeyPass -dname $DName
  if ($LASTEXITCODE -ne 0) {
    Write-Error "Failed to generate keystore."
    exit 1
  }
  Write-Host "Keystore created: $KeyPath"
}

# Write key.properties
$keyPathForGradle = $KeyPath -replace '\\','/'
$keyPropsPath = Join-Path $ProjectPath "android\key.properties"
@"
storePassword=$StorePass
keyPassword=$KeyPass
keyAlias=$Alias
storeFile=$keyPathForGradle
"@ | Set-Content -Encoding UTF8 -Path $keyPropsPath
Write-Host "Wrote: $keyPropsPath"

# Build APK
Push-Location $ProjectPath
flutter clean
flutter pub get
flutter build apk --release
Pop-Location

$apk = Join-Path $ProjectPath "build\app\outputs\flutter-apk\app-release.apk"
Write-Host ("Done. APK: " + $apk) -ForegroundColor Green
