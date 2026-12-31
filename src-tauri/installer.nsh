; 설치가 끝나면 항상 바탕화면 바로가기를 만든다 (업데이트 때 사용자가 지운 바로가기는 다시 만들지 않음)
!macro NSIS_HOOK_POSTINSTALL
  ${If} $UpdateMode <> 1
    CreateShortcut "$DESKTOP\${PRODUCTNAME}.lnk" "$INSTDIR\${MAINBINARYNAME}.exe"
  ${EndIf}
!macroend
!macro NSIS_HOOK_POSTUNINSTALL
  ${If} $UpdateMode <> 1
    Delete "$DESKTOP\${PRODUCTNAME}.lnk"
  ${EndIf}
!macroend
