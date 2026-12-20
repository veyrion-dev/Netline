; Netline Windows installer (Inno Setup 6).
; Packages the Windows build from .github/workflows/build-windows.yml.
; ENGINE DISCLOSURE: Windows uses WebView2, which IS Chromium (Microsoft
; Edge engine) — relaxed on Windows only by Ahmed's decision, because no
; maintained embeddable non-Chromium engine exists for Windows. The
; Evergreen WebView2 Runtime must be present on the user's machine
; (preinstalled on Windows 11 and most Windows 10).
; See docs/desktop-windows-macos.md.
;
; Build (from repo root, after `flutter build windows --release
; -t lib/desktop_main.dart`):
;   iscc /DMyAppVersion=1.1.0 packaging\windows\netline.iss
; Inno Setup is free to use, including commercially (since 6.5 commercial
; users are asked, not required, to buy a licence):
; https://flet.dev/docs/publish/windows/

#ifndef MyAppVersion
  #define MyAppVersion "0.0.0"
#endif
#define MyAppName "Netline"
#define MyAppExeName "netline.exe"
#define MySourceDir "..\..\build\windows\x64\runner\Release"

[Setup]
; Fixed AppId so upgrades replace the same install. Do not reuse elsewhere.
AppId={{7E3A9C41-5B2D-4F08-9A6E-1C4D8B2F5A90}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppPublisher=Veyrion
DefaultDirName={autopf}\Netline
DefaultGroupName=Netline
DisableProgramGroupPage=yes
OutputDir=..\..
OutputBaseFilename=Netline-v{#MyAppVersion}-windows-x64-setup
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
; Per-user install is enough for a shell preview; no admin prompt needed.
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
UninstallDisplayName={#MyAppName}
; Falcon icon: packaging/windows/inject.py decodes app_icon.ico.b64 into
; the CI-generated windows/ runner before the build, so this path holds
; Netline's real icon, not the Flutter template default.
SetupIconFile=..\..\windows\runner\resources\app_icon.ico

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
Source: "{#MySourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\Netline"; Filename: "{app}\{#MyAppExeName}"
Name: "{autodesktop}\Netline"; Filename: "{app}\{#MyAppExeName}"; Tasks: desktopicon

[Run]
Filename: "{app}\{#MyAppExeName}"; Description: "{cm:LaunchProgram,Netline}"; Flags: nowait postinstall skipifsilent
