#define MyAppName "Mclash"
#ifndef MyAppVersion
#define MyAppVersion "1.0.2"
#endif
#ifndef MyBuildNumber
#define MyBuildNumber "1"
#endif
#define MyPackageVersion MyAppVersion + "+" + MyBuildNumber
#define MyFileVersion MyAppVersion + "." + MyBuildNumber
#define MyAppExeName "Mclash.exe"
// A new icon path prevents Explorer from reusing the previous release icon.
#define MyAppIconName "Mclash-" + MyPackageVersion + ".ico"

[Setup]
AppId={{6C93D89B-75B0-4AE7-A8F3-A0F98048B215}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
VersionInfoVersion={#MyFileVersion}
DefaultDirName={autopf}\Mclash
DefaultGroupName=Mclash
OutputDir=Output
OutputBaseFilename=Mclash-Windows-Setup-{#MyPackageVersion}-x64
PrivilegesRequired=admin
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
UninstallDisplayIcon={app}\{#MyAppIconName}
SetupIconFile=..\mclash\windows\runner\resources\app_icon.ico

[Tasks]
Name: "desktopicon"; Description: "Create a desktop shortcut"; GroupDescription: "Additional shortcuts:"

[Dirs]
Name: "{app}\data"; Permissions: users-modify
Name: "{app}\data\profiles"; Permissions: users-modify
Name: "{app}\data\logs"; Permissions: users-modify
Name: "{app}\data\ruleset"; Permissions: users-modify

[Files]
Source: "..\mclash\build\windows\x64\runner\Release\Mclash.exe"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\mclash\build\windows\x64\runner\Release\*"; Excludes: "*.exe"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "..\windows-package\MclashService.exe"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\windows-package\mihomo.exe"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\windows-package\ruleset\geosite-ai.mrs"; DestDir: "{app}\assets\ruleset"; Flags: ignoreversion
Source: "..\windows-package\ruleset\geosite-youtube.mrs"; DestDir: "{app}\assets\ruleset"; Flags: ignoreversion
Source: "..\windows-package\ruleset\geosite-telegram.mrs"; DestDir: "{app}\assets\ruleset"; Flags: ignoreversion
Source: "..\windows-package\ruleset\geoip-telegram.mrs"; DestDir: "{app}\assets\ruleset"; Flags: ignoreversion
Source: "..\windows-package\ruleset\geosite-google.mrs"; DestDir: "{app}\assets\ruleset"; Flags: ignoreversion
Source: "..\windows-package\ruleset\geosite-cn.mrs"; DestDir: "{app}\assets\ruleset"; Flags: ignoreversion
Source: "..\windows-package\ruleset\geosite-non-cn.mrs"; DestDir: "{app}\assets\ruleset"; Flags: ignoreversion
Source: "..\windows-package\ruleset\geoip-cn.mrs"; DestDir: "{app}\assets\ruleset"; Flags: ignoreversion
Source: "..\windows-package\ruleset\geosite-ai.mrs"; DestDir: "{app}\data\ruleset"; Flags: onlyifdoesntexist
Source: "..\windows-package\ruleset\geosite-youtube.mrs"; DestDir: "{app}\data\ruleset"; Flags: onlyifdoesntexist
Source: "..\windows-package\ruleset\geosite-telegram.mrs"; DestDir: "{app}\data\ruleset"; Flags: onlyifdoesntexist
Source: "..\windows-package\ruleset\geoip-telegram.mrs"; DestDir: "{app}\data\ruleset"; Flags: onlyifdoesntexist
Source: "..\windows-package\ruleset\geosite-google.mrs"; DestDir: "{app}\data\ruleset"; Flags: onlyifdoesntexist
Source: "..\windows-package\ruleset\geosite-cn.mrs"; DestDir: "{app}\data\ruleset"; Flags: onlyifdoesntexist
Source: "..\windows-package\ruleset\geosite-non-cn.mrs"; DestDir: "{app}\data\ruleset"; Flags: onlyifdoesntexist
Source: "..\windows-package\ruleset\geoip-cn.mrs"; DestDir: "{app}\data\ruleset"; Flags: onlyifdoesntexist
Source: "..\mclash\windows\runner\resources\app_icon.ico"; DestDir: "{app}"; DestName: "{#MyAppIconName}"; Flags: ignoreversion

[Icons]
Name: "{group}\Mclash"; Filename: "{app}\{#MyAppExeName}"; IconFilename: "{app}\{#MyAppIconName}"
Name: "{autodesktop}\Mclash"; Filename: "{app}\{#MyAppExeName}"; IconFilename: "{app}\{#MyAppIconName}"; Tasks: desktopicon

[Run]
Filename: "{app}\MclashService.exe"; Parameters: "install --base ""{app}"" --data-dir ""{app}\data"""; Flags: runhidden waituntilterminated
Filename: "{app}\{#MyAppExeName}"; Description: "Launch Mclash"; Flags: nowait postinstall skipifsilent

[UninstallRun]
Filename: "{sys}\reg.exe"; Parameters: "delete ""HKCU\Software\Microsoft\Windows\CurrentVersion\Run"" /v MclashProxySync /f"; Flags: runhidden waituntilterminated; RunOnceId: "RemoveMclashLogonSync"
Filename: "{app}\MclashService.exe"; Parameters: "stop --base ""{app}"" --data-dir ""{app}\data"""; Flags: runhidden waituntilterminated skipifdoesntexist; RunOnceId: "StopMclashService"
Filename: "{app}\MclashService.exe"; Parameters: "restore-system-proxy --base ""{app}"" --data-dir ""{app}\data"" --proxy-backup ""{localappdata}\Mclash\system-proxy-backup.json"""; Flags: runasoriginaluser runhidden waituntilterminated skipifdoesntexist; RunOnceId: "RestoreMclashSystemProxy"
Filename: "{app}\MclashService.exe"; Parameters: "uninstall --base ""{app}"" --data-dir ""{app}\data"""; Flags: runhidden waituntilterminated skipifdoesntexist; RunOnceId: "RemoveMclashService"

[UninstallDelete]
Type: filesandordirs; Name: "{app}\data"
Type: filesandordirs; Name: "{commonappdata}\Mclash"
Type: files; Name: "{app}\mihomoService.exe"
