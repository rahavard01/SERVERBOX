# SERVERBOX Android — 0.3.0

Android and Windows share SSH, secure profile storage, polling and management engines. Android has its own touch workspace and native APK updater; Windows retains its existing launcher.

## Build and test

The `feature/android` branch builds a test APK in GitHub Actions. Download the `SERVERBOX-Android-test` artifact from a successful Android build and extract the APK. The test package (`com.serverbox.serverbox.test`, label SERVERBOX Test) is intentionally separate from the official app. Its native updater is disabled. Do not use real credentials until the build and device checks are complete.

Test phone and tablet portrait/landscape, system Back, keyboard and Ctrl/Alt/Tab/arrows, touch selection handles and scrolling, clipboard, multiple SSH sessions, SSH host-key confirmation, connection changes, background/resume, all management screens, SFTP upload/download/document picker/permissions, and encrypted profile import/export. Windows regression and OpenSSH tests must pass before merging. A device test of the installer and a real in-place signed APK upgrade is required.

## Official signing (one time)

From a trusted local clone on Windows, run `powershell -ExecutionPolicy Bypass -File scripts/init-android-signing.ps1` after Java JDK and GitHub CLI are available. The script creates a dedicated PKCS12 SERVERBOX key, stores the encrypted keystore and password in repository Actions secrets, and sets the certificate SHA-256 variable. Keep an encrypted offline backup of the original key and password. Never regenerate or share the key. Do not reuse MONEYBOX signing credentials.

After review and merge to main, enable automatic Android release publication with `gh variable set SERVERBOX_ANDROID_RELEASES_ENABLED --repo rahavard01/SERVERBOX --body true`, then run the Android build workflow on main with Publish enabled for the initial official APK. Subsequent main pushes with new version names and strictly increasing pubspec build numbers publish the Android APK automatically. Keep the package ID and signing certificate unchanged.

Windows releases remain `vX.Y.Z`. Android releases use `android-vX.Y.Z` and are never marked GitHub's latest release, so they cannot interfere with the Windows launcher. Android's update bridge discovers official Android tags and validates manifest size/hash, newer version code, package identity and the original installed signing certificate, then offers installation through Android's own installer. Native updates require the user to approve installation; no OTA code loader is used. No profile data is cleared. Debug/test APKs cannot be upgraded into the official package; export an encrypted backup and import into the official app if needed.

## Profile transfer

Settings > Profile transfer supports AES-256-GCM authenticated encrypted backups with a strong separate password, random salt/nonce and PBKDF2-HMAC-SHA256 (600,000 iterations). Import merges new profile IDs without replacing existing profiles. SSH host trust is not imported; verify fingerprints on the destination device. Keep backups and passwords private. The Android SAF picker saves files selected by the user without broad storage access.

## Known boundaries

Android OS can suspend or terminate background SSH sessions; no permanent foreground-service mode is enabled by default. Disk I/O reports recognized whole-disk counters (not a per-filesystem benchmark). Text editing preserves the original remote file by saving an edited copy. A debug artifact is not evidence of a successful signed update: perform a real in-place update test before depending on it.
