$ErrorActionPreference = 'Stop'
Set-Location $PSScriptRoot
$sdk = 'D:\bin\Android\Sdk'
$env:ANDROID_HOME = $sdk
$env:ANDROID_SDK_ROOT = $sdk
$env:ANDROID_AVD_HOME = 'D:\bin\Android\avd'
$env:JAVA_HOME = 'D:\bin\Android\android-studio\jbr'
$env:GRADLE_USER_HOME = 'D:\bin\Android\gradle-wrapper'
$flutter = 'E:\flutter_windows_3.47.5-stable\flutter\bin\flutter.bat'
$adb = Join-Path $sdk 'platform-tools\adb.exe'
$env:PATH = "$env:JAVA_HOME\bin;$sdk\platform-tools;$env:PATH"
if (!(Test-Path $flutter)) { throw "Flutter not found: $flutter" }
if (!(Test-Path '.env')) { throw '.env is missing in the mobile folder.' }
& $adb start-server
function Find-YanjiDevice {
    foreach ($line in (& $adb devices)) {
        if ($line -match '^(emulator-\d+)\s+device$') {
            $serial = $Matches[1]
            $avd = & $adb -s $serial emu avd name 2>$null
            if ($avd -contains 'Yanji_API_36') { return $serial }
        }
    }
}
$serial = Find-YanjiDevice
if (!$serial) {
    Write-Host 'Starting Android emulator. Please wait...'
    Start-Process (Join-Path $sdk 'emulator\emulator.exe') -ArgumentList '-avd Yanji_API_36 -no-snapshot -no-boot-anim -scale 0.3 -no-skin'
}
$deadline = (Get-Date).AddMinutes(5)
do {
    $serial = Find-YanjiDevice
    if ($serial) { $booted = (& $adb -s $serial shell getprop sys.boot_completed 2>$null).Trim() -eq '1' }
    if ($serial -and $booted) { break }
    if ((Get-Date) -gt $deadline) { throw 'Emulator startup timed out.' }
    Start-Sleep -Seconds 2
} while ($true)
& (Join-Path $PSScriptRoot 'place-emulator.ps1')
& $adb -s $serial shell input keyevent 224
& $adb -s $serial shell wm dismiss-keyguard
& $adb -s $serial shell cmd statusbar collapse
Write-Host 'Frontend appears in the Android emulator window. r = reload, q = stop.'
& $flutter run -d $serial --dart-define-from-file=.env
if ($LASTEXITCODE -ne 0) { throw 'Flutter failed. Read the error above.' }
