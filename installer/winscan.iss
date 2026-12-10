; ======================================================
; WinScan Inno Setup 安装包脚本
; 用法：先 dotnet publish -c Release，再用 Inno Setup 编译本脚本
; ======================================================

#define AppName "WinScan"
#define AppVersion "1.1.0"
#define AppPublisher "Kevin Yu"
#define AppExe "WinScan.exe"

[Setup]
AppId={{8F3E6A1C-2A4D-4F9B-A7E5-WINSCAN0001}
AppName={#AppName}
AppVersion={#AppVersion}
AppPublisher={#AppPublisher}
AppCopyright={#AppPublisher}

; 安装到 Program Files
DefaultDirName={autopf}\{#AppName}
DefaultGroupName={#AppName}

; 输出目录
OutputDir=..\installer
OutputBaseFilename=WinScan-Setup-{#AppVersion}

; UAC：应用本身要求管理员（app.manifest），安装包也提权
PrivilegesRequired=admin

; 图标（Inno Setup 只认 .ico）
SetupIconFile=..\WinScan.App\Assets\app.ico
UninstallDisplayIcon={app}\{#AppExe}

; 禁用压缩提示，干净安装
Compression=lzma2
SolidCompression=yes

; 不创建卸载日志残留
UninstallFilesDir={commonappdata}\{#AppName}

; 关闭不需要的页面
WizardStyle=modern
DisableProgramGroupPage=yes

[Files]
; 主程序与依赖（来自 dotnet publish 的输出）
Source: "..\WinScan.App\bin\Release\net8.0-windows\*"; DestDir: "{app}"; Flags: recursesubdirs createallsubdirs

[Icons]
; 桌面快捷方式（admin 模式下自动落到所有用户桌面）
Name: "{autodesktop}\{#AppName}"; Filename: "{app}\{#AppExe}"; IconFilename: "{app}\{#AppExe}"
; 开始菜单
Name: "{group}\{#AppName}"; Filename: "{app}\{#AppExe}"; IconFilename: "{app}\{#AppExe}"
Name: "{group}\卸载 {#AppName}"; Filename: "{uninstallexe}"

[Run]
; 安装完不自动启动（避免 UAC 弹窗打断），仅提示用户
Filename: "{app}\{#AppExe}"; Description: "立即启动 {#AppName}"; Flags: nowait postinstall skipifsilent

[UninstallDelete]
; 卸载时清理用户报告目录（可选：注释掉这行保留数据）
; Type: filesandordirs; Name: "{localappdata}\WinScan\Reports"
