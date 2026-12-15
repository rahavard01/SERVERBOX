# SERVERBOX

Windows-first agentless Linux monitoring, Flutter development preview 0.1.0.

## Run on Windows
Install Flutter 3.35.6 and Visual Studio Desktop development with C++.

```powershell
flutter create --platforms=windows --project-name serverbox --org com.serverbox .
flutter pub get
flutter run -d windows
```

CI generates the Windows runner, analyzes and tests the app, and builds a preview artifact. Password authentication, SSH host-key verification, local credential storage and live Linux metrics are implemented in the first source milestone; not yet validated on a real Windows machine. Interactive terminal, SFTP, Docker, SSH keys, detailed charts and bulk scripts remain roadmap items. Never commit credentials.

## Detail workspace
Open a server card for CPU, RAM, root filesystem and network history, uptime, one-shot SSH commands (not an interactive terminal), and read-only process/systemd/Docker listings. These tools are source milestones pending Windows and real-server validation.

## 0.2 development milestone
Interactive PTY terminal tabs, ANSI terminal rendering, and native SFTP browsing, upload (exclusive create), download (new local path), mkdir, rename, and confirmed deletion. Connections inherit the verified SSH transport. Build/test and real-server interoperability are required before declaring production readiness.

## Profile and batch workspace
Password or PEM/OpenSSH private-key profiles, editable connection settings, server groups and confirmed batch script execution with per-server results. Live connections refresh in bounded parallel groups. All profiles and SSH pins remain local. CI uses Windows Server 2022 for Visual Studio 2022 compatibility.

## Desktop controls and management
Custom Windows title bar, minimum window size, dark/light card styling, in-app resource warning, searchable process/service/container lists, confirmed start/stop/restart and process termination, and log/inspect views. Privileged operations use the logged-in user's existing privileges; the app does not elevate or silently run sudo.

## Forwarding, text editing and installation
Local TCP port forwarding binds loopback only and closes with the SSH transport/workspace. UTF-8 text files up to 1 MiB can be edited and saved as a new remote file to preserve originals. The Windows pipeline creates an original multi-size icon, portable release directory and per-user Inno Setup installer with SHA-256 checksum. Installers are unsigned development builds; a trusted signing certificate, native UI acceptance tests and real-server SSH/SFTP interoperability testing are outstanding. No project license has been selected yet.

## Validation
The SSH interoperability workflow exercises a disposable loopback OpenSSH instance: verified host fingerprint, metrics, command execution, PTY, SFTP file roundtrip and local TCP forwarding. It generates credentials at runtime and requires no production hosts. The integration test is skipped outside that environment.

## Native Windows updater (0.2.1)

Install the new setup once, or extract the new portable ZIP into its own writable folder. Launch the root `serverbox.exe`, not the executable in `app/`. The standalone Go launcher supervises Flutter, checks official non-draft/non-prerelease GitHub Releases at startup and every 30 minutes while open, and stages the verified app bundle under `.serverbox-update/versions/`. It never closes a running session to install an update. A complete staged bundle is selected on the next launch, before Flutter starts. Flutter acknowledges successful startup after loading local profiles and drawing a frame. A failed or interrupted trial is rejected and the previously accepted version remains available. A rejected release is not retried until a higher version is published.

The launcher verifies the fixed GitHub HTTPS origin, exact release asset names, version, bounded ZIP sizes, SHA-256 checksum, available GitHub asset digest and safe archive paths. Checksums are integrity checks, not independent code signatures; no Authenticode or offline signing key is currently configured. Local server profiles and secure-storage identifiers are not modified by the updater. The launcher itself remains stable; an incompatible launcher upgrade requires a new installer. Portable folders must be writable for auto-updates. Logs are local in `.serverbox-update/launcher.log`. No telemetry or production credentials are sent to GitHub.

CI requires Flutter analysis/tests, native launcher tests, real update-bundle extraction and isolated OpenSSH tests before publishing a new version as a regular GitHub Release. Existing release assets are not overwritten. Use a new version for every published binary update.

## 0.2.2 workspace
The Windows chrome retains drag/minimize/maximize/close controls without duplicate branding, and restores a work-area-clamped window position. Dashboard navigation includes global SSH terminals, remote files, groups, batch scripts and preferences. Terminal sessions live in an app-owned hub and use a separate working SSH transport so a monitoring failure does not close an interactive shell. The first server terminal and SFTP home load when selected; services and Docker load on entry; process CPU is sampled from /proc over one second while visible. Metric drilldowns are read-only; no cache flush or automatic remote changes. Saved scripts and local preferences use the existing secure storage identity. Borders, shadows and satin gradients are static. Native launcher ABI and profile storage keys are unchanged.

## Terminal sessions (0.3.14)

New session opens a tab immediately, even during an Overview refresh. Each tab
connects independently and verifies the same SSH host pin as monitoring.
After a transport failure the tab makes one automatic attempt. If that fails,
Retry remains available until the tab is closed. No buffered input is replayed.

When tmux is available, SERVERBOX uses a randomly named private tmux socket per
tab, with no change to the user's tmux configuration. Reconnecting to a surviving
session preserves its shell and running processes. Otherwise, a new shell starts
in the same tab. No software is installed on the server. Closing a connected
tab requests termination of that tab's session. Closing the app or tab while
offline may leave a detached tmux session on the host. Session identifiers are
kept in memory only, so recovery applies while the tab remains open.
