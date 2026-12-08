# Run on a trusted Windows PC with Java keytool and authenticated GitHub CLI.
# The release key is exclusive to SERVERBOX. Never share the key or password.
$ErrorActionPreference = 'Stop'
$repo = 'rahavard01/SERVERBOX'
$dir = Join-Path $env:LOCALAPPDATA 'SERVERBOX-signing'
New-Item -ItemType Directory -Force $dir | Out-Null
$key = Join-Path $dir 'serverbox-release.p12'
$cert = Join-Path $dir 'serverbox-cert.der'
if (Test-Path $key) { throw "Existing key found at $key. Do not replace it. Reuse the original key." }
if (-not (Get-Command keytool -ErrorAction SilentlyContinue)) { throw 'Install Java JDK and make keytool available.' }
if (-not (Get-Command gh -ErrorAction SilentlyContinue)) { throw 'Install GitHub CLI and run gh auth login first.' }
gh auth status
if ($LASTEXITCODE -ne 0) { throw 'GitHub authentication required' }
# Never replace an existing release identity, even when the local key is missing.
$remoteVariables = gh variable list --repo $repo --json name | ConvertFrom-Json
if ($LASTEXITCODE -ne 0) { throw 'Could not inspect repository variables.' }
$remoteSecrets = gh secret list --repo $repo --json name | ConvertFrom-Json
if ($LASTEXITCODE -ne 0) { throw 'Could not inspect repository secrets.' }
if (($remoteVariables.name -contains 'SERVERBOX_ANDROID_CERT_SHA256') -or
    ($remoteSecrets.name -contains 'SERVERBOX_ANDROID_KEYSTORE_B64') -or
    ($remoteSecrets.name -contains 'SERVERBOX_ANDROID_KEYSTORE_PASSWORD')) {
  throw 'Existing signing configuration found. Preserve and reuse its original key; do not generate a replacement.'
}
$secure = Read-Host 'Choose a strong permanent signing password (at least 12 characters)' -AsSecureString
$bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
try {
  $password = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr)
  if ($password.Length -lt 12) { throw 'Password too short.' }
  $env:SERVERBOX_SIGNING_PASSWORD = $password
  keytool -genkeypair -keystore $key -storetype PKCS12 -alias serverbox -keyalg RSA -keysize 3072 -validity 10000 -dname 'CN=SERVERBOX' -storepass:env SERVERBOX_SIGNING_PASSWORD -keypass:env SERVERBOX_SIGNING_PASSWORD
  if ($LASTEXITCODE -ne 0) { throw 'Key creation failed' }
  keytool -exportcert -alias serverbox -keystore $key -storepass:env SERVERBOX_SIGNING_PASSWORD -file $cert
  if ($LASTEXITCODE -ne 0) { throw 'Certificate export failed' }
  $pin = (Get-FileHash -Algorithm SHA256 $cert).Hash.ToLowerInvariant()
  [Convert]::ToBase64String([IO.File]::ReadAllBytes($key)) | gh secret set SERVERBOX_ANDROID_KEYSTORE_B64 --repo $repo
  if ($LASTEXITCODE -ne 0) { throw 'Key upload failed. Preserve the existing key and retry manually.' }
  $password | gh secret set SERVERBOX_ANDROID_KEYSTORE_PASSWORD --repo $repo
  if ($LASTEXITCODE -ne 0) { throw 'Password upload failed. Preserve the existing key and retry manually.' }
  gh variable set SERVERBOX_ANDROID_CERT_SHA256 --repo $repo --body $pin
  if ($LASTEXITCODE -ne 0) { throw 'Certificate pin configuration failed.' }
  Write-Host "Key stored at $key. Back up the key and password offline before publishing."
} finally {
  [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
  Remove-Item Env:SERVERBOX_SIGNING_PASSWORD -ErrorAction SilentlyContinue
  $password = $null
}
