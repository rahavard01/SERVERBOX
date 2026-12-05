# SERVERBOX

A Windows-first, agentless Linux server monitoring and management application built with Flutter.

## Development preview

The initial milestone is an independently designed dashboard with real SSH metrics. Full NeoServer-style feature parity is a roadmap, not a completed feature set.

## Run on Windows

Install Flutter 3.35.6 or newer with the Windows desktop toolchain (Visual Studio Desktop development with C++). From the repository root:

```powershell
flutter create --platforms=windows --project-name serverbox --org com.serverbox .
flutter pub get
flutter run -d windows
```

The Windows runner is generated locally until the Windows build is validated. Never commit credentials, private keys, or server inventories.
