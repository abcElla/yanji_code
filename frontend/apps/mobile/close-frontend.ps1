$adb = 'D:\bin\Android\Sdk\platform-tools\adb.exe'
foreach ($line in (& $adb devices)) {
    if ($line -match '^(emulator-\d+)\s+device$') {
        $serial = $Matches[1]
        $avd = & $adb -s $serial emu avd name 2>$null
        if ($avd -contains 'Yanji_API_36') {
            & $adb -s $serial shell am force-stop com.example.yanji_mobile
            & $adb -s $serial emu kill
        }
    }
}
Write-Host 'Yanji frontend and emulator closed.'
