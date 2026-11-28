[Setup]
AppId={{96C90DF5-D8AC-4C43-A1D8-2D7EB1974A12}
AppName=PCEhance Psychedelic Preview
AppVersion=1.1.0
DefaultDirName={localappdata}\Programs\PCEhance-Psychedelic
DefaultGroupName=PCEhance Psychedelic Preview
PrivilegesRequired=lowest
OutputDir=..\dist
OutputBaseFilename=PCEhance-Setup-1.1.0-preview
SetupIconFile=..\PCEhance.ico
UninstallDisplayIcon={app}\PCEhance.ico
Compression=lzma2
SolidCompression=yes
[Files]
Source: "..\*.ps1"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\*.psm1"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\*.xaml"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\Abrir PCEhance.vbs"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\Abrir PCEhance.cmd"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\PCEhance.ico"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\README.md"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\docs\*"; DestDir: "{app}\docs"; Flags: ignoreversion recursesubdirs
[Icons]
Name: "{group}\PCEhance Psychedelic"; Filename: "{sys}\wscript.exe"; Parameters: """{app}\Abrir PCEhance.vbs"""; IconFilename: "{app}\PCEhance.ico"; WorkingDir: "{app}"
