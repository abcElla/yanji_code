param(
    [ValidateSet('start', 'status', 'stop')][string]$Action = 'status',
    [string]$PythonPath = ''
)
$ErrorActionPreference = 'Stop'
$backendRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$runtimeDir = Join-Path $backendRoot 'runtime'
$stopFile = Join-Path $runtimeDir 'workers.stop'
$stateFile = Join-Path $runtimeDir 'workers.json'
New-Item -ItemType Directory -Path $runtimeDir -Force | Out-Null

function Show-WorkerState {
    if (Test-Path -LiteralPath $stateFile) {
        $state = Get-Content -LiteralPath $stateFile -Raw -Encoding utf8 | ConvertFrom-Json
        $state | ConvertTo-Json -Depth 5
    } else { Write-Output 'No worker supervisor state yet.' }
}

switch ($Action) {
    'start' {
        if ([string]::IsNullOrWhiteSpace($PythonPath)) {
            $PythonPath = (Get-Command python -ErrorAction Stop).Source
        }
        $PythonPath = (Resolve-Path -LiteralPath $PythonPath).Path
        if (Test-Path -LiteralPath $stopFile) { Remove-Item -LiteralPath $stopFile }
        # Launch hidden; supervisor holds an OS lock to prevent duplicate consumers.
        $process = Start-Process -FilePath $PythonPath -ArgumentList @('-m', 'scripts.supervise_workers', '--workspace', ('"' + $backendRoot + '"')) -WorkingDirectory $backendRoot -WindowStyle Hidden -PassThru
        Start-Sleep -Seconds 4
        if ($process.HasExited -and $process.ExitCode -ne 0) { throw 'Worker supervisor exited; check logs/worker-supervisor.log and configuration.' }
        Show-WorkerState
    }
    'stop' {
        Set-Content -LiteralPath $stopFile -Value 'stop' -Encoding ascii
        # Supervisor terminates only its own child processes; no PID-based killing.
        Start-Sleep -Seconds 4
        Show-WorkerState
    }
    'status' { Show-WorkerState }
}
