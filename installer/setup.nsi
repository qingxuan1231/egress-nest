; EgressNest 安装包脚本（免管理员，装到当前用户目录）
Unicode true
!include "MUI2.nsh"
!include "FileFunc.nsh"
!include "LogicLib.nsh"

!define APP_NAME "EgressNest"
!define APP_VERSION "0.5.73"
!define APP_EXE "egress_nest.exe"
!define REG_INST "Software\EgressNest"
!define REG_UNINST "Software\Microsoft\Windows\CurrentVersion\Uninstall\EgressNest"

; 改名前的旧版本信息：只用来找出旧安装目录、清掉旧快捷方式/旧注册表/旧自启值。
; 应用与文档都不再以旧名自称，这里纯粹是升级清理用。
!define OLD_APP_NAME "Mihomo Port Hub"
!define OLD_APP_EXE "mihomo_port_hub.exe"
!define OLD_REG_INST "Software\MihomoPortHub"
!define OLD_REG_UNINST "Software\Microsoft\Windows\CurrentVersion\Uninstall\MihomoPortHub"
!define OLD_RUN_VALUE "MihomoPortHub"
!define RUN_KEY "Software\Microsoft\Windows\CurrentVersion\Run"

Var OLDINSTDIR
Var CLEANOLD

Name "${APP_NAME}"
OutFile "EgressNest-${APP_VERSION}-x64-setup.exe"
InstallDir "$LOCALAPPDATA\Programs\EgressNest"
InstallDirRegKey HKCU "${REG_INST}" "InstallDir"
RequestExecutionLevel user
SetCompressor /SOLID lzma
SetCompressorDictSize 32
BrandingText "${APP_NAME} ${APP_VERSION} · Windows x64"

; 改名后口径：
;  - 旧名安装目录（含 Program Files 下的历史目录、自定义目录）一律迁到新目录，
;    装完删掉旧目录与旧快捷方式、旧注册表、旧自启值 —— 只留一套，不装出两份；
;  - 用户数据（%APPDATA%）不受影响：新版首启会把旧目录数据复制到新名目录，旧目录保留。
Function .onInit
  ; 安装位置分两类，绝不能混：
  ;  a) 已经装了同名新版（注册表有 InstallDir 且 exe 还在）→ 原目录原地升级，不搬家、不删目录；
  ;  b) 只有改名前的旧版（Mihomo Port Hub）→ 迁到新默认目录，装完清掉旧目录与旧快捷方式；
  ;  c) 都没有 → 装默认目录（$LOCALAPPDATA\Programs\EgressNest）。
  ; 用户 2026-12-29：以前把「已装的新版在自定义目录」当成改名前旧版，提示错误还强制搬到用户目录，
  ; 等于把用户选的安装路径写死了 —— 这里改成按实际情况走。
  StrCpy $0 ""
  StrCpy $1 ""
  ReadRegStr $0 HKCU "${REG_INST}" "InstallDir"
  ${If} $0 != ""
    ${IfNot} ${FileExists} "$0\${APP_EXE}"
      StrCpy $0 ""
    ${EndIf}
  ${EndIf}

  ; 只有找不到同名安装记录，才按「改名前的旧版本」去找
  ${If} $0 == ""
    ReadRegStr $1 HKCU "${OLD_REG_INST}" "InstallDir"
    ${If} $1 == ""
      ReadRegStr $1 HKCU "${OLD_REG_UNINST}" "InstallLocation"
    ${EndIf}
    ${If} $1 == ""
      ${If} ${FileExists} "$LOCALAPPDATA\Programs\${OLD_APP_NAME}\${OLD_APP_EXE}"
        StrCpy $1 "$LOCALAPPDATA\Programs\${OLD_APP_NAME}"
      ${EndIf}
    ${EndIf}
    ${If} $1 == ""
      ${If} ${FileExists} "$PROGRAMFILES32\${OLD_APP_NAME}\${OLD_APP_EXE}"
        StrCpy $1 "$PROGRAMFILES32\${OLD_APP_NAME}"
      ${ElseIf} ${FileExists} "$PROGRAMFILES64\${OLD_APP_NAME}\${OLD_APP_EXE}"
        StrCpy $1 "$PROGRAMFILES64\${OLD_APP_NAME}"
      ${EndIf}
    ${EndIf}
    ${If} $1 != ""
      ${IfNot} ${FileExists} "$1\${OLD_APP_EXE}"
        StrCpy $1 ""
      ${EndIf}
    ${EndIf}
  ${EndIf}

  StrCpy $OLDINSTDIR ""
  StrCpy $CLEANOLD "0"

  ${If} $0 != ""
    StrCpy $INSTDIR $0
    ClearErrors
    FileOpen $2 "$INSTDIR\.install_write_test" w
    ${If} ${Errors}
      StrCpy $INSTDIR "$LOCALAPPDATA\Programs\EgressNest"
      ${IfNot} ${Silent}
        MessageBox MB_OK|MB_ICONINFORMATION "已装的 ${APP_NAME} 在：$\r$\n$0$\r$\n$\r$\n但这个目录现在写不进去（多半需要管理员权限）。$\r$\n这次改装到：$\r$\n$INSTDIR$\r$\n$\r$\n装完请手动删掉上面那个旧目录，别留两套。"
      ${EndIf}
    ${Else}
      FileClose $2
      Delete "$INSTDIR\.install_write_test"
      ${IfNot} ${Silent}
        MessageBox MB_OK|MB_ICONINFORMATION "检测到已安装的 ${APP_NAME}：$\r$\n$0$\r$\n$\r$\n这次在原目录升级，不会另装一套，也不会搬走你的安装路径。"
      ${EndIf}
    ${EndIf}
  ${Else}
    StrCpy $INSTDIR "$LOCALAPPDATA\Programs\EgressNest"
    ${If} $1 != ""
      StrCpy $OLDINSTDIR $1
      ${If} $1 != "$INSTDIR"
        StrCpy $CLEANOLD "1"
        ${IfNot} ${Silent}
          MessageBox MB_OK|MB_ICONINFORMATION "检测到改名前的旧版本（${OLD_APP_NAME}）：$\r$\n$1$\r$\n$\r$\n这次安装到：$\r$\n$INSTDIR$\r$\n$\r$\n装完会删掉旧目录和旧快捷方式（不会留两套）。订阅、设置、端口档案在 %APPDATA% 里，升级后自动沿用。"
        ${EndIf}
      ${EndIf}
    ${Else}
      ${IfNot} ${Silent}
        MessageBox MB_OK|MB_ICONINFORMATION "没有检测到以前的安装记录。$\r$\n$\r$\n这次安装到：$\r$\n$INSTDIR$\r$\n"
      ${EndIf}
    ${EndIf}
  ${EndIf}

  ; 旧进程还在跑：用「能不能以追加方式打开 exe」判断（运行中的 exe 被独占），
  ; 不再用 tasklist/findstr —— 它的输出解析会受 PATH 与栈顺序影响，把「没在跑」
  ; 误判成「在跑」，于是对着空进程发 --quit，旧版会把 --quit 当正常启动，
  ; 新开一个界面永远不退，安装器卡死。
  StrCpy $2 0
  StrCpy $7 0
  ${Do}
    StrCpy $8 "0"
    ${If} ${FileExists} "$INSTDIR\${APP_EXE}"
      ClearErrors
      FileOpen $9 "$INSTDIR\${APP_EXE}" a
      ${If} ${Errors}
        StrCpy $8 "1"
      ${Else}
        FileClose $9
      ${EndIf}
    ${EndIf}
    ${If} $8 == "0"
      ${AndIf} $OLDINSTDIR != ""
      ${AndIf} ${FileExists} "$OLDINSTDIR\${OLD_APP_EXE}"
        ClearErrors
        FileOpen $9 "$OLDINSTDIR\${OLD_APP_EXE}" a
        ${If} ${Errors}
          StrCpy $8 "1"
        ${Else}
          FileClose $9
        ${EndIf}
    ${EndIf}
    ${If} $8 == "0"
      ${ExitDo}
    ${EndIf}
    ${If} $2 >= 3
      ${IfNot} ${Silent}
        MessageBox MB_OK|MB_ICONSTOP "${APP_NAME}还在运行，正常退出没能完成。$\r$\n请右键托盘图标 →「退出」，或在任务管理器里结束它，然后重新运行安装包。"
      ${EndIf}
      Abort
    ${EndIf}
    IntOp $2 $2 + 1
    ${IfNot} ${Silent}
      MessageBox MB_OKCANCEL|MB_ICONEXCLAMATION "检测到 ${APP_NAME} 正在运行。$\r$\n$\r$\n点「确定」：让它正常退出（停内核、恢复系统代理、移除托盘图标）后继续安装。$\r$\n点「取消」：退出安装，稍后自己关掉再装。"
      Pop $3
      ${If} $3 == IDCANCEL
        Abort
      ${EndIf}
    ${EndIf}
    ; --quit 只发一次，并且不等待（Exec 非阻塞）：
    ; 万一目标版本把 --quit 当成正常启动，也顶多是它自己开个界面，安装器不会等死。
    ${If} $7 == 0
      StrCpy $7 1
      ${If} $OLDINSTDIR != ""
        ${If} ${FileExists} "$OLDINSTDIR\${OLD_APP_EXE}"
          Exec '"$OLDINSTDIR\${OLD_APP_EXE}" --quit'
        ${EndIf}
      ${EndIf}
      ${If} ${FileExists} "$INSTDIR\${APP_EXE}"
        Exec '"$INSTDIR\${APP_EXE}" --quit'
      ${EndIf}
    ${EndIf}
    Sleep 6000
  ${Loop}
FunctionEnd

!define MUI_ICON "app.ico"
!define MUI_UNICON "app.ico"
!define MUI_ABORTWARNING
!define MUI_FINISHPAGE_RUN "$INSTDIR\${APP_EXE}"
!define MUI_FINISHPAGE_RUN_TEXT "立即启动 ${APP_NAME}"

!insertmacro MUI_PAGE_WELCOME
!insertmacro MUI_PAGE_LICENSE "LICENSE"
!insertmacro MUI_PAGE_DIRECTORY
!insertmacro MUI_PAGE_INSTFILES
!insertmacro MUI_PAGE_FINISH
!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES
!insertmacro MUI_LANGUAGE "SimpChinese"

Section "主程序" SecMain
  SectionIn RO
  SetOutPath "$INSTDIR"
  File /r "app\*.*"
  File "LICENSE"
  File "NOTICE.md"

  CreateShortCut "$DESKTOP\${APP_NAME}.lnk" "$INSTDIR\${APP_EXE}"
  CreateDirectory "$SMPROGRAMS\${APP_NAME}"
  CreateShortCut "$SMPROGRAMS\${APP_NAME}\${APP_NAME}.lnk" "$INSTDIR\${APP_EXE}"
  CreateShortCut "$SMPROGRAMS\${APP_NAME}\卸载 ${APP_NAME}.lnk" "$INSTDIR\uninstall.exe"

  WriteUninstaller "$INSTDIR\uninstall.exe"

  WriteRegStr HKCU "${REG_INST}" "InstallDir" "$INSTDIR"
  WriteRegStr HKCU "${REG_UNINST}" "DisplayName" "${APP_NAME}"
  WriteRegStr HKCU "${REG_UNINST}" "DisplayVersion" "${APP_VERSION}"
  WriteRegStr HKCU "${REG_UNINST}" "Publisher" "${APP_NAME}"
  WriteRegStr HKCU "${REG_UNINST}" "DisplayIcon" "$INSTDIR\${APP_EXE}"
  WriteRegStr HKCU "${REG_UNINST}" "UninstallString" '"$INSTDIR\uninstall.exe"'
  WriteRegStr HKCU "${REG_UNINST}" "InstallLocation" "$INSTDIR"
  WriteRegDWORD HKCU "${REG_UNINST}" "NoModify" 1
  WriteRegDWORD HKCU "${REG_UNINST}" "NoRepair" 1

  ${GetSize} "$INSTDIR" "/S=0K" $0 $1 $2
  IntFmt $0 "0x%08X" $0
  WriteRegDWORD HKCU "${REG_UNINST}" "EstimatedSize" "$0"

  ; 4) 旧版本收尾：旧自启值搬到新值名（指向新 exe），旧快捷方式/旧目录/旧注册表清掉
  ReadRegStr $6 HKCU "${RUN_KEY}" "${OLD_RUN_VALUE}"
  ${If} $6 != ""
    WriteRegStr HKCU "${RUN_KEY}" "${APP_NAME}" '"$INSTDIR\${APP_EXE}" --silent'
    DeleteRegValue HKCU "${RUN_KEY}" "${OLD_RUN_VALUE}"
  ${EndIf}

  Delete "$DESKTOP\${OLD_APP_NAME}.lnk"
  Delete "$SMPROGRAMS\${OLD_APP_NAME}\${OLD_APP_NAME}.lnk"
  Delete "$SMPROGRAMS\${OLD_APP_NAME}\卸载 ${OLD_APP_NAME}.lnk"
  RMDir "$SMPROGRAMS\${OLD_APP_NAME}"
  DeleteRegKey HKCU "${OLD_REG_UNINST}"
  DeleteRegKey HKCU "${OLD_REG_INST}"
  ${If} $CLEANOLD == "1"
    ${If} $OLDINSTDIR != $INSTDIR
      DetailPrint "清理旧安装目录：$OLDINSTDIR"
      RMDir /r "$OLDINSTDIR"
      ${If} ${FileExists} "$OLDINSTDIR\${OLD_APP_EXE}"
        ${IfNot} ${Silent}
          MessageBox MB_OK|MB_ICONEXCLAMATION "旧目录没能完全删除（可能没有权限或文件被占用）：$\r$\n$OLDINSTDIR$\r$\n$\r$\n请手动删掉这个目录，避免留下两套程序。"
        ${EndIf}
      ${EndIf}
    ${EndIf}
  ${EndIf}
SectionEnd

Section "Uninstall"
  Delete "$DESKTOP\${APP_NAME}.lnk"
  Delete "$SMPROGRAMS\${APP_NAME}\${APP_NAME}.lnk"
  Delete "$SMPROGRAMS\${APP_NAME}\卸载 ${APP_NAME}.lnk"
  RMDir "$SMPROGRAMS\${APP_NAME}"

  ; 旧名残留一起清（改名前的快捷方式）
  Delete "$DESKTOP\${OLD_APP_NAME}.lnk"
  Delete "$SMPROGRAMS\${OLD_APP_NAME}\${OLD_APP_NAME}.lnk"
  Delete "$SMPROGRAMS\${OLD_APP_NAME}\卸载 ${OLD_APP_NAME}.lnk"
  RMDir "$SMPROGRAMS\${OLD_APP_NAME}"

  DeleteRegValue HKCU "${RUN_KEY}" "${APP_NAME}"
  DeleteRegValue HKCU "${RUN_KEY}" "${OLD_RUN_VALUE}"

  ; 用户数据（%APPDATA%\egress-nest 与迁移保留的旧目录）默认保留，避免误删订阅与实例配置
  RMDir /r "$INSTDIR"

  DeleteRegKey HKCU "${REG_UNINST}"
  DeleteRegKey HKCU "${REG_INST}"
  DeleteRegKey HKCU "${OLD_REG_UNINST}"
  DeleteRegKey HKCU "${OLD_REG_INST}"
SectionEnd
