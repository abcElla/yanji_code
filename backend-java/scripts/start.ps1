param(
    [string]$Profiles = '',
    [int]$Port = 8000,
    [switch]$Build
)
$ErrorActionPreference = 'Stop'
$backendJavaRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
Push-Location -LiteralPath $backendJavaRoot
try {
    $backendJavaRepo = Join-Path $backendJavaRoot '.m2'
    if ($Build -or -not (Test-Path -LiteralPath 'target/backend-java-1.0.0.jar')) {
        & mvn "-Dmaven.repo.local=$backendJavaRepo" clean verify
        if ($LASTEXITCODE -ne 0) { throw 'Java build or verification failed.' }
    }
    $backendJavaArgs = @('-jar', 'target/backend-java-1.0.0.jar', "--server.port=$Port")
    if ($Profiles) { $backendJavaArgs += "--spring.profiles.active=$Profiles" }
    & java @backendJavaArgs
    if ($LASTEXITCODE -ne 0) { throw 'Java backend exited with an error.' }
} finally {
    Pop-Location
}
