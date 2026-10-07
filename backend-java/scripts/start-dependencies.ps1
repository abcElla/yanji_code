# Starts MySQL, MinIO, Redis and local Embedding. Java is started in IDEA.
[CmdletBinding()]
param(
    [string]$MySqlServiceName = 'MySQL',
    [string]$MinioHome = 'D:\work\minio',
    [string]$MinioEndpoint = 'http://127.0.0.1:9000',
    [switch]$CheckOnly
)
$ErrorActionPreference = 'Stop'
$backendJavaRoot = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..')).Path
$backendJavaLogDir = Join-Path $backendJavaRoot 'logs'
$backendJavaRuntimeDir = Join-Path $backendJavaRoot 'runtime'
$backendJavaMinioUri = [uri]$MinioEndpoint
if ($backendJavaMinioUri.Scheme -notin @('http', 'https') -or $backendJavaMinioUri.UserInfo) {
    throw 'MinioEndpoint must be an HTTP(S) URL without credentials.'
}
function Test-MinIOHealth {
    try {
        $backendJavaHealth = Invoke-WebRequest -Uri ($MinioEndpoint.TrimEnd('/') + '/minio/health/ready') -UseBasicParsing -TimeoutSec 3
        return $backendJavaHealth.StatusCode -eq 200
    } catch { return $false }
}
$backendJavaMySql = Get-Service -Name $MySqlServiceName -ErrorAction Stop
if ($backendJavaMySql.Status -ne 'Running') {
    if ($CheckOnly) { throw "MySQL service '$MySqlServiceName' is not running." }
    try {
        Start-Service -Name $MySqlServiceName -ErrorAction Stop
        $backendJavaMySql.WaitForStatus([System.ServiceProcess.ServiceControllerStatus]::Running, [timespan]::FromSeconds(30))
    } catch {
        throw "Could not start MySQL service '$MySqlServiceName'. Run this script in an administrator PowerShell if Windows denies access. $($_.Exception.Message)"
    }
}
Write-Host "MySQL service '$MySqlServiceName': running."
if (-not (Test-MinIOHealth)) {
    if ($CheckOnly) { throw "MinIO is not ready at $MinioEndpoint." }
    if ($backendJavaMinioUri.Host -notin @('127.0.0.1', 'localhost', '[::1]', '::1')) {
        throw 'The configured MinIO is remote. Start it on its host; this script only starts local MinIO.'
    }
    if ($backendJavaMinioUri.Scheme -ne 'http') { throw 'Local startup uses HTTP. Start a TLS-configured MinIO separately.' }
    foreach ($backendJavaPort in @($backendJavaMinioUri.Port, 9001)) {
        $backendJavaProbe = New-Object System.Net.Sockets.TcpClient
        try {
            $backendJavaConnection = $backendJavaProbe.ConnectAsync('127.0.0.1', $backendJavaPort)
            if ($backendJavaConnection.Wait(1000) -and $backendJavaProbe.Connected) {
                throw "Port $backendJavaPort is already occupied while MinIO is not ready. Check the existing process before retrying."
            }
        } catch [System.AggregateException] {
            # A refused connection means the port is available.
        } finally { $backendJavaProbe.Dispose() }
    }
    $backendJavaMinioExe = Join-Path $MinioHome 'minio.exe'
    $backendJavaMinioData = Join-Path $MinioHome 'data'
    $backendJavaMinioCredentials = Join-Path $MinioHome 'credentials.json'
    foreach ($backendJavaRequiredPath in @($backendJavaMinioExe, $backendJavaMinioData, $backendJavaMinioCredentials)) {
        if (-not (Test-Path -LiteralPath $backendJavaRequiredPath)) { throw "Existing MinIO installation file/directory missing: $backendJavaRequiredPath" }
    }
    $backendJavaCredentials = Get-Content -LiteralPath $backendJavaMinioCredentials -Raw | ConvertFrom-Json
    if (-not $backendJavaCredentials.access_key -or -not $backendJavaCredentials.secret_key) {
        throw 'Existing MinIO credentials.json does not contain access_key and secret_key.'
    }
    New-Item -ItemType Directory -Path $backendJavaLogDir, $backendJavaRuntimeDir -Force | Out-Null
    $backendJavaPidFile = Join-Path $backendJavaRuntimeDir 'minio.pid'
    if (Test-Path -LiteralPath $backendJavaPidFile) {
        $backendJavaRecordedMinio = Get-Process -Id ([int](Get-Content -LiteralPath $backendJavaPidFile)) -ErrorAction SilentlyContinue
        if ($backendJavaRecordedMinio -and $backendJavaRecordedMinio.Path -eq $backendJavaMinioExe) {
            throw 'The MinIO process launched by this script still exists but is not ready. Inspect logs/minio-error.log instead of launching a duplicate.'
        }
    }
    $backendJavaPreviousUser = $env:MINIO_ROOT_USER
    $backendJavaPreviousPassword = $env:MINIO_ROOT_PASSWORD
    try {
        $env:MINIO_ROOT_USER = $backendJavaCredentials.access_key
        $env:MINIO_ROOT_PASSWORD = $backendJavaCredentials.secret_key
        $backendJavaMinioArguments = @('server', ('"' + $backendJavaMinioData + '"'), '--address', ('127.0.0.1:' + $backendJavaMinioUri.Port), '--console-address', '127.0.0.1:9001')
        $backendJavaMinioProcess = Start-Process -FilePath $backendJavaMinioExe -ArgumentList $backendJavaMinioArguments -WorkingDirectory $MinioHome -WindowStyle Hidden -RedirectStandardOutput (Join-Path $backendJavaLogDir 'minio.log') -RedirectStandardError (Join-Path $backendJavaLogDir 'minio-error.log') -PassThru
        Set-Content -LiteralPath $backendJavaPidFile -Value $backendJavaMinioProcess.Id -Encoding ascii
    } finally {
        $env:MINIO_ROOT_USER = $backendJavaPreviousUser
        $env:MINIO_ROOT_PASSWORD = $backendJavaPreviousPassword
        $backendJavaCredentials = $null
    }
    $backendJavaDeadline = [datetime]::UtcNow.AddSeconds(30)
    while (-not (Test-MinIOHealth)) {
        if ($backendJavaMinioProcess.HasExited) { throw 'MinIO exited during startup. Inspect logs/minio-error.log.' }
        if ([datetime]::UtcNow -gt $backendJavaDeadline) { throw 'MinIO startup timed out. Inspect logs/minio.log and logs/minio-error.log.' }
        Start-Sleep -Milliseconds 500
    }
}
Write-Host "MinIO: ready at $MinioEndpoint (console http://127.0.0.1:9001)."
& (Join-Path $PSScriptRoot 'start-redis.ps1') -CheckOnly:$CheckOnly
& (Join-Path $PSScriptRoot 'start-rag.ps1') -CheckOnly:$CheckOnly
Write-Host 'Dependencies ready (MySQL, MinIO, Redis, Embedding). Start Java in IDEA.'
