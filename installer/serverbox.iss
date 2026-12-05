#define AppName "SERVERBOX"
#define AppVersion "0.2.0"
[Setup]
AppId={{86D1C4A6-2E4F-45C2-9AE9-6B2D7E91EC57}
AppName={#AppName}
AppVersion={#AppVersion}
DefaultDirName={localappdata}\Programs\SERVERBOX
DefaultGroupName=SERVERBOX
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0
OutputDir=..\dist
OutputBaseFilename=SERVERBOX-Setup-x64
SetupIconFile=..\windows\runner\resources\app_icon.ico
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
UninstallDisplayIcon={app}\serverbox.exe
[Files]
Source: "..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
[Tasks]
Name: "desktopicon"; Description: "Create a desktop shortcut"; Flags: unchecked
[Icons]
Name: "{group}\SERVERBOX"; Filename: "{app}\serverbox.exe"
Name: "{userdesktop}\SERVERBOX"; Filename: "{app}\serverbox.exe"; Tasks: desktopicon
[Run]
Filename: "{app}\serverbox.exe"; Description: "Launch SERVERBOX"; Flags: nowait postinstall skipifsilent
