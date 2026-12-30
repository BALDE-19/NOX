# NOX headless engine: runs the NOX functions for the Rust app. One command per stdin line (base64 JSON).

# ---------------------------------------------------------------- protocol
function Send-Nox {
    param([hashtable]$Message)
    [Console]::Out.WriteLine([string][char]30 + (ConvertTo-Json -InputObject $Message -Compress -Depth 8))
    [Console]::Out.Flush()
}
function Read-Nox {
    $line = [Console]::In.ReadLine()
    if ($null -eq $line) { exit }
    [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($line.Trim())) | ConvertFrom-Json
}

# ---------------------------------------------------------------- replacements for the window-bound helpers
function Write-WinUtilLog {
    param([string]$Message, [string]$Level = "INFO", [string]$Component = "NOX", $Detail)
    if ($Level -eq "DEBUG") { return }
    if ($Level -eq "ERROR") { $script:jobErrors++ }
    try { Add-Content -LiteralPath $script:logFile -Value "$(Get-Date -Format s) [$Level] [$Component] $Message" -Encoding UTF8 } catch { $null = $_ }
    if ($Level -ne "INFO") { Send-Nox @{ t = "log"; line = "$Level $Component - $Message" } }
}
function Add-NoxReport {
    param([string]$Text)
    Write-WinUtilLog -Component "NOX" -Message $Text
    Send-Nox @{ t = "log"; line = $Text }
}
function Step-WinUtilJob {
    param([string]$Status, [int]$Percent = -1, [string]$State, [string]$Overlay, [switch]$Hide)
    if ($Hide) { return }
    Send-Nox @{ t = "progress"; status = $Status; percent = $Percent }
}
function Set-WinUtilTaskbarItem { }
function Measure-WinUtilStep {
    param($Scope, $Name, [scriptblock]$ScriptBlock)
    & $ScriptBlock
}
function Show-WinUtilMessage {
    param($Message, $Title = "NOX", $Button = "OK", $Icon)
    if ("$Button" -like "YesNo*") {
        Send-Nox @{ t = "ask"; title = "$Title"; message = "$Message" }
        $reply = Read-Nox
        if ($reply.answer -eq "Yes") { return "Yes" }
        return "No"
    }
    Send-Nox @{ t = "msg"; title = "$Title"; message = "$Message" }
}
function Invoke-WPFUIThread {
    param([scriptblock]$ScriptBlock, [hashtable]$Parameters = @{}, [switch]$Async, [int]$TimeoutSeconds)
    & $ScriptBlock @Parameters
}
function Start-WinUtilJob {
    param([string]$Name, [scriptblock]$ScriptBlock, [hashtable]$Parameters = @{}, [string]$Description, [switch]$DisableAppList, [switch]$QueueIfBusy, [switch]$FromQueue)
    Send-Nox @{ t = "progress"; status = $(if ($Description) { $Description } else { $Name }); percent = -1 }
    try {
        & $ScriptBlock @Parameters
    } catch {
        $script:jobErrors++
        Send-Nox @{ t = "log"; line = "ERROR $Name - $($_.Exception.Message)" }
    }
}
function Invoke-WPFRunspace {
    param($ScriptBlock, $ArgumentList, $ParameterList)
    $named = @{}
    foreach ($pair in $ParameterList) { $named[$pair[0]] = $pair[1] }
    & $ScriptBlock $ArgumentList @named
}
function Invoke-WinUtilWhenIdle { param([scriptblock]$Callback, $Argument, [int]$DelayMilliseconds) }
function Reset-WPFCheckBoxes { param([switch]$doToggles, $checkboxfilterpattern) }

# ---------------------------------------------------------------- Win11 Creator controls
function New-NoxControl {
    param([string]$Text = "")
    $items = New-Object System.Collections.ArrayList
    $control = [pscustomobject]@{ Text = $Text; Content = ""; Tag = ""; Visibility = "Collapsed"; IsEnabled = $true; IsChecked = $false; IsSelected = $false; SelectedIndex = 0; Items = $items }
    $control | Add-Member -MemberType ScriptProperty -Name SelectedItem -Value { if ($this.SelectedIndex -ge 0 -and $this.SelectedIndex -lt $this.Items.Count) { $this.Items[$this.SelectedIndex] } }
    $control
}
function Write-WinUtilISOLog {
    param([Parameter(Mandatory)][string]$Message, [string]$Level = "INFO", [switch]$SkipSessionLog)
    Send-Nox @{ t = "log"; line = $Message }
}
function Send-NoxIso {
    Send-Nox @{ t = "iso"
        path = "$($sync['WPFWin11ISOPath'].Text)"
        info = "$($sync['WPFWin11ISOFileInfo'].Text)"
        editions = @($sync['WPFWin11ISOEditionComboBox'].Items | ForEach-Object { "$_" })
        edition = $sync['WPFWin11ISOEditionComboBox'].SelectedIndex
        usb = @($sync['WPFWin11ISOUSBDriveComboBox'].Items | ForEach-Object { "$_" })
        verified = [bool]$sync["Win11ISOImagePath"]
        ready = [bool]($sync["Win11ISOContentsDir"] -and (Test-Path -LiteralPath $sync["Win11ISOContentsDir"]))
    }
}
function Set-WinUtilISOStep {
    param([string]$Step, [string]$Label, [switch]$Reverse)
    if ($Label) { Send-Nox @{ t = "progress"; status = $Label; percent = -1 } }
}

# ---------------------------------------------------------------- pictures
$script:iconCache = @{}
function Get-NoxIconData {
    param([string]$Path)
    $key = "$Path"
    if ($script:iconCache.ContainsKey($key)) { return $script:iconCache[$key] }
    $data = ""
    try {
        $icon = $null
        if ($Path) { $icon = [System.Drawing.Icon]::ExtractAssociatedIcon($Path) }
        if (-not $icon) { $icon = [System.Drawing.SystemIcons]::Application }
        $bitmap = $icon.ToBitmap()
        $stream = New-Object System.IO.MemoryStream
        $bitmap.Save($stream, [System.Drawing.Imaging.ImageFormat]::Png)
        $data = "data:image/png;base64," + [Convert]::ToBase64String($stream.ToArray())
        $stream.Dispose(); $bitmap.Dispose()
    } catch { $data = "" }
    $script:iconCache[$key] = $data
    return $data
}
function Get-NoxAppxData {
    param([string]$PackageId)
    try {
        $package = Get-AppxPackage -Name $PackageId -ErrorAction Stop | Select-Object -First 1
        if (-not $package) { return "" }
        [xml]$manifest = Get-Content -LiteralPath (Join-Path $package.InstallLocation "AppxManifest.xml") -Raw
        $logo = Join-Path $package.InstallLocation ([string]$manifest.Package.Properties.Logo)
        $pattern = "{0}*{1}" -f [IO.Path]::GetFileNameWithoutExtension($logo), [IO.Path]::GetExtension($logo)
        $file = Get-ChildItem -LiteralPath (Split-Path -Parent $logo) -Filter $pattern -File -ErrorAction Stop | Sort-Object Length -Descending | Select-Object -First 1
        if (-not $file) { return "" }
        return "data:image/png;base64," + [Convert]::ToBase64String([IO.File]::ReadAllBytes($file.FullName))
    } catch { return "" }
}

# ---------------------------------------------------------------- helpers
function Assert-NoxKeys {
    # Only names that exist in the built-in configuration are ever acted on
    param([string[]]$Ids, $Config)
    foreach ($id in $Ids) { if ($Config.PSObject.Properties[$id]) { $id } }
}
function Invoke-NoxSecurity {
    param([string]$Mode)
    if (-not (Get-Command Start-MpScan -ErrorAction SilentlyContinue)) { throw (Get-NoxText "Microsoft Defender is not available." "Microsoft Defender غير متوفر على الجهاز.") }
    Add-NoxReport (Get-NoxText "Updating protection definitions..." "تحديث قاعدة الحماية...")
    try { Update-MpSignature -ErrorAction Stop } catch { Add-NoxReport "$($_.Exception.Message)" }
    if ($Mode -eq "offline") {
        if ((Show-WinUtilMessage -Button "YesNo" -Message (Get-NoxText "The PC restarts now and scans before Windows loads. Save your work. Continue?" "الجهاز رح يعمل إعادة تشغيل هلأ ويفحص قبل ويندوز. احفظ شغلك. نكمل؟")) -eq "Yes") { Start-MpWDOScan }
        return
    }
    Add-NoxReport (Get-NoxText "Scanning, this can take a long time..." "الفحص شغال، ممكن ياخذ وقت طويل...")
    Start-MpScan -ScanType $(if ($Mode -eq "full") { "FullScan" } else { "QuickScan" }) -ErrorAction Stop
    $active = @(Get-MpThreat -ErrorAction SilentlyContinue | Where-Object { $_.IsActive })
    if ($active.Count -gt 0) {
        foreach ($threat in $active) { Add-NoxReport "  - $($threat.ThreatName)" }
        Remove-MpThreat -ErrorAction Stop
        Add-NoxReport (Get-NoxText "Defender was asked to remove $($active.Count) threat(s). Scan again to confirm." "طلبنا من Defender يحذف $($active.Count) تهديد. افحص كمان مرة للتأكد.")
    } else {
        Add-NoxReport (Get-NoxText "Defender reports no active threats." "Defender ما لقى تهديدات نشطة.")
    }
}

# ---------------------------------------------------------------- commands
$script:noxDefenderPolicy = "HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender"
$script:noxDefenderTasks = @(
    "\Microsoft\Windows\Windows Defender\Windows Defender Cache Maintenance"
    "\Microsoft\Windows\Windows Defender\Windows Defender Cleanup"
    "\Microsoft\Windows\Windows Defender\Windows Defender Scheduled Scan"
    "\Microsoft\Windows\Windows Defender\Windows Defender Verification"
)

function Test-NoxDefenderPermanent {
    $key = Get-ItemProperty -LiteralPath $script:noxDefenderPolicy -ErrorAction SilentlyContinue
    [bool]($key -and $key.DisableAntiSpyware -eq 1)
}

function Get-NoxDefenderState {
    try {
        $status = Get-MpComputerStatus -ErrorAction Stop
        [pscustomobject]@{ Known = $true; On = [bool]$status.RealTimeProtectionEnabled; Tamper = [bool]$status.IsTamperProtected; Permanent = (Test-NoxDefenderPermanent) }
    } catch { [pscustomobject]@{ Known = $false; On = $false; Tamper = $false; Permanent = $false } }
}

function Send-NoxDefender {
    $state = Get-NoxDefenderState
    Send-Nox @{ t = "defender"; known = $state.Known; on = $state.On; tamper = $state.Tamper; permanent = $state.Permanent }
}

# What a tool such as Defender Control does on top of Set-MpPreference: a Group Policy value that
# tells Windows Defender to stay off across restarts, and the maintenance tasks turned off so they
# do not start it back up. None of this works, by Microsoft's own design, while Tamper Protection
# is on - this still only changes what Tamper Protection already allows to be changed.
function Set-NoxDefenderPermanent {
    param([bool]$Off)
    if ($Off) {
        New-Item -Path $script:noxDefenderPolicy -Force | Out-Null
        New-ItemProperty -Path $script:noxDefenderPolicy -Name DisableAntiSpyware -PropertyType DWord -Value 1 -Force | Out-Null
        New-ItemProperty -Path $script:noxDefenderPolicy -Name DisableAntiVirus -PropertyType DWord -Value 1 -Force | Out-Null
        foreach ($task in $script:noxDefenderTasks) { & schtasks.exe /Change /TN $task /Disable 2>$null | Out-Null }
    } else {
        Remove-ItemProperty -LiteralPath $script:noxDefenderPolicy -Name DisableAntiSpyware -ErrorAction SilentlyContinue
        Remove-ItemProperty -LiteralPath $script:noxDefenderPolicy -Name DisableAntiVirus -ErrorAction SilentlyContinue
        foreach ($task in $script:noxDefenderTasks) { & schtasks.exe /Change /TN $task /Enable 2>$null | Out-Null }
    }
}

# Turning protection off is something a lot of programs misuse. NOX only ever turns it back on
# for the user, or turns it off for exactly one restart so a stuck install or scan can finish,
# and it always restores it. Tamper Protection, when it is on, blocks this on purpose; Microsoft
# designed it so that no program (this one included) can silently defeat it, so NOX cannot turn
# it off and says so instead of trying to find a way around a user-safety feature.
function Set-NoxDefenderState {
    param([bool]$On, [switch]$OneRestart, [switch]$Permanent)
    $state = Get-NoxDefenderState
    if (-not $state.Known) { throw (Get-NoxText "Microsoft Defender is not available." "Microsoft Defender غير متوفر على الجهاز.") }
    if (-not $On -and $state.Tamper) {
        Add-NoxReport (Get-NoxText "Tamper Protection is on, so this cannot be switched off here. Turn off Tamper Protection first in Windows Security > Virus & threat protection > Manage settings, if you really need to." "Tamper Protection شغالة، فما فيني أطفيها من هون. لازم تطفيها إنت أول من Windows Security > الحماية من الفيروسات > إدارة الإعدادات، إذا بدك هيك فعلاً.")
        Send-NoxDefender
        return
    }
    if (-not $On) {
        $ask = if ($Permanent) { Get-NoxText "Turn Defender off completely, the way Defender Control does? It stays off across restarts too, until you turn it back on from this same page. Your PC stays exposed the whole time." "نطفي Defender تماماً، متل أداة Defender Control؟ بتضل مطفية حتى بعد إعادة التشغيل، لحد ما ترجعها من هاي الصفحة. جهازك بيضل مكشوف طول هالوقت." }
               elseif ($OneRestart) { Get-NoxText "Turn protection off until the next restart, for one program that needs it? NOX turns it back on by itself after." "نطفي الحماية لحد أول إعادة تشغيل، لبرنامج واحد محتاج هيك؟ NOX بيرجعها شغالة لحاله بعدها." }
               else { Get-NoxText "Turn off real-time protection? Your PC stays exposed until you turn it back on." "نطفي الحماية الفورية؟ جهازك بيضل مكشوف لحد ما ترجعها." }
        if ((Show-WinUtilMessage -Button "YesNo" -Message $ask) -ne "Yes") { Send-NoxDefender; return }
    }
    try { Set-MpPreference -DisableRealtimeMonitoring (-not $On) -ErrorAction Stop }
    catch { Add-NoxReport "$($_.Exception.Message)"; Send-NoxDefender; return }
    # going back to "on" or to a lighter kind of "off" always clears a previous permanent disable
    if ($state.Permanent -and ($On -or -not $Permanent)) { Set-NoxDefenderPermanent -Off:$false }
    if (-not $On -and $Permanent) {
        Set-NoxDefenderPermanent -Off:$true
        Add-NoxReport (Get-NoxText "Defender is off, including after a restart. Come back here to turn it on again." "Defender مطفية، حتى بعد إعادة التشغيل. ارجع لهون لما تحب ترجعها.")
    } elseif (-not $On -and $OneRestart) {
        # schtasks.exe is used instead of the ScheduledTasks module: Register-ScheduledTask with an
        # -AtLogOn trigger can write a task XML that Task Scheduler itself then rejects as invalid
        # (seen on some Windows builds), while schtasks.exe's own XML is always accepted.
        $task = "NOX-RestoreDefender"
        # No quotes around the -Command text: schtasks.exe's own argument parser mangles a /TR value
        # that has quotes nested inside quotes (it sees -DisableRealtimeMonitoring as its own option
        # instead of part of the command). powershell.exe's -Command joins the remaining words into one
        # script itself, so this works without needing inner quoting at all.
        $command = "-NoProfile -WindowStyle Hidden -Command Set-MpPreference -DisableRealtimeMonitoring `$false"
        & schtasks.exe /Create /TN $task /TR "powershell.exe $command" /SC ONLOGON /RL HIGHEST /F | Out-Null
        if ($LASTEXITCODE -ne 0) { Add-NoxReport (Get-NoxText "Could not schedule turning it back on automatically. Turn it on yourself from this page after you restart." "ما قدرنا نجدول رجوعها تلقائياً. رجّعها إنت من هاي الصفحة بعد ما تعيد التشغيل.") }
        else { Add-NoxReport (Get-NoxText "Off until the next restart. It turns back on by itself." "مطفية لحد أول إعادة تشغيل. رح ترجع تشتغل لحالها.") }
    } else {
        Add-NoxReport $(if ($On) { Get-NoxText "Real-time protection is on." "الحماية الفورية شغالة." } else { Get-NoxText "Real-time protection is off." "الحماية الفورية مطفية." })
    }
    Send-NoxDefender
}

function Invoke-NoxCommand {
    param($c)
    $sync.lang = if ($c.lang -eq "en") { "en" } else { "ar" }
    $sync.preferences.packagemanager = if ($c.manager -eq "Choco") { "Choco" } else { "Winget" }
    $sync.ChocoRadioButton = [pscustomobject]@{ IsChecked = ($c.manager -eq "Choco") }
    switch ($c.cmd) {
        "shortcut" {
            # one desktop icon, made the first time only, so deleting it is respected
            $marker = Join-Path $sync.winutildir "shortcut.v3"
            if ((Test-Path -LiteralPath $marker) -or -not (Test-Path -LiteralPath $c.path)) { return }
            $link = (New-Object -ComObject WScript.Shell).CreateShortcut((Join-Path ([Environment]::GetFolderPath("Desktop")) "NOX.lnk"))
            $link.TargetPath = $c.path
            $link.IconLocation = "$($c.path),0"
            $link.Save()
            Set-Content -LiteralPath $marker -Value "1"
        }
        "static" {
            $data = Get-NoxDashboardData
            $data.Remove("Stamp")
            $data.User = $env:USERNAME
            $data.Computer = $env:COMPUTERNAME
            $defender = $null
            try { $defender = [bool](Get-MpComputerStatus -ErrorAction Stop).RealTimeProtectionEnabled } catch { $defender = $null }
            Send-Nox @{ t = "static"; data = $data; defender = $defender }
        }
        "clean" {
            $ids = @($c.ids | Where-Object { (Get-NoxCleanList).Keys -contains $_ })
            if (-not $c.measure -and @($ids | Where-Object { $_ -in "Bin", "WindowsOld" })) {
                if ((Show-WinUtilMessage -Button "YesNo" -Message (Get-NoxText "Recycle Bin and Windows.old are deleted for good. Continue?" "سلة المحذوفات و Windows.old حذفهم نهائي. بدك تكمل؟")) -ne "Yes") { return }
            }
            if ($ids) { Invoke-NoxClean -Ids $ids -MeasureOnly:([bool]$c.measure) }
            if ($ids -and -not $c.measure) { try { Add-NoxScoreHistory -Score (Get-NoxScore).score | Out-Null } catch {} }
        }
        "full" {
            if ((Show-WinUtilMessage -Button "YesNo" -Message (Get-NoxText "Full care: restore point, safe cleanup, then Windows repair. It can take a long time. Start?" "صيانة شاملة: نقطة استعادة، تنظيف آمن، ثم فحص وإصلاح ويندوز. ممكن تاخذ وقت طويل. نبدأ؟")) -ne "Yes") { return }
            New-NoxRestorePoint
            Invoke-NoxClean -Ids "Temp", "Update", "Reports", "Thumbs", "Shader"
            Invoke-WPFSystemRepair
            Add-NoxReport (Get-NoxText "Care finished. Restart your PC." "انتهت الصيانة. أعد تشغيل الجهاز.")
        }
        "repair" { Invoke-WPFSystemRepair; Add-NoxReport (Get-NoxText "Windows check and repair finished." "انتهى فحص وإصلاح ويندوز.") }
        "runtimes" { Install-NoxRuntimes }
        "network" { Invoke-WPFFixesNetwork }
        "updatefix" { Invoke-WPFFixesUpdate }
        "restorepoint" { New-NoxRestorePoint }
        "reset" {
            if ((Show-WinUtilMessage -Button "YesNo" -Message (Get-NoxText "This is the official Windows reset. Programs are removed; you can keep your files. Back up first. Open it?" "هاي إعادة ضبط ويندوز الرسمية. بتنحذف البرامج، وبتقدر تختار تحتفظ بملفاتك. خذ نسخة احتياطية أول. نفتحها؟")) -eq "Yes") { Start-Process "systemreset.exe" -ArgumentList "-factoryreset" }
        }
        "report" { Get-NoxReport }
        "envreport" { Invoke-WPFExportEnvironmentReport }
        "isodownload" { Start-Process "https://www.microsoft.com/software-download/windows11" }
        "security" { Invoke-NoxSecurity -Mode $c.mode }
        "drivers" { if (Enable-NoxUpdateService) { Invoke-NoxDrivers -Install:([bool]$c.install) } }
        "game" { if ($c.on) { Enable-NoxGameMode } else { Disable-NoxGameMode } }
        "game.status" { Send-Nox @{ t = "game"; on = [bool](Test-Path -LiteralPath (Get-NoxBackupPath)) } }
        "overlay.toggle" { Set-NoxOverlayHide -Off:([bool]$c.off); Send-NoxOverlayStatus }
        "overlay.status" { Send-NoxOverlayStatus }
        "scale.toggle" { if ($c.on) { Set-NoxDisplayScale100 } else { Restore-NoxDisplayScale }; Send-NoxScaleStatus }
        "scale.status" { Send-NoxScaleStatus }
        "startup.list" {
            $rows = @(Get-NoxStartupItems | ForEach-Object { @{ id = "$($_.Approved)|$($_.Name)"; name = $_.Name; on = [bool]$_.Enabled; icon = (Get-NoxIconData (Get-NoxCommandPath $_.Command)) } })
            Send-Nox @{ t = "startup"; rows = $rows }
        }
        "startup.set" {
            $item = Get-NoxStartupItems | Where-Object { "$($_.Approved)|$($_.Name)" -eq $c.id } | Select-Object -First 1
            if ($item) { Set-NoxStartupItem -Item $item -Enabled ([bool]$c.on) }
        }
        "game.library" { Send-NoxLibrary }
        "game.add" { Add-NoxGame "$($c.path)" }
        "game.forget" { Save-NoxOwnGames @(Get-NoxOwnGames | Where-Object { "own:$($_.path)" -ne $c.id }); Send-NoxLibrary }
        "game.play" { Start-NoxGame "$($c.id)" }
        "game.close" { Close-NoxApps @($c.ids) }
        "game.open" { if ($script:noxGames["$($c.id)"]) { Show-NoxInFolder $script:noxGames["$($c.id)"].exe } }
        "proc.act" { Invoke-NoxProcessAction $c }
        "startup.remove" { Remove-NoxStartup "$($c.id)" }
        "startup.open" { $entry = Get-NoxStartupItems | Where-Object { "$($_.Approved)|$($_.Name)" -eq $c.id } | Select-Object -First 1; if ($entry) { Show-NoxInFolder (Get-NoxCommandPath $entry.Command) } }
        "apps.open" { $entry = Get-NoxInstalledApps | Where-Object { $_.PSPath -eq $c.id } | Select-Object -First 1; if ($entry) { $where = Get-NoxFullPath "$($entry.InstallLocation)"; if (-not $where) { $where = Get-NoxAppIconPath $entry }; Show-NoxInFolder $where } }
        "temps.read" { Send-NoxTemperatures }
        "temps.enable" { Enable-NoxSensors }
        "defender.status" { Send-NoxDefender }
        "defender.toggle" { Set-NoxDefenderState -On ([bool]$c.on) -OneRestart:([bool]$c.restart) -Permanent:([bool]$c.permanent) }
        "tasks.list" {
            $rows = @(Get-Process | Sort-Object WorkingSet64 -Descending | ForEach-Object { @{ id = $_.Id; name = $_.ProcessName; mb = [int]($_.WorkingSet64 / 1MB); protected = (Test-NoxProtectedProcess -Name $_.ProcessName -Id $_.Id); icon = (Get-NoxIconData $_.Path) } })
            Send-Nox @{ t = "tasks"; rows = $rows }
        }
        "tasks.kill" {
            $chosen = @(Get-Process -Id ([int[]]$c.ids) -ErrorAction SilentlyContinue | Where-Object { -not (Test-NoxProtectedProcess -Name $_.ProcessName -Id $_.Id) })
            if ($chosen.Count -eq 0) { return }
            $names = ($chosen | ForEach-Object { $_.ProcessName } | Select-Object -Unique) -join ", "
            if ((Show-WinUtilMessage -Button "YesNo" -Message "$(Get-NoxText 'End these programs? Unsaved work is lost.' 'إنهاء هاي البرامج؟ الشغل غير المحفوظ بيضيع.')`n$names") -ne "Yes") { return }
            foreach ($process in $chosen) { try { Stop-Process -InputObject $process -Force -ErrorAction Stop } catch { Add-NoxReport "$($process.ProcessName): $($_.Exception.Message)" } }
        }
        "apps.list" {
            $rows = @(Get-NoxInstalledApps | ForEach-Object { @{ id = $_.PSPath; name = $_.DisplayName; version = "$($_.DisplayVersion)"; mb = [int]($_.EstimatedSize / 1KB); icon = (Get-NoxIconData (Get-NoxAppIconPath $_)) } })
            Send-Nox @{ t = "apps"; rows = $rows }
        }
        "apps.uninstall" { Invoke-NoxDeepUninstall $c }
        "apps.purge" { Invoke-NoxPurge $c }
        "space.scan" {
            $result = Get-NoxLargeItems
            $rows = @(
                foreach ($folder in $result.Folders) { @{ name = "$($folder.Key)"; gb = [math]::Round($folder.Value / 1GB, 2); path = (Join-Path $env:USERPROFILE $folder.Key); folder = $true } }
                foreach ($file in $result.Files) { @{ name = $file.FullName; gb = [math]::Round($file.Length / 1GB, 2); path = $file.FullName; folder = $false } }
            )
            Send-Nox @{ t = "space"; rows = $rows }
        }
        "files.list" { Invoke-NoxFileList $c }
        "files.delete" { Invoke-NoxFileDelete $c }
        "profile.apply" { Invoke-NoxProfileApply "$($c.name)" }
        "profile.undo" { Invoke-NoxProfileUndo }
        "profile.status" { Send-NoxProfile }
        "profile.scan" { Invoke-NoxAdvice }
        "report.health" { Invoke-NoxHealthReport $c }
        "drivers.backup" { Invoke-NoxDriverBackup }
        "drivers.restore" { Invoke-NoxDriverRestore $c }
        "drivers.status" { Send-NoxDriverBackupStatus }
        "duplicates.scan" { Invoke-NoxDuplicateScan }
        "duplicates.delete" { Invoke-NoxDuplicateDelete $c }
        "autoclean.status" { Send-NoxAutoCleanStatus }
        "autoclean.toggle" { Set-NoxAutoClean -On:([bool]$c.on) }
        "score.get" { Send-NoxScore }
        "battery.report" { Invoke-NoxBatteryReport }
        "privacy.clean" { Invoke-NoxPrivacyClean }
        "focus.start" { Invoke-NoxFocusStart $c }
        "focus.stop" { Invoke-NoxFocusStop }
        "clean.compare" { Invoke-NoxCleanCompare $c }
        "drives.list" { Send-NoxRemovableDrives }
        "drives.scan" { Invoke-NoxDriveScan $c }
        "space.open" { if (Test-Path -LiteralPath $c.path) { Start-Process -FilePath "explorer.exe" -ArgumentList "/select,`"$($c.path)`"" } }
        "tweaks.state" {
            $toggles = @{}
            $combos = @{}
            foreach ($prop in $sync.configs.tweaks.PSObject.Properties) {
                try {
                    if ($prop.Value.Type -eq "Toggle") { $toggles[$prop.Name] = [bool](Get-WinUtilToggleStatus $prop.Name -BypassCache) }
                    elseif ($prop.Value.Type -eq "Combobox" -and $prop.Value.registry) { $combos[$prop.Name] = "$(Get-WinUtilRegistryComboState -Registry $prop.Value.registry)" }
                } catch { $null = $_ }
            }
            Send-Nox @{ t = "tweaks"; toggles = $toggles; combos = $combos }
        }
        "tweaks.detect" { Send-Nox @{ t = "selected"; group = "tweaks"; ids = @(Invoke-WinUtilCurrentSystem -CheckBox "tweaks") } }
        "tweaks.apply" {
            $sync.selectedTweaks = @(Assert-NoxKeys $c.ids $sync.configs.tweaks)
            $sync.WPFchangedns = [pscustomobject]@{ text = $(if ($c.dns) { "$($c.dns)" } else { "Default" }) }
            Invoke-WPFtweaksbutton
        }
        "tweaks.undo" { $sync.selectedTweaks = @(Assert-NoxKeys $c.ids $sync.configs.tweaks); Invoke-WPFundoall }
        "toggle" { foreach ($id in (Assert-NoxKeys @($c.id) $sync.configs.tweaks)) { Invoke-WinUtilTweaks $id -undo (-not [bool]$c.on) } }
        "combo" {
            foreach ($id in (Assert-NoxKeys @($c.id) $sync.configs.tweaks)) { Set-WinUtilRegistryComboState -Registry $sync.configs.tweaks.$id.registry -State $c.state }
        }
        "ultimate" { Invoke-WPFUltimatePerformance -Enable:([bool]$c.on) }
        "oosu" { Invoke-WPFOOSU }
        "features.install" { $sync.selectedFeatures = @(Assert-NoxKeys $c.ids $sync.configs.feature); Invoke-WPFFeatureInstall }
        "feature" {
            foreach ($id in (Assert-NoxKeys @($c.id) $sync.configs.feature)) {
                $entry = $sync.configs.feature.$id
                if ($entry.function) { & $entry.function }
                elseif ($entry.InvokeScript) { foreach ($script in $entry.InvokeScript) { & ([scriptblock]::Create($script)) } }
            }
        }
        "updates" {
            switch ($c.mode) {
                "default" { Invoke-WPFUpdatesdefault }
                "security" { Invoke-WPFUpdatessecurity }
                "disable" { Invoke-WPFUpdatesdisable }
            }
        }
        "appx.list" {
            $icons = @{}
            $installed = @{}
            foreach ($prop in $sync.configs.appx.PSObject.Properties) {
                $installed[$prop.Name] = [bool](Get-AppxPackage -Name $prop.Value.PackageId -ErrorAction SilentlyContinue)
                $icons[$prop.Name] = if ($installed[$prop.Name]) { Get-NoxAppxData $prop.Value.PackageId } else { "" }
            }
            Send-Nox @{ t = "appx"; icons = $icons; installed = $installed }
        }
        "appx.remove" { $sync.selectedAppx = @(Assert-NoxKeys $c.ids $sync.configs.appx); Invoke-WPFAppxRemoval }
        "appx.install" { $sync.selectedAppx = @(Assert-NoxKeys $c.ids $sync.configs.appx); Invoke-WPFAppxInstall }
        "pkg" {
            $sync.selectedApps = New-Object System.Collections.Generic.List[string]
            foreach ($id in (Assert-NoxKeys $c.ids $sync.configs.applications)) { $sync.selectedApps.Add($id) }
            if ($c.action -eq "install") { Invoke-WPFInstall }
            elseif ($c.action -eq "uninstall") { Invoke-WPFUnInstall }
            elseif ($c.action -eq "upgrade") { Invoke-WPFInstallUpgrade }
        }
        "pkg.installed" { Send-Nox @{ t = "selected"; group = "apps"; ids = @(Invoke-WinUtilCurrentSystem -CheckBox $(if ($c.manager -eq "Choco") { "choco" } else { "winget" })) } }
        "export" {
            $dialog = New-Object System.Windows.Forms.SaveFileDialog
            $dialog.Filter = "JSON (*.json)|*.json"; $dialog.FileName = "nox-selection.json"
            if ($dialog.ShowDialog() -eq "OK") { ConvertTo-Json -InputObject @($c.ids) | Set-Content -LiteralPath $dialog.FileName -Encoding UTF8; Add-NoxReport $dialog.FileName }
        }
        "import" {
            $dialog = New-Object System.Windows.Forms.OpenFileDialog
            $dialog.Filter = "JSON (*.json)|*.json"
            if ($dialog.ShowDialog() -eq "OK") {
                $loaded = Get-Content -LiteralPath $dialog.FileName -Raw -Encoding UTF8 | ConvertFrom-Json
                Send-Nox @{ t = "imported"; ids = @($loaded | ForEach-Object { "$_" }) }
            }
        }
        "iso.browse" { Invoke-WinUtilISOBrowse; Send-NoxIso }
        "iso.verify" { Invoke-WinUtilISOMountAndVerify; Send-NoxIso }
        "iso.modify" {
            $sync["WPFWin11ISOEditionComboBox"].SelectedIndex = [int]$c.edition
            $sync["WPFWin11ISOInjectDrivers"].IsChecked = [bool]$c.drivers
            Invoke-WinUtilISOModify; Send-NoxIso
        }
        "iso.export" { Invoke-WinUtilISOExport; Send-NoxIso }
        "iso.usb.list" { Invoke-WinUtilISORefreshUSBDrives; Send-NoxIso }
        "iso.usb.write" { $sync["WPFWin11ISOUSBDriveComboBox"].SelectedIndex = [int]$c.index; Invoke-WinUtilISOWriteUSB; Send-NoxIso }
        "iso.resume" { Invoke-WinUtilISOCheckExistingWork; Send-NoxIso }
        "iso.reset" { Invoke-WinUtilISOCleanAndReset; Send-NoxIso }
        default { Add-NoxReport "Unknown command: $($c.cmd)" }
    }
}

# ---------------------------------------------------------------- start
# Driver search goes through Windows Update, which some "debloat" tools switch off
function Enable-NoxUpdateService {
    $off = @(Get-CimInstance Win32_Service -Filter "Name='wuauserv' OR Name='BITS'" | Where-Object StartMode -eq "Disabled")
    if (-not $off.Count) { return $true }
    if ((Show-WinUtilMessage -Button "YesNo" -Message (Get-NoxText "Windows Update is switched off on this PC, and drivers come from it. Switch it on?" "خدمة Windows Update معطّلة بجهازك، والتعريفات بتيجي منها. نشغّلها؟")) -ne "Yes") { return $false }
    foreach ($service in $off) { Set-Service -Name $service.Name -StartupType Manual -ErrorAction Stop }
    Start-Service -Name wuauserv -ErrorAction Stop
    Add-NoxReport (Get-NoxText "Windows Update is on again." "رجّعنا شغّلنا خدمة Windows Update.")
    $true
}

function Start-NoxEngine {
    [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false
    $global:OutputEncoding = [Console]::OutputEncoding
    $global:ProgressPreference = "SilentlyContinue"
    Add-Type -AssemblyName System.Drawing, System.Windows.Forms

    $global:sync = [hashtable]::Synchronized(@{})
    $sync.configs = @{}
    foreach ($name in $script:noxConfigs.Keys) {
        $sync.configs[$name] = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($script:noxConfigs[$name])) | ConvertFrom-Json
    }
    foreach ($pair in @(@("applications", "applicationsHashtable"), @("appx", "appxHashtable"))) {
        $table = @{}
        $sync.configs.($pair[0]).PSObject.Properties | ForEach-Object { $table[$_.Name] = $_.Value }
        $sync.configs[$pair[1]] = $table
    }
    $sync.preferences = @{ theme = "Dark"; packagemanager = "Winget" }
    $sync.ProcessRunning = $false
    $global:winutildir = Join-Path $env:LOCALAPPDATA "NOX"
    $sync.winutildir = $winutildir
    New-Item -ItemType Directory -Path (Join-Path $winutildir "logs") -Force | Out-Null
    $script:logFile = Join-Path $winutildir "logs\nox_$(Get-Date -Format yyyy-MM-dd).log"
    $sync.logPath = $script:logFile
    $global:WinUtilAutounattendXml = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($script:noxAutounattend))

    foreach ($name in "Path", "FileInfo", "StatusLog", "EditionComboBox", "USBDriveComboBox", "InjectDrivers", "BrowseButton", "MountButton", "ModifyButton", "VerifyResultPanel", "MountDriveLetter", "ImageFile", "WorkingLabel", "WorkingSpinner", "SelectSection", "ModifySection", "WorkingSection", "OutputSection", "ChooseISOButton", "CleanResetButton", "OptionUSB", "DonePanel", "DoneLabel", "WriteUSBButton") {
        $sync["WPFWin11ISO$name"] = New-NoxControl
    }

    Send-Nox @{ t = "ready" }
    while ($true) {
        $command = Read-Nox
        if ($command.PSObject.Properties["answer"]) { continue }
        $script:jobErrors = 0
        $ok = $true
        try {
            # Out-Host keeps stray pipeline output from being collected, and shows it in the log
            Invoke-NoxCommand $command | Out-Host
        } catch {
            $ok = $false
            Send-Nox @{ t = "log"; line = "ERROR $($_.Exception.Message)" }
        }
        Send-Nox @{ t = "done"; cmd = "$($command.cmd)"; ok = ($ok -and $script:jobErrors -eq 0) }
    }
}
