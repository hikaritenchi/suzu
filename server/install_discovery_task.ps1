$ErrorActionPreference = "Stop"

$TaskName = "SuzuEventDiscovery"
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

# Run every 6 hours + at logon; seen-post cache ensures the local LLM only analyzes brand-new posts
$StartAt = (Get-Date).Date.AddMinutes(25)
$RepeatTrigger = New-ScheduledTaskTrigger `
    -Once `
    -At $StartAt `
    -RepetitionInterval (New-TimeSpan -Hours 6) `
    -RepetitionDuration (New-TimeSpan -Days 3650)

$LogonTrigger = New-ScheduledTaskTrigger -AtLogOn -User $CurrentUser

$Action = New-ScheduledTaskAction `
    -Execute $Pythonw `
    -Argument "-m workers.event_discovery" `
    -WorkingDirectory $ServerDir

$Settings = New-ScheduledTaskSettingsSet `
    -AllowStartIfOnBatteries `
    -DontStopIfGoingOnBatteries `
    -StartWhenAvailable `
    -MultipleInstances IgnoreNew `
    -RestartCount 2 `
    -RestartInterval (New-TimeSpan -Minutes 15) `
    -ExecutionTimeLimit (New-TimeSpan -Minutes 15)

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
    -Description "Suzu local LLM event & promo code discovery worker (runs every 6 hours)" `
    -Force | Out-Null

$info = Get-ScheduledTaskInfo -TaskName $TaskName
Write-Host "Registered scheduled task '$TaskName' (every 6 hours + at logon; NextRunTime: $($info.NextRunTime))."

if (Test-Path $PythonExe) {
    Write-Host "Running initial live event discovery pass via local Ollama..."
    & $PythonExe -m workers.event_discovery --verbose
}
