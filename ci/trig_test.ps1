$task = "NOX-Test-Trigger"
Unregister-ScheduledTask -TaskName $task -Confirm:$false -ErrorAction SilentlyContinue
Register-ScheduledTask -TaskName $task -Force -Action (New-ScheduledTaskAction -Execute "powershell.exe" -Argument "-NoProfile -Command exit") -Trigger (New-ScheduledTaskTrigger -AtLogOn) -Settings (New-ScheduledTaskSettingsSet -DeleteExpiredTaskAfter (New-TimeSpan -Minutes 5)) 2>$null | Out-Null
"EXISTS: $([bool](Get-ScheduledTask -TaskName $task -ErrorAction SilentlyContinue))"
Unregister-ScheduledTask -TaskName $task -Confirm:$false -ErrorAction SilentlyContinue
