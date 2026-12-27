$ErrorActionPreference = "Stop"

$TaskName = "SuzuHoyolabCheckin"
$ServerDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$Pythonw = Join-Path $ServerDir ".venv\Scripts\pythonw.exe"
$PythonExe = Join-Path $ServerDir ".venv\Scripts\python.exe"

if (-not (Test-Path $Pythonw)) {
    throw "Missing pythonw.exe at $Pythonw. Create server\.venv and install requirements.txt first."
}

$LogsDir = Join-Path $ServerDir "logs"
if (-not (Test-Path $LogsDir)) {
    New-Item -ItemType Directory -Path $LogsDir -Force | Out-Null
}

$CurrentUser = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name

# Run hourly (DST-proof across EST/EDT and resilient to sleep/reboots);
# the worker exits in <10ms if already completed or >3h remain before 00:00 UTC+8.
$HourlyStart = (Get-Date).Date.AddMinutes(12)
$HourlyTrigger = New-ScheduledTaskTrigger `
    -Once `
    -At $HourlyStart `
    -RepetitionInterval (New-TimeSpan -Hours 1) `
    -RepetitionDuration (New-TimeSpan -Days 3650)

$LogonTrigger = New-ScheduledTaskTrigger -AtLogOn -User $CurrentUser

$Action = New-ScheduledTaskAction `
    -Execute $Pythonw `
    -Argument "-m workers.hoyolab_checkin --within-hours 3 --min-after-reset-minutes 30" `
    -WorkingDirectory $ServerDir

$Settings = New-ScheduledTaskSettingsSet `
    -AllowStartIfOnBatteries `
    -DontStopIfGoingOnBatteries `
    -StartWhenAvailable `
    -MultipleInstances IgnoreNew `
    -RestartCount 2 `
    -RestartInterval (New-TimeSpan -Minutes 15) `
    -ExecutionTimeLimit (New-TimeSpan -Minutes 5)

$Principal = New-ScheduledTaskPrincipal `
    -UserId $CurrentUser `
    -LogonType Interactive `
    -RunLevel Limited

Register-ScheduledTask `
    -TaskName $TaskName `
    -Action $Action `
    -Trigger @($HourlyTrigger, $LogonTrigger) `
    -Settings $Settings `
    -Principal $Principal `
    -Description "Suzu HoYoLAB 3h deadline-fallback check-in worker (DST-proof hourly check)" `
    -Force | Out-Null

$info = Get-ScheduledTaskInfo -TaskName $TaskName
Write-Host "Registered scheduled task '$TaskName' (hourly + at logon; NextRunTime: $($info.NextRunTime))."

if (Test-Path $PythonExe) {
    Write-Host "Running one dry check (respecting 30m post-reset and 3h deadline guards)..."
    & $PythonExe -m workers.hoyolab_checkin --verbose
}
