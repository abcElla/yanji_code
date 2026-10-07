$ErrorActionPreference = 'Stop'
$taskPidFile = Join-Path $PSScriptRoot 'minio.pid'
if (Test-Path -LiteralPath $taskPidFile) {
    $taskProcess = Get-Process -Id ([int](Get-Content -LiteralPath $taskPidFile)) -ErrorAction SilentlyContinue
    if ($taskProcess) {
        if ($taskProcess.Path -ne (Join-Path $PSScriptRoot 'minio.exe')) { throw 'PID does not belong to this MinIO installation.' }
        Stop-Process -Id $taskProcess.Id
    }
    Remove-Item -LiteralPath $taskPidFile
}
Write-Output 'MinIO stopped.'
