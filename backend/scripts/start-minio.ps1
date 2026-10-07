$ErrorActionPreference = 'Stop'
$taskRoot = $PSScriptRoot
$taskExe = Join-Path $taskRoot 'minio.exe'
$taskPidFile = Join-Path $taskRoot 'minio.pid'
if (Test-Path -LiteralPath $taskPidFile) {
    $taskExisting = Get-Process -Id ([int](Get-Content -LiteralPath $taskPidFile)) -ErrorAction SilentlyContinue
    if ($taskExisting -and $taskExisting.Path -eq $taskExe) { Write-Output 'MinIO is already running.'; exit }
}
$taskCredentials = Get-Content -LiteralPath (Join-Path $taskRoot 'credentials.json') -Raw | ConvertFrom-Json
$taskOldUser = $env:MINIO_ROOT_USER
$taskOldPassword = $env:MINIO_ROOT_PASSWORD
try {
    $env:MINIO_ROOT_USER = $taskCredentials.access_key
    $env:MINIO_ROOT_PASSWORD = $taskCredentials.secret_key
    $taskProcess = Start-Process -FilePath $taskExe -ArgumentList @('server', ('"' + (Join-Path $taskRoot 'data') + '"'), '--address', '127.0.0.1:9000', '--console-address', '127.0.0.1:9001') -WorkingDirectory $taskRoot -WindowStyle Hidden -RedirectStandardOutput (Join-Path $taskRoot 'minio.log') -RedirectStandardError (Join-Path $taskRoot 'minio-error.log') -PassThru
    Set-Content -LiteralPath $taskPidFile -Value $taskProcess.Id -Encoding ascii
    Write-Output "MinIO started with PID $($taskProcess.Id); API 127.0.0.1:9000, console 127.0.0.1:9001."
} finally {
    $env:MINIO_ROOT_USER = $taskOldUser
    $env:MINIO_ROOT_PASSWORD = $taskOldPassword
}
