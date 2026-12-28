$task = "NOX-Test-Trigger2"
schtasks.exe /Delete /TN $task /F 2>$null | Out-Null
& schtasks.exe /Create /TN $task /TR "powershell.exe -NoProfile -Command exit" /SC ONLOGON /RL HIGHEST /F
"schtasks exit: $LASTEXITCODE"
"EXISTS: $([bool](Get-ScheduledTask -TaskName $task -ErrorAction SilentlyContinue))"
schtasks.exe /Delete /TN $task /F 2>$null | Out-Null
