#ifndef AppVersion
  #define AppVersion "1.1.0"
#endif

[Setup]
AppId={{8F2A91E4-7B34-4D72-A19E-3C8C7E20F901}
AppName=NEXUS PIG
AppVersion={#AppVersion}
AppPublisher=NEXUS PIG
DefaultDirName={autopf}\NEXUS PIG
DefaultGroupName=NEXUS PIG
DisableProgramGroupPage=yes
OutputDir=..\..\dist
OutputBaseFilename=NEXUS-PIG-Setup-{#AppVersion}
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"
Name: "russian"; MessagesFile: "compiler:Languages\Russian.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
Source: "..\..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\NEXUS PIG"; Filename: "{app}\nexus_pig.exe"
Name: "{autodesktop}\NEXUS PIG"; Filename: "{app}\nexus_pig.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\nexus_pig.exe"; Description: "{cm:LaunchProgram,NEXUS PIG}"; Flags: nowait postinstall skipifsilent
