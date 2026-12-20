Unicode true
RequestExecutionLevel user
SetCompressor /SOLID lzma
!include "MUI2.nsh"
!include "x64.nsh"
!include "LogicLib.nsh"
!include "${FileList}"

!define UninstallKey "Software\Microsoft\Windows\CurrentVersion\Uninstall\Finny"
Name "Finny"
OutFile "${SetupPath}"
InstallDir "$LOCALAPPDATA\Programs\Finny"
InstallDirRegKey HKCU "${UninstallKey}" "InstallLocation"
VIProductVersion "${Version4}"
VIAddVersionKey "ProductName" "Finny"
VIAddVersionKey "FileDescription" "Finny 安装程序"
VIAddVersionKey "FileVersion" "${Version}"
VIAddVersionKey "ProductVersion" "${Version}"
VIAddVersionKey "LegalCopyright" "Copyright (C) 2026 com.finny"

!define MUI_ICON "runner\resources\app_icon.ico"
!define MUI_UNICON "runner\resources\app_icon.ico"
!define MUI_WELCOMEPAGE_TITLE "欢迎安装 Finny"
!define MUI_WELCOMEPAGE_TEXT "为当前 Windows 用户安装 Finny。$\r$\n$\r$\n已有账本和设置会保留在当前用户的数据目录。升级前请先退出 Finny。"
!define MUI_FINISHPAGE_RUN "$INSTDIR\finny.exe"
!define MUI_UNCONFIRMPAGE_TEXT_TOP "将移除 Finny 程序和快捷方式。账本、设置和备份会保留在当前用户的数据目录。"
!insertmacro MUI_PAGE_WELCOME
!insertmacro MUI_PAGE_COMPONENTS
!insertmacro MUI_PAGE_DIRECTORY
!insertmacro MUI_PAGE_INSTFILES
!insertmacro MUI_PAGE_FINISH
!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES
!insertmacro MUI_UNPAGE_FINISH
!insertmacro MUI_LANGUAGE "SimpChinese"

Function .onInit
  ${IfNot} ${RunningX64}
    MessageBox MB_ICONSTOP "此安装包需要 64 位 Windows。" /SD IDOK
    Abort
  ${EndIf}
FunctionEnd

Section "Finny 主程序" Main
  SectionIn RO
  SetShellVarContext current
  IfFileExists "$INSTDIR\Finny.portable" blocked
  IfFileExists "$INSTDIR\UserData\*.*" blocked
  Goto install
  blocked:
    MessageBox MB_ICONSTOP "此处已有便携版或用户数据。请重新选择单独的安装目录。" /SD IDOK
    Abort
  install:
  !insertmacro InstallPayload
  SetOutPath "$INSTDIR"
  WriteUninstaller "$INSTDIR\Uninstall.exe"
  CreateShortcut "$SMPROGRAMS\Finny.lnk" "$INSTDIR\finny.exe"
  WriteRegStr HKCU "${UninstallKey}" "DisplayName" "Finny"
  WriteRegStr HKCU "${UninstallKey}" "DisplayVersion" "${Version}"
  WriteRegStr HKCU "${UninstallKey}" "Publisher" "Finny"
  WriteRegStr HKCU "${UninstallKey}" "InstallLocation" "$INSTDIR"
  WriteRegStr HKCU "${UninstallKey}" "DisplayIcon" "$INSTDIR\finny.exe"
  WriteRegStr HKCU "${UninstallKey}" "UninstallString" '"$INSTDIR\Uninstall.exe"'
  WriteRegDWORD HKCU "${UninstallKey}" "NoModify" 1
  WriteRegDWORD HKCU "${UninstallKey}" "NoRepair" 1
SectionEnd

Section "创建桌面快捷方式" Desktop
  CreateShortcut "$DESKTOP\Finny.lnk" "$INSTDIR\finny.exe"
  WriteRegDWORD HKCU "${UninstallKey}" "DesktopShortcut" 1
SectionEnd

!insertmacro MUI_FUNCTION_DESCRIPTION_BEGIN
  !insertmacro MUI_DESCRIPTION_TEXT ${Main} "安装 Finny，并在开始菜单中创建快捷方式。"
  !insertmacro MUI_DESCRIPTION_TEXT ${Desktop} "在当前用户的桌面创建 Finny 快捷方式。"
!insertmacro MUI_FUNCTION_DESCRIPTION_END

Section "Uninstall"
  SetShellVarContext current
  ReadRegStr $0 HKCU "${UninstallKey}" "InstallLocation"
  ${If} $0 != $INSTDIR
    MessageBox MB_ICONSTOP "安装目录与系统登记不一致，已取消卸载。" /SD IDOK
    Abort
  ${EndIf}
  ClearErrors
  Delete "$INSTDIR\finny.exe"
  IfErrors 0 +3
    MessageBox MB_ICONSTOP "请先退出 Finny，再重新卸载。" /SD IDOK
    Abort
  !insertmacro UninstallPayload
  ReadRegDWORD $0 HKCU "${UninstallKey}" "DesktopShortcut"
  ${If} $0 == 1
    Delete "$DESKTOP\Finny.lnk"
  ${EndIf}
  Delete "$SMPROGRAMS\Finny.lnk"
  DeleteRegKey HKCU "${UninstallKey}"
  Delete "$INSTDIR\Uninstall.exe"
  RMDir "$INSTDIR"
SectionEnd
