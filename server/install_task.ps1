$ErrorActionPreference = "Stop"

$TaskName = "SuzuServer"
$ServerDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$Pythonw = Join-Path $ServerDir ".venv\Scripts\pythonw.exe"
$HostAddr = "127.0.0.1"
$Port = 8787

if (-not (Test-Path $Pythonw)) {
    throw "Missing pythonw.exe at $Pythonw. Create server\.venv and install requirements.txt first."
}

# Stop existing scheduled task if registered
$existingTask = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
if ($existingTask) {
    try {
        Stop-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
    } catch {
        # Ignore if already stopped
    }
}

# Stop any stale process listening on 127.0.0.1:8787 (only if it is Python/uvicorn)
$listeners = Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue
foreach ($conn in $listeners) {
    $proc = Get-Process -Id $conn.OwningProcess -ErrorAction SilentlyContinue
    if ($proc -and $proc.ProcessName -match "^python") {
        Write-Host "Stopping existing Suzu Python process (PID $($proc.Id))..."
        Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue
    } elseif ($proc) {
        throw "Port $Port is already in use by non-Python process '$($proc.ProcessName)' (PID $($proc.Id))."
    }
}

Start-Sleep -Milliseconds 500

$LogConfig = Join-Path $ServerDir "uvicorn_log.json"
$LogsDir = Join-Path $ServerDir "logs"
if (-not (Test-Path $LogsDir)) {
    New-Item -ItemType Directory -Path $LogsDir -Force | Out-Null
}

$Action = New-ScheduledTaskAction `
    -Execute $Pythonw `
    -Argument "-m uvicorn app.main:app --host $HostAddr --port $Port --no-use-colors --no-access-log --log-config `"$LogConfig`"" `
    -WorkingDirectory $ServerDir

$CurrentUser = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name

$Trigger = New-ScheduledTaskTrigger -AtLogOn -User $CurrentUser

$Settings = New-ScheduledTaskSettingsSet `
    -AllowStartIfOnBatteries `
    -DontStopIfGoingOnBatteries `
    -StartWhenAvailable `
    -MultipleInstances IgnoreNew `
    -RestartCount 3 `
    -RestartInterval (New-TimeSpan -Minutes 1) `
    -ExecutionTimeLimit ([TimeSpan]::Zero)

$Principal = New-ScheduledTaskPrincipal `
    -UserId $CurrentUser `
    -LogonType Interactive `
    -RunLevel Limited

Register-ScheduledTask `
    -TaskName $TaskName `
    -Action $Action `
    -Trigger $Trigger `
    -Settings $Settings `
    -Principal $Principal `
    -Description "Suzu FastAPI event & daily reset tracker (127.0.0.1:$Port)" `
    -Force | Out-Null

Start-ScheduledTask -TaskName $TaskName

# Poll local /api/health for up to 15 seconds
$healthy = $false
for ($i = 0; $i -lt 30; $i++) {
    Start-Sleep -Milliseconds 500
    try {
        $resp = Invoke-RestMethod -Uri "http://$HostAddr`:$Port/api/health" -TimeoutSec 2
        if ($resp.ok -eq $true) {
            $healthy = $true
            Write-Host "SuzuServer is running and healthy: $($resp | ConvertTo-Json -Compress)"
            break
        }
    } catch {
        # Still starting up
    }
}

if (-not $healthy) {
    throw "SuzuServer task started but http://$HostAddr`:$Port/api/health did not respond within 15 seconds."
}
