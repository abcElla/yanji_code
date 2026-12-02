[CmdletBinding()]
param([ValidateRange(1,65535)][int]$WebPort = 8088)
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$OutputEncoding = [System.Text.Encoding]::UTF8
. (Join-Path $PSScriptRoot 'web-process-control.ps1')
$runtimeDir = Join-Path $PSScriptRoot '.runtime'
$statePath = Join-Path $runtimeDir ("web-$WebPort.json")
$serverScript = Join-Path $PSScriptRoot 'web-spa-server.py'
$webDir = Join-Path (Split-Path -Parent $PSScriptRoot) 'yanji\apps\mobile\build\web'
New-Item -ItemType Directory -Path $runtimeDir -Force | Out-Null
$webLock = $null
try { $webLock = [IO.File]::Open((Join-Path $runtimeDir 'web-control.lock'),[IO.FileMode]::OpenOrCreate,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None) }
catch { throw '另一个 Web 启停操作正在进行，请稍后重试。' }
try {
    # Never trust a bare legacy web.pid or kill an arbitrary port owner.
    $listener = Get-YanjiWebListener $WebPort $serverScript $webDir
    $records = @()
    if (Test-Path -LiteralPath $statePath) {
        $state = Get-Content -LiteralPath $statePath -Raw -Encoding UTF8 | ConvertFrom-Json
        $records = @($state.records)
    }
    if ($listener) {
        $records = @((New-YanjiProcessRecord -ProcessId $listener.ProcessId -Name 'Web server')) + @($records | Where-Object { $_.process_id -ne $listener.ProcessId })
    }
    foreach ($record in $records) {
        if (-not (Test-YanjiProcessRecord $record)) { continue }
        $process = Get-CimInstance Win32_Process -Filter ('ProcessId=' + [int]$record.process_id)
        if (-not (Test-YanjiWebCommand $process $serverScript $webDir $WebPort)) { throw 'Web 进程身份发生变化，未关闭该进程。' }
        Stop-YanjiRecordedProcess $record
    }
    if (Get-NetTCPConnection -LocalPort $WebPort -State Listen -ErrorAction SilentlyContinue) { throw "端口 $WebPort 仍在监听，未继续关闭后端。" }
    if (Test-Path -LiteralPath $statePath) { Remove-Item -LiteralPath $statePath -Force }
    Write-Host "Web 前端 (:$WebPort) 已关闭。" -ForegroundColor Green
    & (Join-Path $PSScriptRoot 'stop-yanji.ps1')
} finally { if ($webLock) { $webLock.Dispose() } }
