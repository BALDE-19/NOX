# Makes a program with every kind of leftover, plus a look-alike that must survive.
param([string]$Mode = "make")
$pf = "$env:ProgramFiles\NoxTestApp"; $keep = "$env:ProgramFiles\NoxTestApp Extra"
$un = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\NoxTestApp"
$links = @("$env:ProgramData\Microsoft\Windows\Start Menu\Programs\NoxTestApp.lnk", "$env:USERPROFILE\Desktop\NoxTestApp.lnk")
$run = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Run"
$data = @("$env:LOCALAPPDATA\NoxTestApp", "$env:APPDATA\NoxTestApp", "$env:ProgramData\NoxTestApp")
if ($Mode -eq "make") {
    New-Item -ItemType Directory -Path $pf, $keep, "$env:ProgramData\Microsoft\Windows\Start Menu\Programs\NoxTestApp" -Force | Out-Null
    New-Item -ItemType Directory -Path $data -Force | Out-Null
    foreach ($d in @($pf, $keep) + $data) { Set-Content "$d\file.txt" "x" }
    Copy-Item "$env:windir\System32\cmd.exe" "$pf\app.exe"
    Set-Content "$pf\uninstall.cmd" "@echo off`r`ndel `"$pf\file.txt`""
    New-Item $un -Force | Out-Null
    # no InstallLocation on purpose: many programs leave it empty
    New-ItemProperty $un -Name DisplayName -Value "NoxTestApp" -Force | Out-Null
    New-ItemProperty $un -Name UninstallString -Value "`"$pf\uninstall.cmd`"" -Force | Out-Null
    New-ItemProperty $un -Name DisplayIcon -Value "$pf\app.exe,0" -Force | Out-Null
    New-Item "HKCU:\Software\NoxTestApp", "HKLM:\SOFTWARE\NoxTestApp" -Force | Out-Null
    New-Item -Path $run -Force | Out-Null
    New-ItemProperty $run -Name NoxTestApp -Value "`"$pf\app.exe`" /tray" -Force | Out-Null
    $shell = New-Object -ComObject WScript.Shell
    foreach ($l in $links) { $s = $shell.CreateShortcut($l); $s.TargetPath = "$pf\app.exe"; $s.Save() }
    sc.exe create NoxTestSvc binPath= "`"$pf\app.exe`"" start= demand | Out-Null
    Register-ScheduledTask -TaskName NoxTestTask -Action (New-ScheduledTaskAction -Execute "$pf\app.exe") -Force | Out-Null
    New-Item -ItemType Directory "$env:USERPROFILE\NoxDeleteMe\sub" -Force | Out-Null
    Set-Content "$env:USERPROFILE\NoxDeleteMe\sub\big.txt" ("y" * 2MB)
    "made"
} else {
    $left = @($pf, $un, "HKCU:\Software\NoxTestApp", "HKLM:\SOFTWARE\NoxTestApp", "$env:ProgramData\Microsoft\Windows\Start Menu\Programs\NoxTestApp") + $links + $data | Where-Object { Test-Path -LiteralPath $_ }
    if ((Get-ItemProperty $run).PSObject.Properties["NoxTestApp"]) { $left += "startup value" }
    if (Get-CimInstance Win32_Service -Filter "Name='NoxTestSvc'") { $left += "service" }
    if (Get-ScheduledTask -TaskName NoxTestTask -ErrorAction SilentlyContinue) { $left += "task" }
    "LEFT: $(@($left).Count) $($left -join ' | ')"
    "LOOKALIKE KEPT: $(Test-Path -LiteralPath "$keep\file.txt")"
    "STORAGE FOLDER GONE: $(-not (Test-Path -LiteralPath "$env:USERPROFILE\NoxDeleteMe"))"
    "APPDATA KEPT: $(Test-Path -LiteralPath $env:APPDATA)"
}
