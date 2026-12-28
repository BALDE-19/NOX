$task = "NOX-Test-Trigger"
Unregister-ScheduledTask -TaskName $task -Confirm:$false -ErrorAction SilentlyContinue
try {
  Register-ScheduledTask -TaskName $task -Force -Action (New-ScheduledTaskAction -Execute "powershell.exe" -Argument "-NoProfile -Command exit") -Trigger (New-ScheduledTaskTrigger -AtLogOn) -Settings (New-ScheduledTaskSettingsSet -DeleteExpiredTaskAfter (New-TimeSpan -Minutes 5)) | Out-Null
  "ok1"
} catch { "fail1: $($_.Exception.Message)" }
try {
  $t = New-ScheduledTaskTrigger -AtLogOn
  $t.EndBoundary = [datetime]::Now.AddMinutes(5).ToString("s")
  $s = New-ScheduledTaskSettingsSet
  $s.DeleteExpiredTaskAfter = "PT0S"
  Register-ScheduledTask -TaskName $task -Force -Action (New-ScheduledTaskAction -Execute "powershell.exe" -Argument "-NoProfile -Command exit") -Trigger $t -Settings $s | Out-Null
  "ok2"
} catch { "fail2: $($_.Exception.Message)" }
Unregister-ScheduledTask -TaskName $task -Confirm:$false -ErrorAction SilentlyContinue
