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

# HoYoLAB resets daily at 00:00 UTC+8; schedule 7 minutes after reset in local time
$ResetLocal = [DateTimeOffset]::Parse("2026-01-01T00:07:00+08:00").LocalDateTime
$RunAt = (Get-Date).Date.Add($ResetLocal.TimeOfDay)

$Action = New-ScheduledTaskAction `
    -Execute $Pythonw `
    -Argument "-m workers.hoyolab_checkin" `
    -WorkingDirectory $ServerDir

$CurrentUser = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name

$DailyTrigger = New-ScheduledTaskTrigger -Daily -At $RunAt
$LogonTrigger = New-ScheduledTaskTrigger -AtLogOn -User $CurrentUser

$Settings = New-ScheduledTaskSettingsSet `
    -AllowStartIfOnBatteries `
    -DontStopIfGoingOnBatteries `
    -StartWhenAvailable `
    -MultipleInstances IgnoreNew `
    -RestartCount 2 `
    -RestartInterval (New-TimeSpan -Minutes 30) `
    -ExecutionTimeLimit (New-TimeSpan -Minutes 5)

$Principal = New-ScheduledTaskPrincipal `
    -UserId $CurrentUser `
    -LogonType Interactive `
    -RunLevel Limited

Register-ScheduledTask `
    -TaskName $TaskName `
    -Action $Action `
    -Trigger @($DailyTrigger, $LogonTrigger) `
    -Settings $Settings `
    -Principal $Principal `
    -Description "Suzu HoYoLAB daily check-in worker (runs shortly after 00:00 UTC+8)" `
    -Force | Out-Null

Write-Host "Registered scheduled task '$TaskName' (daily at $($RunAt.ToString('HH:mm')) local / 00:07 UTC+8 + at logon)."

# Run one immediate check in the foreground so configuration/cookie status is verified right away
if (Test-Path $PythonExe) {
    Write-Host "Running initial HoYoLAB check-in verification..."
    & $PythonExe -m workers.hoyolab_checkin --verbose --force
}
