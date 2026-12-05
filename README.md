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
