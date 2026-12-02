[CmdletBinding()]
param([ValidateRange(1,65535)][int]$WebPort = 8088, [switch]$NoBrowser)
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$OutputEncoding = [System.Text.Encoding]::UTF8
. (Join-Path $PSScriptRoot 'web-process-control.ps1')
$scriptRoot = $PSScriptRoot
$projectRoot = Split-Path -Parent $scriptRoot
$webDir = Join-Path $projectRoot 'yanji\apps\mobile\build\web'
$serverScript = Join-Path $scriptRoot 'web-spa-server.py'
$runtimeDir = Join-Path $scriptRoot '.runtime'
$logDir = Join-Path $scriptRoot 'logs'
$statePath = Join-Path $runtimeDir ("web-$WebPort.json")
New-Item -ItemType Directory -Path $runtimeDir,$logDir -Force | Out-Null
$webLock = $null
try { $webLock = [IO.File]::Open((Join-Path $runtimeDir 'web-control.lock'),[IO.FileMode]::OpenOrCreate,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None) }
catch { throw '另一个 Web 启停操作正在进行，请稍后重试。' }
try {
    if (-not (Test-Path -LiteralPath (Join-Path $webDir 'index.html'))) { throw "没有 Web 构建产物：$webDir，请先运行 flutter build web。" }
    $cfg = Get-Content -LiteralPath (Join-Path $scriptRoot 'runtime.local.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    if (-not (Test-Path -LiteralPath $cfg.rag_python)) { throw 'Web 服务使用的 Python 路径无效，请检查 runtime.local.json。' }
    $existing = Get-YanjiWebListener $WebPort $serverScript $webDir
    Write-Host '正在启动研迹 Web 和后端服务...' -ForegroundColor Cyan
    & (Join-Path $scriptRoot 'start-yanji.ps1') -ServicesOnly
    $records = @()
    if (Test-Path -LiteralPath $statePath) {
        $state = Get-Content -LiteralPath $statePath -Raw -Encoding UTF8 | ConvertFrom-Json
        $records = @($state.records | Where-Object { Test-YanjiProcessRecord $_ })
    }
    if (-not $existing) {
        $arguments = '"' + $serverScript + '" "' + $webDir + '" ' + $WebPort
        $process = Start-Process -FilePath $cfg.rag_python -ArgumentList $arguments -WorkingDirectory $scriptRoot -WindowStyle Hidden -RedirectStandardOutput (Join-Path $logDir "web-$WebPort.log") -RedirectStandardError (Join-Path $logDir "web-$WebPort-error.log") -PassThru
        $records += New-YanjiProcessRecord -ProcessId $process.Id -Name 'Web launcher'
        Save-YanjiWebState $statePath $records $WebPort
    }
    $deadline = [datetime]::UtcNow.AddSeconds(20)
    $ready = $false
    while ([datetime]::UtcNow -lt $deadline) {
        $existing = Get-YanjiWebListener $WebPort $serverScript $webDir
        if ($existing) {
            try { $response = Invoke-WebRequest -Uri "http://127.0.0.1:$WebPort/" -UseBasicParsing -TimeoutSec 2; $ready = $response.StatusCode -eq 200 } catch { $ready = $false }
            if ($ready) { break }
        }
        Start-Sleep -Milliseconds 300
    }
    if (-not $ready) { throw "Web 服务未就绪，请查看 scripts/logs/web-$WebPort-error.log。" }
    $listenerRecord = New-YanjiProcessRecord -ProcessId $existing.ProcessId -Name 'Web server'
    $records = @($records | Where-Object { $_.process_id -ne $existing.ProcessId }) + @($listenerRecord)
    Save-YanjiWebState $statePath $records $WebPort
    Write-Host "研迹 Web 已就绪：http://127.0.0.1:$WebPort" -ForegroundColor Green
    Write-Host '关闭时双击“关闭研迹Web端.cmd”。'
    if (-not $NoBrowser) { Start-Process "http://127.0.0.1:$WebPort" }
} finally { if ($webLock) { $webLock.Dispose() } }
