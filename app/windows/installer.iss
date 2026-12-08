; NoXray's Windows installer (Inno Setup 6). CI builds it after tool\build_windows.ps1:
;   iscc /DAppVersion=2.2.0 /DSourceDir=build\windows\x64\runner\Release windows\installer.iss
; Per-user, no admin: the app can then update itself by running a newer setup silently.
; Keep AppId as it is, or updates install a second copy.

[Setup]
AppId={{FAA486C8-80A7-4089-90AB-088346F565DF}
AppName=NoXray
AppVersion={#AppVersion}
AppPublisher=NoDelay
AppPublisherURL=https://github.com/ChownYourLife/NoXray
DefaultDirName={autopf}\NoXray
DisableProgramGroupPage=yes
DisableDirPage=auto
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputDir=..\build\installer
OutputBaseFilename=NoXray-windows-x64-setup
SetupIconFile=runner\resources\app_icon.ico
UninstallDisplayIcon={app}\noxray.exe
UninstallDisplayName=NoXray
; Closes a running NoXray (and its Xray) so its files can be replaced.
CloseApplications=force
RestartApplications=no
WizardStyle=modern
Compression=lzma2
SolidCompression=yes

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; Flags: unchecked

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\NoXray"; Filename: "{app}\noxray.exe"
Name: "{autodesktop}\NoXray"; Filename: "{app}\noxray.exe"; Tasks: desktopicon

[Run]
; Also runs after a silent update, which is how NoXray reopens itself.
Filename: "{app}\noxray.exe"; Description: "{cm:LaunchProgram,NoXray}"; Flags: nowait postinstall
