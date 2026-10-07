param(
    [ValidateSet('start','stop','restart','status')][string]$Action='status',
    [string]$PythonPath='D:/work/conda-envs/yanji-backend/python.exe',
    [string]$BindAddress='0.0.0.0',
    [int]$Port=8000
)
$ErrorActionPreference='Stop'
$taskRoot=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$taskRuntime=Join-Path $taskRoot 'runtime'
$taskStateFile=Join-Path $taskRuntime 'api.json'
New-Item -ItemType Directory -Force -Path $taskRuntime | Out-Null
New-Item -ItemType Directory -Force -Path (Join-Path $taskRoot 'logs') | Out-Null

function Get-ManagedApi {
    if (-not (Test-Path -LiteralPath $taskStateFile)) { return $null }
    $taskState=Get-Content -LiteralPath $taskStateFile -Raw | ConvertFrom-Json
    $taskProcess=Get-Process -Id $taskState.pid -ErrorAction SilentlyContinue
    $taskExpectedStart=[datetime]$taskState.started_at
    if ($taskProcess -and $taskProcess.Path -eq $taskState.python -and $taskProcess.StartTime.ToUniversalTime().Ticks -eq $taskExpectedStart.ToUniversalTime().Ticks) { return $taskProcess }
    return $null
}
function Stop-ManagedBackend {
    $taskProcess=Get-ManagedApi
    if ($taskProcess) { Stop-Process -Id $taskProcess.Id }
    if (Test-Path -LiteralPath $taskStateFile) { Remove-Item -LiteralPath $taskStateFile }
    & (Join-Path $PSScriptRoot 'manage_workers.ps1') -Action stop
}
if ($Action -in @('stop','restart')) {
    Stop-ManagedBackend
    if ($Action -eq 'stop') { exit }
}
if ($Action -in @('start','restart')) {
    $taskExisting=Get-ManagedApi
    if (-not $taskExisting) {
        if (Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue) { throw "Port $Port is occupied by an unmanaged service; inspect before starting." }
        $taskPython=(Resolve-Path -LiteralPath $PythonPath).Path
        & (Join-Path $PSScriptRoot 'manage_workers.ps1') -Action start -PythonPath $taskPython
        $taskProcess=Start-Process -FilePath $taskPython -ArgumentList @('-m','uvicorn','app.main:app','--app-dir',('"'+$taskRoot+'"'),'--host',$BindAddress,'--port',$Port) -WorkingDirectory $taskRoot -WindowStyle Hidden -RedirectStandardOutput (Join-Path $taskRoot 'logs/api.log') -RedirectStandardError (Join-Path $taskRoot 'logs/api-error.log') -PassThru
        @{pid=$taskProcess.Id; python=$taskPython; started_at=$taskProcess.StartTime.ToUniversalTime().ToString('o'); workspace=$taskRoot; bind=$BindAddress; port=$Port} | ConvertTo-Json | Set-Content -LiteralPath $taskStateFile -Encoding utf8
        Start-Sleep -Seconds 3
        if ($taskProcess.HasExited) { throw 'API failed to start; inspect logs/api-error.log.' }
    } else {
        & (Join-Path $PSScriptRoot 'manage_workers.ps1') -Action start -PythonPath $PythonPath
    }
}
$taskApi=Get-ManagedApi
Write-Output "Managed API running: $([bool]$taskApi)"
& (Join-Path $PSScriptRoot 'manage_workers.ps1') -Action status
if ($taskApi) {
    $taskState=Get-Content -LiteralPath $taskStateFile -Raw | ConvertFrom-Json
    try { $taskHealth=Invoke-RestMethod "http://127.0.0.1:$($taskState.port)/health/ready" -TimeoutSec 5; $taskHealth | ConvertTo-Json -Depth 6 }
    catch { Write-Output 'Backend readiness is degraded; run python -m scripts.diagnose_background for safe diagnostics.' }
}
