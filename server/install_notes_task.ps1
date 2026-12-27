$ErrorActionPreference = "Stop"

$TaskName = "SuzuHoyolabNotes"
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

# Poll Real-Time Notes every 20 minutes + at logon (~0.3s lightweight JSON poll per game)
$StartAt = (Get-Date).Date.AddMinutes(5)
$RepeatTrigger = New-ScheduledTaskTrigger `
    -Once `
    -At $StartAt `
    -RepetitionInterval (New-TimeSpan -Minutes 20) `
    -RepetitionDuration (New-TimeSpan -Days 3650)

$LogonTrigger = New-ScheduledTaskTrigger -AtLogOn -User $CurrentUser

$Action = New-ScheduledTaskAction `
    -Execute $Pythonw `
    -Argument "-m workers.hoyolab_notes" `
    -WorkingDirectory $ServerDir

$Settings = New-ScheduledTaskSettingsSet `
    -AllowStartIfOnBatteries `
    -DontStopIfGoingOnBatteries `
    -StartWhenAvailable `
    -MultipleInstances IgnoreNew `
    -RestartCount 2 `
    -RestartInterval (New-TimeSpan -Minutes 10) `
    -ExecutionTimeLimit (New-TimeSpan -Minutes 3)

$Principal = New-ScheduledTaskPrincipal `
    -UserId $CurrentUser `
    -LogonType Interactive `
    -RunLevel Limited

Register-ScheduledTask `
    -TaskName $TaskName `
    -Action $Action `
    -Trigger @($RepeatTrigger, $LogonTrigger) `
    -Settings $Settings `
    -Principal $Principal `
    -Description "Suzu HoYoLAB Real-Time Notes stamina & daily progress poller (every 20 minutes)" `
    -Force | Out-Null

$info = Get-ScheduledTaskInfo -TaskName $TaskName
Write-Host "Registered scheduled task '$TaskName' (every 20 minutes + at logon; NextRunTime: $($info.NextRunTime))."

if (Test-Path $PythonExe) {
    Write-Host "Running initial live Real-Time Notes sync..."
    & $PythonExe -m workers.hoyolab_notes --force --verbose
}
