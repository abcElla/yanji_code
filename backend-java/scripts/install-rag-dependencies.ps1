param([string]$WorkRoot = 'D:\work', [string]$PythonPath = 'D:\work\conda-envs\yanji-backend\python.exe')
$ErrorActionPreference = 'Stop'
$redisHome = Join-Path $WorkRoot 'redis'
$ragHome = Join-Path $WorkRoot 'yanji-rag'
New-Item -ItemType Directory -Path $redisHome, $ragHome -Force | Out-Null
$redisExe = Join-Path $redisHome 'Redis-8.2.4-Windows-x64-msys2\redis-server.exe'
if (-not (Test-Path -LiteralPath $redisExe)) {
    $release = Invoke-RestMethod 'https://api.github.com/repos/redis-windows/redis-windows/releases/tags/8.2.4'
    $asset = $release.assets | Where-Object name -eq 'Redis-8.2.4-Windows-x64-msys2.zip'
    if (-not $asset) { throw 'Pinned Redis release asset not found.' }
    $archive = Join-Path $redisHome $asset.name
    Invoke-WebRequest -Uri $asset.browser_download_url -OutFile $archive
    if ($asset.digest -and $asset.digest.StartsWith('sha256:')) {
        if ((Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash.ToLowerInvariant() -ne $asset.digest.Substring(7)) { throw 'Redis archive SHA256 mismatch.' }
    }
    Expand-Archive -LiteralPath $archive -DestinationPath $redisHome
}
$python = Join-Path $ragHome '.venv\Scripts\python.exe'
if (-not (Test-Path -LiteralPath $python)) {
    & $PythonPath -m venv (Join-Path $ragHome '.venv')
    if ($LASTEXITCODE -ne 0) { throw 'Could not create isolated Embedding runtime.' }
}
& $python -m pip install --cache-dir (Join-Path $ragHome 'pip-cache') 'fastembed==0.7.4' 'fastapi>=0.115,<1' 'uvicorn>=0.30,<1'
if ($LASTEXITCODE -ne 0) { throw 'Embedding dependencies installation failed.' }
Copy-Item -LiteralPath (Join-Path (Join-Path $PSScriptRoot '..') 'tools\embedding_server.py') -Destination (Join-Path $ragHome 'embedding_server.py')
Write-Host 'Redis and Embedding runtime installed under the work folder. The first Embedding startup downloads the BGE model into yanji-rag/models.'
