# Exact Web ownership is shared by start and stop.
. (Join-Path $PSScriptRoot 'process-control.ps1')
function Test-YanjiWebCommand {
    param($Process, [string]$ServerScript, [string]$WebDirectory, [int]$Port)
    if (-not $Process -or -not $Process.CommandLine) { return $false }
    $command = ($Process.CommandLine -replace '\\', '/').ToLowerInvariant()
    $server = ([IO.Path]::GetFullPath($ServerScript) -replace '\\', '/').ToLowerInvariant()
    $directory = ([IO.Path]::GetFullPath($WebDirectory) -replace '\\', '/').ToLowerInvariant()
    return $command.Contains('"' + $server + '"') -and $command.Contains('"' + $directory + '"') -and $command -match ('\s' + $Port + '\s*$')
}
function Get-YanjiWebListener {
    param([int]$Port, [string]$ServerScript, [string]$WebDirectory)
    $listeners = @(Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue)
    $ownerIds = @($listeners | Select-Object -ExpandProperty OwningProcess -Unique)
    if ($ownerIds.Count -eq 0) { return $null }
    if ($ownerIds.Count -ne 1) { throw "Port $Port has multiple owners; no process was changed." }
    $process = Get-CimInstance Win32_Process -Filter ('ProcessId=' + $ownerIds[0])
    if (-not (Test-YanjiWebCommand $process $ServerScript $WebDirectory $Port)) { throw "Port $Port belongs to another program; it will not be reused or stopped." }
    return $process
}
function Save-YanjiWebState {
    param([string]$Path, [array]$Records, [int]$Port)
    [pscustomobject]@{ port=$Port; records=@($Records) } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $Path -Encoding UTF8
}
