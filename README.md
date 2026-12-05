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
