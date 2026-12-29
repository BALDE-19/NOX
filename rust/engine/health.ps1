# -------------------------------------------------------------- exportable health report
# A plain-text snapshot of the PC's state, built from the same data the dashboard and
# "Check my PC" page already read - nothing new is probed here.
function Invoke-NoxHealthReport {
    param($Command)
    $data = Get-NoxDashboardData
    $defender = Get-NoxDefenderState
    $temp = $null
    try { if (Test-NoxSensorFiles) { $temp = Get-NoxTemperatureReadings } } catch { $temp = $null }
    $advice = Get-NoxAdviceData
    $boot = $null
    try { $boot = (Get-CimInstance Win32_OperatingSystem).LastBootUpTime } catch { $boot = $null }
    $appsCount = $null
    try { $appsCount = @(Get-NoxInstalledApps).Count } catch { $appsCount = $null }

    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add((Get-NoxText "NOX health report" "تقرير صحة الجهاز - NOX"))
    $lines.Add((Get-Date -Format "yyyy-MM-dd HH:mm"))
    $lines.Add("$env:COMPUTERNAME / $env:USERNAME")
    $lines.Add("")
    $lines.Add((Get-NoxText "-- Hardware --" "-- العتاد --"))
    $lines.Add("$(Get-NoxText 'Processor' 'المعالج'): $($data.CpuName)  ($($data.CpuCores))")
    if ($data.RamTotal) {
        $lines.Add("$(Get-NoxText 'Memory' 'الرام'): $('{0:N1}' -f ($data.RamTotal / 1GB)) GB $(if ($data.RamType) { "($($data.RamType))" })")
    }
    $lines.Add("$(Get-NoxText 'Graphics card' 'كرت الشاشة'): $($data.GpuName)")
    if ($data.DiskTotal) {
        $freePct = [int](100 * $data.DiskFree / $data.DiskTotal)
        $lines.Add("$(Get-NoxText 'System disk' 'قرص النظام'): $($data.DiskKind)  -  $('{0:N1}' -f ($data.DiskFree / 1GB)) GB $(Get-NoxText 'free' 'فاضي') ($freePct%)")
    }
    $lines.Add("")
    $lines.Add((Get-NoxText "-- Health --" "-- الصحة --"))
    if ($boot) { $lines.Add("$(Get-NoxText 'Windows running since' 'ويندوز شغال من'): $($boot.ToString('yyyy-MM-dd HH:mm'))") }
    $lines.Add("$(Get-NoxText 'Startup programs' 'برامج بدء التشغيل'): $($advice.startup)")
    if ($null -ne $appsCount) { $lines.Add("$(Get-NoxText 'Installed programs' 'البرامج المثبتة'): $appsCount") }
    $lines.Add("$(Get-NoxText 'Windows Defender' 'حماية Defender'): $(
        if (-not $defender.Known) { "-" }
        elseif ($defender.Permanent) { Get-NoxText "off completely" "مطفية تماماً" }
        elseif ($defender.On) { Get-NoxText "on" "شغالة" }
        else { Get-NoxText "off" "مطفية" }
    )")
    if ($temp -and $temp.state -eq "ok" -and ($temp.cpu -or $temp.gpu)) {
        $lines.Add("$(Get-NoxText 'Processor temperature' 'حرارة المعالج'): $(if ($temp.cpu) { "$($temp.cpu) C" } else { "-" })")
        $lines.Add("$(Get-NoxText 'Graphics card temperature' 'حرارة كرت الشاشة'): $(if ($temp.gpu) { "$($temp.gpu) C" } else { "-" })")
    }
    $lines.Add("")
    $lines.Add((Get-NoxText "-- NOX recommends --" "-- توصية NOX --"))
    $lines.Add("$(Get-NoxText 'Suggested profile' 'البروفايل المقترح'): $($advice.profile)")
    foreach ($fact in $advice.facts) { $lines.Add("- $fact") }
    if ($advice.tips.Count) {
        $lines.Add("")
        $lines.Add((Get-NoxText "-- Tips --" "-- نصائح --"))
        foreach ($tip in $advice.tips) { $lines.Add("- $tip") }
    }

    $path = "$($Command.path)"
    if (-not $path) {
        $dialog = New-Object System.Windows.Forms.SaveFileDialog
        $dialog.Filter = "$(Get-NoxText 'Text file' 'ملف نصي') (*.txt)|*.txt"
        $dialog.FileName = "NOX-Report-$(Get-Date -Format 'yyyy-MM-dd').txt"
        if ($dialog.ShowDialog() -ne "OK") { return }
        $path = $dialog.FileName
    }
    ($lines -join "`r`n") | Set-Content -LiteralPath $path -Encoding UTF8
    Add-NoxReport (Get-NoxText "Report saved: $path" "انحفظ التقرير: $path")
}

# -------------------------------------------------------------- driver backup and restore
# Exports every third-party driver (the ones Windows itself doesn't ship) so they survive a
# reformat, and can put them straight back on a freshly installed Windows.
function Get-NoxDriverBackupFolder { Join-Path (Join-Path $env:ProgramData "NOX") "drivers" }

function Invoke-NoxDriverBackup {
    $folder = Get-NoxDriverBackupFolder
    if (Test-Path -LiteralPath $folder) { Remove-Item -LiteralPath $folder -Recurse -Force -ErrorAction SilentlyContinue }
    New-Item -ItemType Directory -Path $folder -Force | Out-Null
    Add-NoxReport (Get-NoxText "Exporting drivers (may take a minute)..." "عم نصدّر التعريفات (ممكن ياخذ دقيقة)...")
    $result = & dism.exe /online /export-driver /destination:"$folder" 2>&1
    $ok = $LASTEXITCODE -eq 0
    if (-not $ok) {
        Add-NoxReport (Get-NoxText "Could not export drivers: $result" "ما قدرنا نصدّر التعريفات: $result")
        Send-NoxDriverBackupStatus
        return
    }
    $count = @(Get-ChildItem -LiteralPath $folder -Filter "*.inf" -Recurse -File -ErrorAction SilentlyContinue).Count
    Add-NoxReport (Get-NoxText "Saved $count driver(s) to $folder. Copy that folder somewhere safe before you reformat." "انحفظ $count تعريف بمجلد $folder. انسخ هاد المجلد لمكان آمن قبل ما تعمل فورمات.")
    Send-NoxDriverBackupStatus
}

function Invoke-NoxDriverRestore {
    param($Command)
    $folder = Get-NoxDriverBackupFolder
    $chosen = "$($Command.path)"
    if (-not $chosen) {
        $dialog = New-Object System.Windows.Forms.FolderBrowserDialog
        $dialog.Description = Get-NoxText "Choose the folder with the saved drivers" "اختار المجلد يلي فيه التعريفات المحفوظة"
        if (Test-Path -LiteralPath $folder) { $dialog.SelectedPath = $folder }
        if ($dialog.ShowDialog() -ne "OK") { return }
        $chosen = $dialog.SelectedPath
    }
    if (-not @(Get-ChildItem -LiteralPath $chosen -Filter "*.inf" -Recurse -File -ErrorAction SilentlyContinue).Count) {
        Add-NoxReport (Get-NoxText "No drivers found in that folder." "ما في تعريفات بهاد المجلد.")
        return
    }
    Add-NoxReport (Get-NoxText "Installing drivers from $chosen (may take a minute)..." "عم نركّب التعريفات من $chosen (ممكن ياخذ دقيقة)...")
    $result = & pnputil.exe /add-driver "$chosen\*.inf" /subdirs /install 2>&1
    if ($LASTEXITCODE -eq 0) { Add-NoxReport (Get-NoxText "Drivers installed." "انركبت التعريفات.") }
    else { Add-NoxReport (Get-NoxText "Some drivers may not have installed: $result" "ممكن بعض التعريفات ما انركبت: $result") }
}

function Send-NoxDriverBackupStatus {
    $folder = Get-NoxDriverBackupFolder
    $count = if (Test-Path -LiteralPath $folder) { @(Get-ChildItem -LiteralPath $folder -Filter "*.inf" -Recurse -File -ErrorAction SilentlyContinue).Count } else { 0 }
    Send-Nox @{ t = "driverbackup"; count = $count; path = $folder }
}

# -------------------------------------------------------------- weekly scheduled cleanup
# Runs NOX.exe itself with --auto-clean, which skips the window entirely (see autorun.rs) and
# just does the same clean as the "Clean now" button, logged to NOX's own log file.
$script:noxAutoCleanTask = "NOX-WeeklyClean"

function Test-NoxAutoClean {
    $null = & schtasks.exe /Query /TN $script:noxAutoCleanTask 2>$null
    $LASTEXITCODE -eq 0
}

function Send-NoxAutoCleanStatus { Send-Nox @{ t = "autoclean"; on = (Test-NoxAutoClean) } }

function Set-NoxAutoClean {
    param([bool]$On)
    if (-not $On) {
        & schtasks.exe /Delete /TN $script:noxAutoCleanTask /F 2>$null | Out-Null
        Add-NoxReport (Get-NoxText "Weekly automatic cleanup turned off." "التنظيف الأسبوعي التلقائي مطفي.")
        Send-NoxAutoCleanStatus
        return
    }
    $exe = [System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
    # No quotes-inside-quotes here: the exe path itself needs quoting (it can contain spaces),
    # same lesson as the Defender restore task - keep the /TR value to a single quoting level.
    $tr = "`"$exe`" --auto-clean"
    & schtasks.exe /Create /TN $script:noxAutoCleanTask /TR $tr /SC WEEKLY /D SUN /ST 03:00 /RL HIGHEST /F | Out-Null
    if ($LASTEXITCODE -ne 0) { Add-NoxReport (Get-NoxText "Could not schedule the weekly cleanup." "ما قدرنا نجدول التنظيف الأسبوعي.") }
    else { Add-NoxReport (Get-NoxText "Weekly automatic cleanup is on (Sundays at 3 AM)." "التنظيف الأسبوعي التلقائي شغال (أيام الأحد الساعة 3 فجرًا).") }
    Send-NoxAutoCleanStatus
}
