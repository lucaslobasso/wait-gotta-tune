<#
.SYNOPSIS
  One-time setup of the Android release signing key for Wait, Gotta Tune!

.DESCRIPTION
  Creates a keystore (RSA 2048, valid about 27 years, CN=Wait Gotta Tune) with random
  passwords, saves it with passwords.txt and README.txt in a folder OUTSIDE the repo, and
  stores it as the four GitHub Actions secrets the Android workflow reads:
  ANDROID_KEYSTORE_BASE64, ANDROID_KEYSTORE_PASSWORD, ANDROID_KEY_ALIAS, ANDROID_KEY_PASSWORD.

  Uses keytool (JAVA_HOME, Program Files JDKs, Android Studio) when found, otherwise openssl.
  Passwords are never printed. Never commit the keystore, and back the folder up: if the
  key is lost, installed apps can no longer be updated (users would have to uninstall first).

.PARAMETER OutDir
  Folder for the keystore and notes. Default: $HOME\Documents\keys\wait-gotta-tune-android.
  The script refuses to overwrite an existing keystore.

.PARAMETER NoSecrets
  Only create the files; do not call gh (used for testing).

.PARAMETER Repo
  GitHub repository that receives the secrets.
#>
[CmdletBinding()]
param(
  [string]$OutDir = (Join-Path $HOME 'Documents\keys\wait-gotta-tune-android'),
  [switch]$NoSecrets,
  [string]$Repo = 'lucaslobasso/wait-gotta-tune'
)
$ErrorActionPreference = 'Stop'

$alias = 'wait-gotta-tune'
$subject = 'Wait Gotta Tune'
$validityDays = 10000   # about 27 years
$keystorePath = Join-Path $OutDir 'wait-gotta-tune-release.keystore'

if (Test-Path $keystorePath) { throw "Refusing to overwrite $keystorePath. Choose another -OutDir." }

# --- find a tool -------------------------------------------------------------
function Find-Keytool {
  $candidates = @()
  if ($env:JAVA_HOME) { $candidates += Join-Path $env:JAVA_HOME 'bin\keytool.exe' }
  foreach ($root in @($env:ProgramFiles, ${env:ProgramFiles(x86)})) {
    if (-not $root) { continue }
    foreach ($vendor in 'Java', 'Eclipse Adoptium', 'Microsoft', 'Amazon Corretto', 'Zulu', 'BellSoft', 'Android\Android Studio') {
      $base = Join-Path $root $vendor
      if (Test-Path $base) {
        $candidates += Get-ChildItem $base -Directory -ErrorAction SilentlyContinue |
          ForEach-Object { Join-Path $_.FullName 'bin\keytool.exe' }
        $candidates += Join-Path $base 'jbr\bin\keytool.exe'
      }
    }
  }
  $candidates += Join-Path $env:LOCALAPPDATA 'Programs\Android Studio\jbr\bin\keytool.exe'
  $onPath = Get-Command keytool -ErrorAction SilentlyContinue
  if ($onPath) { $candidates = @($onPath.Source) + $candidates }
  $candidates | Where-Object { $_ -and (Test-Path $_) } | Select-Object -First 1
}
function Find-OpenSsl {
  $onPath = Get-Command openssl -ErrorAction SilentlyContinue
  if ($onPath) { return $onPath.Source }
  $git = Get-Command git -ErrorAction SilentlyContinue
  $c = @(
    (Join-Path $env:ProgramFiles 'Git\usr\bin\openssl.exe'),
    (Join-Path $env:ProgramFiles 'Git\mingw64\bin\openssl.exe')
  )
  if ($git) { $c += Join-Path (Split-Path (Split-Path $git.Source)) 'usr\bin\openssl.exe' }
  $c | Where-Object { Test-Path $_ } | Select-Object -First 1
}

$keytool = Find-Keytool
$openssl = if ($keytool) { $null } else { Find-OpenSsl }
if (-not $keytool -and -not $openssl) {
  throw 'Neither keytool (a JDK) nor openssl was found. Install a JDK (for example: winget install EclipseAdoptium.Temurin.17.JDK) or Git for Windows, then run this again.'
}

if (-not $NoSecrets) {
  if (-not (Get-Command gh -ErrorAction SilentlyContinue)) { throw 'The GitHub CLI (gh) is required to set the secrets.' }
  gh auth status *> $null
  if ($LASTEXITCODE -ne 0) { throw 'Run "gh auth login" first.' }
}

# --- random password (letters and digits only, so it is safe in every tool) --
function New-Password([int]$Length = 24) {
  $chars = [char[]]'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789'
  $bytes = [byte[]]::new($Length)
  [System.Security.Cryptography.RandomNumberGenerator]::Fill($bytes)
  -join ($bytes | ForEach-Object { $chars[$_ % $chars.Length] })
}
# One password for the store and the key: PKCS12 keystores require them to match.
$password = New-Password

New-Item -ItemType Directory -Force -Path $OutDir | Out-Null

# --- generate ----------------------------------------------------------------
if ($keytool) {
  Write-Host "Using keytool: $keytool"
  & $keytool -genkeypair -storetype PKCS12 -keystore $keystorePath -alias $alias `
    -keyalg RSA -keysize 2048 -validity $validityDays -dname "CN=$subject" `
    -storepass $password -keypass $password 2>&1 | Out-Null
  if ($LASTEXITCODE -ne 0) { throw 'keytool failed.' }
} else {
  Write-Host "Using openssl: $openssl"
  $work = Join-Path ([IO.Path]::GetTempPath()) ("wgt-key-" + [guid]::NewGuid().ToString('N'))
  New-Item -ItemType Directory -Path $work | Out-Null
  try {
    $keyPem = Join-Path $work 'key.pem'
    $certPem = Join-Path $work 'cert.pem'
    $env:WGT_PASS = $password
    & $openssl req -x509 -newkey rsa:2048 -nodes -keyout $keyPem -out $certPem `
      -days $validityDays -subj "/CN=$subject" 2>&1 | Out-Null
    if ($LASTEXITCODE -ne 0) { throw 'openssl req failed.' }
    & $openssl pkcs12 -export -inkey $keyPem -in $certPem -name $alias `
      -out $keystorePath -passout env:WGT_PASS 2>&1 | Out-Null
    if ($LASTEXITCODE -ne 0) { throw 'openssl pkcs12 failed.' }
  } finally {
    Remove-Item Env:\WGT_PASS -ErrorAction SilentlyContinue
    Remove-Item $work -Recurse -Force -ErrorAction SilentlyContinue
  }
}
if (-not (Test-Path $keystorePath)) { throw 'The keystore was not created.' }

# --- notes next to the keystore ---------------------------------------------
Set-Content -Path (Join-Path $OutDir 'passwords.txt') -Encoding ascii -Value @(
  "Keystore file: wait-gotta-tune-release.keystore (PKCS12)"
  "Key alias:      $alias"
  "Store password: $password"
  "Key password:   $password"
)
Set-Content -Path (Join-Path $OutDir 'README.txt') -Encoding ascii -Value @(
  'Release signing key for Wait, Gotta Tune! (Android)'
  ''
  'Created: ' + (Get-Date -Format 'yyyy-MM-dd')
  "Subject: CN=$subject, RSA 2048, valid about 27 years"
  ''
  'The GitHub Actions workflow signs every APK with this key (repo secrets'
  'ANDROID_KEYSTORE_BASE64, ANDROID_KEYSTORE_PASSWORD, ANDROID_KEY_ALIAS, ANDROID_KEY_PASSWORD).'
  ''
  'KEEP THIS FOLDER SAFE and back it up (not in git, not in a public place).'
  'If the key is lost, new APKs cannot be installed over old ones: everyone would'
  'have to uninstall the app first. Anyone who has the key can publish "updates" of the app.'
  ''
  'Check which key signed an APK:'
  '  apksigner verify --print-certs wait-gotta-tune-<version>.apk'
)

# --- secrets -----------------------------------------------------------------
if ($NoSecrets) {
  Write-Host "Created (no secrets set): $OutDir"
  return
}
$b64 = [Convert]::ToBase64String([IO.File]::ReadAllBytes($keystorePath))
$secrets = [ordered]@{
  ANDROID_KEYSTORE_BASE64   = $b64
  ANDROID_KEYSTORE_PASSWORD = $password
  ANDROID_KEY_ALIAS         = $alias
  ANDROID_KEY_PASSWORD      = $password
}
foreach ($name in $secrets.Keys) {
  # The value goes through stdin, so it never shows up in a process list or on screen.
  $secrets[$name] | gh secret set $name -R $Repo
  if ($LASTEXITCODE -ne 0) { throw "Setting $name failed." }
}
Write-Host ''
Write-Host "Done. Key saved in: $OutDir (back it up)."
Write-Host "Secrets set on $Repo. Next: tell Claude to tag v0.2.1 (the APK is then signed with this key)."
