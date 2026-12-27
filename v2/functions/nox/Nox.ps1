# NOX additions on top of NOX: cleanup, repair helpers, diagnostics, drivers, game mode, startup manager.

function Add-NoxReport {
    param([string]$Text)
    Write-WinUtilLog -Component "NOX" -Message $Text
    Invoke-WPFUIThread -Async -Parameters @{ Line = $Text } -ScriptBlock {
        param($Line)
        $sync.WPFNoxReport.AppendText("$Line`r`n")
        $sync.WPFNoxReport.ScrollToEnd()
    }
}

function Invoke-NoxNative {
    param([string]$Exe, [string[]]$Arguments)
    Add-NoxReport "> $Exe $($Arguments -join ' ')"
    $last = ""
    & $Exe @Arguments 2>&1 | ForEach-Object {
        # sfc writes UTF-16, which shows up as NUL padded text
        $line = ([string]$_ -replace "`0", "").Trim()
        if ($line -and $line -ne $last -and $line -notmatch '^\[=*\s*\d') { Add-NoxReport $line; $last = $line }
    }
    if ($LASTEXITCODE -ne 0) { Write-Warning "$Exe finished with exit code $LASTEXITCODE" }
}

function New-NoxRestorePoint {
    Add-NoxReport (Get-NoxText "Creating a restore point..." "إنشاء نقطة استعادة...")
    try {
        Enable-ComputerRestore -Drive "$env:SystemDrive\" -ErrorAction Stop
        Checkpoint-Computer -Description "NOX" -RestorePointType MODIFY_SETTINGS -ErrorAction Stop -WarningVariable pointWarning -WarningAction SilentlyContinue
        if ($pointWarning) {
            Add-NoxReport (Get-NoxText "Windows allows one point every 24 hours; a recent one exists." "ويندوز يسمح بنقطة واحدة كل 24 ساعة، وفي نقطة حديثة.")
        } else {
            Add-NoxReport (Get-NoxText "Restore point created." "تم إنشاء نقطة الاستعادة.")
        }
    } catch {
        Write-Warning (Get-NoxText "Could not create a restore point: $($_.Exception.Message)" "تعذر إنشاء نقطة استعادة: $($_.Exception.Message)")
    }
}

# ---------------------------------------------------------------- cleanup

function Test-NoxSafeFolder {
    # A folder is safe to empty when it exists, is not a system root, and neither it nor a parent is a link
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path) -or -not (Test-Path -LiteralPath $Path -PathType Container)) { return $false }
    $item = Get-Item -LiteralPath $Path -Force
    $full = $item.FullName.TrimEnd('\', '/')
    $blocked = @($env:SystemDrive, $env:SystemRoot, $env:USERPROFILE, $env:ProgramData, $env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:LOCALAPPDATA, $env:APPDATA) |
        Where-Object { $_ } | ForEach-Object { $_.TrimEnd('\', '/') }
    if ($full.Length -lt 4 -or $blocked -contains $full) { return $false }
    while ($item) {
        if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { return $false }
        $item = $item.Parent
    }
    return $true
}

function Remove-NoxItem {
    # Returns the bytes handled. Links are removed as links and never followed.
    param($Item, [switch]$MeasureOnly)
    $bytes = 0L
    $isLink = [bool]($Item.Attributes -band [IO.FileAttributes]::ReparsePoint)
    if ($Item.PSIsContainer -and -not $isLink) {
        foreach ($child in @(Get-ChildItem -LiteralPath $Item.FullName -Force -ErrorAction SilentlyContinue)) {
            $bytes += Remove-NoxItem -Item $child -MeasureOnly:$MeasureOnly
        }
    }
    $size = 0L
    if (-not $Item.PSIsContainer -and -not $isLink) { $size = $Item.Length }
    if ($MeasureOnly) { return $bytes + $size }
    try {
        $Item.Delete()
        $bytes += $size
    } catch {
        Write-Debug "In use, left in place: $($Item.FullName)"
    }
    return $bytes
}

function Get-NoxChromiumCaches {
    $roots = @(
        "$env:LOCALAPPDATA\Google\Chrome\User Data"
        "$env:LOCALAPPDATA\Microsoft\Edge\User Data"
        "$env:LOCALAPPDATA\BraveSoftware\Brave-Browser\User Data"
        "$env:LOCALAPPDATA\Vivaldi\User Data"
    )
    foreach ($root in $roots) {
        foreach ($profileDir in @(Get-ChildItem -Path $root -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -eq "Default" -or $_.Name -like "Profile *" })) {
            foreach ($cache in "Cache", "Code Cache", "GPUCache") { Join-Path $profileDir.FullName $cache }
        }
    }
    foreach ($opera in "Opera Stable", "Opera GX Stable") {
        foreach ($cache in "Cache", "Code Cache", "GPUCache") { "$env:LOCALAPPDATA\Opera Software\$opera\$cache" }
    }
    foreach ($profileDir in @(Get-ChildItem -Path "$env:LOCALAPPDATA\Mozilla\Firefox\Profiles" -Directory -ErrorAction SilentlyContinue)) {
        Join-Path $profileDir.FullName "cache2"
    }
}

function Get-NoxCleanTarget {
    param([string]$Id)
    $folders = @()
    $files = @()
    switch ($Id) {
        "Temp" { $folders = @($env:TEMP, "$env:SystemRoot\Temp") }
        "Update" { $folders = @("$env:SystemRoot\SoftwareDistribution\Download") }
        "Reports" {
            $folders = @(
                "$env:ProgramData\Microsoft\Windows\WER\ReportArchive"
                "$env:ProgramData\Microsoft\Windows\WER\ReportQueue"
                "$env:LOCALAPPDATA\CrashDumps"
                "$env:SystemRoot\Minidump"
                "$env:SystemRoot\LiveKernelReports"
            )
            $files = @("$env:SystemRoot\MEMORY.DMP")
        }
        "Thumbs" {
            $files = @(Get-ChildItem -Path "$env:LOCALAPPDATA\Microsoft\Windows\Explorer" -Filter "*cache_*.db" -Force -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName })
        }
        "Shader" {
            $folders = @(
                "$env:LOCALAPPDATA\D3DSCache"
                "$env:LOCALAPPDATA\NVIDIA\DXCache"
                "$env:LOCALAPPDATA\NVIDIA\GLCache"
                "$env:LOCALAPPDATA\AMD\DxCache"
                "$env:LOCALAPPDATA\AMD\DxcCache"
                "$env:LOCALAPPDATA\AMD\VkCache"
            )
        }
        "Browsers" { $folders = @(Get-NoxChromiumCaches) }
        "Apps" {
            foreach ($cache in "Cache", "Code Cache", "GPUCache") { $folders += "$env:APPDATA\discord\$cache" }
            $folders += "$env:LOCALAPPDATA\Steam\htmlcache"
            $folders += "$env:LOCALAPPDATA\Packages\MSTeams_8wekyb3d8bbwe\LocalCache\Microsoft\MSTeams\EBWebView\Default\Cache"
            $folders += "$env:LOCALAPPDATA\Spotify\Data"
        }
    }
    [pscustomobject]@{ Folders = $folders; Files = $files }
}

function Get-NoxCleanSize {
    # Cleans one category, or only measures it, and returns the number of bytes
    param([string]$Id, [switch]$MeasureOnly)
    $target = Get-NoxCleanTarget -Id $Id
    $bytes = 0L
    foreach ($folder in $target.Folders) {
        if (-not (Test-NoxSafeFolder $folder)) { continue }
        foreach ($child in @(Get-ChildItem -LiteralPath $folder -Force -ErrorAction SilentlyContinue)) {
            $bytes += Remove-NoxItem -Item $child -MeasureOnly:$MeasureOnly
        }
    }
    foreach ($file in $target.Files) {
        if (Test-Path -LiteralPath $file -PathType Leaf) {
            $bytes += Remove-NoxItem -Item (Get-Item -LiteralPath $file -Force) -MeasureOnly:$MeasureOnly
        }
    }
    return $bytes
}

function Get-NoxCleanList {
    [ordered]@{
        Temp       = (Get-NoxText "Temporary files" "الملفات المؤقتة")
        Update     = (Get-NoxText "Windows Update cache" "كاش تحديثات ويندوز")
        Reports    = (Get-NoxText "Crash reports and dumps" "تقارير وملفات الأعطال")
        Thumbs     = (Get-NoxText "Thumbnail and icon cache" "كاش الصور المصغرة والأيقونات")
        Shader     = (Get-NoxText "Graphics shader cache" "كاش Shader لكرت الشاشة")
        Browsers   = (Get-NoxText "Browser cache" "كاش المتصفحات")
        Apps       = (Get-NoxText "Discord, Steam, Teams, Spotify cache" "كاش Discord و Steam و Teams و Spotify")
        Bin        = (Get-NoxText "Recycle Bin" "سلة المحذوفات")
        Components = (Get-NoxText "Old Windows components" "مكونات ويندوز القديمة")
        WindowsOld = (Get-NoxText "Windows.old folder" "مجلد Windows.old")
    }
}

function Invoke-NoxClean {
    param([string[]]$Ids, [switch]$MeasureOnly)
    $names = Get-NoxCleanList
    $total = 0L
    $index = 0
    foreach ($id in $Ids) {
        Step-WinUtilJob -Status $names[$id] -Percent ([int](($index / $Ids.Count) * 100))
        $index++
        try {
            if ($id -in "Bin", "Components", "WindowsOld") {
                if ($MeasureOnly) { Add-NoxReport (Get-NoxText "$($names[$id]): cannot be measured in advance" "$($names[$id]): لا يقاس مسبقاً"); continue }
                switch ($id) {
                    "Bin" { Clear-RecycleBin -Force -ErrorAction SilentlyContinue; Add-NoxReport (Get-NoxText "Recycle Bin emptied." "تم تفريغ سلة المحذوفات.") }
                    "Components" { Invoke-NoxNative "dism.exe" @("/Online", "/Cleanup-Image", "/StartComponentCleanup") }
                    "WindowsOld" { Remove-NoxWindowsOld }
                }
                continue
            }

            $restart = @()
            if ($id -eq "Update" -and -not $MeasureOnly) {
                $restart = @(Get-Service -Name wuauserv, bits -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq "Running" })
                Stop-Service -Name wuauserv, bits -Force -ErrorAction SilentlyContinue
            }
            try {
                $bytes = Get-NoxCleanSize -Id $id -MeasureOnly:$MeasureOnly
            } finally {
                if ($restart) { $restart | Start-Service -ErrorAction SilentlyContinue }
            }
            $total += $bytes
            Add-NoxReport ("{0}: {1:N1} MB" -f $names[$id], ($bytes / 1MB))
        } catch {
            Write-Warning "$($names[$id]): $($_.Exception.Message)"
        }
    }
    if ($MeasureOnly) {
        Add-NoxReport ((Get-NoxText "About {0:N2} GB can be freed" "ممكن تحرير حوالي {0:N2} GB") -f ($total / 1GB))
    } else {
        Add-NoxReport ((Get-NoxText "Freed {0:N2} GB of files (not counting Recycle Bin and components)" "تم تحرير {0:N2} GB من الملفات (بدون السلة ومكونات ويندوز)") -f ($total / 1GB))
    }
}

function Remove-NoxWindowsOld {
    # Uses Windows' own Disk Cleanup handler, which knows how to remove a previous installation safely
    if (-not (Test-Path -LiteralPath "$env:SystemDrive\Windows.old")) { Add-NoxReport (Get-NoxText "There is no Windows.old" "لا يوجد Windows.old"); return }
    $key = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\VolumeCaches\Previous Installations"
    if (-not (Test-Path -LiteralPath $key)) { Write-Warning (Get-NoxText "Use Windows storage settings to remove Windows.old" "استخدم إعدادات التخزين في ويندوز لحذف Windows.old"); return }
    New-ItemProperty -LiteralPath $key -Name "StateFlags0777" -Value 2 -PropertyType DWord -Force | Out-Null
    try {
        Start-Process -FilePath "cleanmgr.exe" -ArgumentList "/sagerun:777" -Wait
        Add-NoxReport (Get-NoxText "Windows.old cleanup finished" "انتهى تنظيف Windows.old")
    } finally {
        Remove-ItemProperty -LiteralPath $key -Name "StateFlags0777" -ErrorAction SilentlyContinue
    }
}

# ---------------------------------------------------------------- repair

function Install-NoxRuntimes {
    if (-not (Get-Command winget.exe -ErrorAction SilentlyContinue)) {
        throw (Get-NoxText "winget is missing. Open Tools, run WinGet - Reinstall, then try again." "winget غير موجود. من تبويب Config اختر WinGet - Reinstall ثم أعد المحاولة.")
    }
    $ids = @(
        "Microsoft.VCRedist.2005.x86", "Microsoft.VCRedist.2005.x64"
        "Microsoft.VCRedist.2008.x86", "Microsoft.VCRedist.2008.x64"
        "Microsoft.VCRedist.2010.x86", "Microsoft.VCRedist.2010.x64"
        "Microsoft.VCRedist.2012.x86", "Microsoft.VCRedist.2012.x64"
        "Microsoft.VCRedist.2013.x86", "Microsoft.VCRedist.2013.x64"
        "Microsoft.VCRedist.2015+.x86", "Microsoft.VCRedist.2015+.x64"
        "Microsoft.DotNet.DesktopRuntime.8", "Microsoft.DirectX"
    )
    $index = 0
    foreach ($id in $ids) {
        Step-WinUtilJob -Status $id -Percent ([int](($index / $ids.Count) * 100))
        $index++
        Add-NoxReport (Get-NoxText "Installing $id" "تثبيت $id")
        & winget.exe install --id $id -e --silent --accept-package-agreements --accept-source-agreements --disable-interactivity | Out-Null
        # -1978335189 and -1978335135 mean it is already installed and up to date
        if ($LASTEXITCODE -notin 0, -1978335189, -1978335135) { Write-Warning "$id : winget exit code $LASTEXITCODE" }
    }
    Add-NoxReport (Get-NoxText "Libraries installed." "انتهى تثبيت المكتبات.")
}

# ---------------------------------------------------------------- diagnostics

function Get-NoxReport {
    $os = Get-CimInstance Win32_OperatingSystem
    $cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
    Add-NoxReport (Get-NoxText "System: $($os.Caption) (build $($os.BuildNumber))" "النظام: $($os.Caption) (build $($os.BuildNumber))")
    Add-NoxReport (Get-NoxText "CPU: $($cpu.Name)" "المعالج: $($cpu.Name)")
    Add-NoxReport ((Get-NoxText "RAM: {0:N1} GB ({1:N1} GB free)" "الرام: {0:N1} GB (المتاح {1:N1} GB)") -f ($os.TotalVisibleMemorySize / 1MB), ($os.FreePhysicalMemory / 1MB))
    Get-CimInstance Win32_VideoController | ForEach-Object { Add-NoxReport (Get-NoxText "GPU: $($_.Name) - driver $($_.DriverVersion)" "كرت الشاشة: $($_.Name) - تعريف $($_.DriverVersion)") }
    Get-CimInstance Win32_LogicalDisk -Filter "DriveType=3" | ForEach-Object {
        Add-NoxReport ((Get-NoxText "Drive {0}: {1:N1} of {2:N1} GB free" "القسم {0} المتاح {1:N1} من {2:N1} GB") -f $_.DeviceID, ($_.FreeSpace / 1GB), ($_.Size / 1GB))
    }
    if (Get-Command Get-PhysicalDisk -ErrorAction SilentlyContinue) {
        Get-PhysicalDisk | ForEach-Object { Add-NoxReport (Get-NoxText "Disk: $($_.FriendlyName) [$($_.MediaType)] health: $($_.HealthStatus)" "القرص: $($_.FriendlyName) [$($_.MediaType)] الصحة: $($_.HealthStatus)") }
    }
    $bad = @(Get-CimInstance Win32_PnPEntity -Filter "ConfigManagerErrorCode<>0" -ErrorAction SilentlyContinue)
    Add-NoxReport (Get-NoxText "Devices with driver problems: $($bad.Count)" "أجهزة فيها مشكلة تعريف: $($bad.Count)")
    foreach ($device in $bad) { Add-NoxReport "  - $($device.Name) (code $($device.ConfigManagerErrorCode))" }
    $crashes = @(Get-WinEvent -FilterHashtable @{ LogName = "System"; Id = 41, 1001; StartTime = (Get-Date).AddDays(-30) } -ErrorAction SilentlyContinue |
        Where-Object { $_.ProviderName -match "Kernel-Power|WER-SystemErrorReporting|BugCheck" })
    Add-NoxReport (Get-NoxText "Unexpected shutdowns or blue screens in 30 days: $($crashes.Count)" "انطفاء مفاجئ أو شاشة زرقاء خلال 30 يوم: $($crashes.Count)")
    if (Get-CimInstance Win32_Battery -ErrorAction SilentlyContinue) {
        $battery = Join-Path ([Environment]::GetFolderPath("Desktop")) "NOX-battery.html"
        powercfg.exe /batteryreport /output $battery | Out-Null
        Add-NoxReport (Get-NoxText "Battery report: $battery" "تقرير البطارية: $battery")
    }
    Add-NoxReport (Get-NoxText "Scan finished." "انتهى الفحص.")
}

function Get-NoxLargeItems {
    # Read only: shows what is taking the space in the user folder
    param([string]$Root = $env:USERPROFILE, [int]$Top = 15)
    $files = [System.Collections.Generic.List[object]]::new()
    $folders = @{}
    $stack = [System.Collections.Generic.Stack[object]]::new()
    foreach ($child in @(Get-ChildItem -LiteralPath $Root -Force -ErrorAction SilentlyContinue)) {
        $stack.Push(@($child, $child.Name))
    }
    $count = 0
    while ($stack.Count -gt 0) {
        $entry = $stack.Pop()
        $item = $entry[0]
        $owner = $entry[1]
        if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
        if ($item.PSIsContainer) {
            if ((++$count % 500) -eq 0) { Step-WinUtilJob -Status (Get-NoxText "Scanning: $owner" "فحص المساحة: $owner") }
            foreach ($child in @(Get-ChildItem -LiteralPath $item.FullName -Force -ErrorAction SilentlyContinue)) {
                $stack.Push(@($child, $owner))
            }
        } else {
            $folders[$owner] += $item.Length
            if ($item.Length -gt 100MB) { $files.Add($item) }
        }
    }
    [pscustomobject]@{
        Folders = @($folders.GetEnumerator() | Sort-Object Value -Descending | Select-Object -First $Top)
        Files   = @($files | Sort-Object Length -Descending | Select-Object -First $Top)
    }
}

# ---------------------------------------------------------------- drivers (Windows Update only)

function Invoke-NoxDrivers {
    param([switch]$Install)
    if ($Install) { New-NoxRestorePoint }
    Add-NoxReport (Get-NoxText "Searching Windows Update for drivers (may take minutes)..." "البحث عن تعريفات في Windows Update (ممكن ياخذ دقائق)...")
    $session = New-Object -ComObject Microsoft.Update.Session
    $found = $session.CreateUpdateSearcher().Search("IsInstalled=0 and Type='Driver' and IsHidden=0").Updates
    if ($found.Count -eq 0) { Add-NoxReport (Get-NoxText "No new drivers in Windows Update." "ما في تعريفات جديدة في Windows Update."); return }
    foreach ($update in $found) { Add-NoxReport "  - $($update.Title)" }
    if (-not $Install) { return }

    $list = New-Object -ComObject Microsoft.Update.UpdateColl
    foreach ($update in $found) {
        if (-not $update.EulaAccepted) { $update.AcceptEula() }
        $null = $list.Add($update)
    }
    Add-NoxReport (Get-NoxText "Downloading drivers..." "تنزيل التعريفات...")
    $downloader = $session.CreateUpdateDownloader()
    $downloader.Updates = $list
    $null = $downloader.Download()
    Add-NoxReport (Get-NoxText "Installing drivers..." "تثبيت التعريفات...")
    $installer = $session.CreateUpdateInstaller()
    $installer.Updates = $list
    $result = $installer.Install()
    for ($i = 0; $i -lt $list.Count; $i++) {
        $title = $list.Item($i).Title
        if ($result.GetUpdateResult($i).ResultCode -eq 2) { Add-NoxReport (Get-NoxText "Done: $title" "تم: $title") } else { Write-Warning (Get-NoxText "Failed: $title" "فشل: $title") }
    }
    if ($result.RebootRequired) { Add-NoxReport (Get-NoxText "Restart to finish installing." "أعد تشغيل الجهاز لإكمال التثبيت.") }
}

# ---------------------------------------------------------------- game mode

function Get-NoxGameValues {
    @(
        @{ Path = "HKCU:\Software\Microsoft\GameBar"; Name = "AutoGameModeEnabled"; Value = 1; Kind = "DWord" }
        @{ Path = "HKCU:\System\GameConfigStore"; Name = "GameDVR_Enabled"; Value = 0; Kind = "DWord" }
        @{ Path = "HKCU:\Software\Microsoft\Windows\CurrentVersion\GameDVR"; Name = "AppCaptureEnabled"; Value = 0; Kind = "DWord" }
        @{ Path = "HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers"; Name = "HwSchMode"; Value = 2; Kind = "DWord" }
        @{ Path = "HKCU:\Control Panel\Mouse"; Name = "MouseSpeed"; Value = "0"; Kind = "String" }
        @{ Path = "HKCU:\Control Panel\Mouse"; Name = "MouseThreshold1"; Value = "0"; Kind = "String" }
        @{ Path = "HKCU:\Control Panel\Mouse"; Name = "MouseThreshold2"; Value = "0"; Kind = "String" }
    )
}

function Get-NoxBackupPath {
    $folder = Join-Path $env:ProgramData "NOX"
    if (-not (Test-Path -LiteralPath $folder)) { New-Item -ItemType Directory -Path $folder -Force | Out-Null }
    Join-Path $folder "gamemode.json"
}

function Get-NoxPowerPlan {
    if ((powercfg.exe /getactivescheme) -match '([0-9a-f]{8}-[0-9a-f-]{27})') { $Matches[1] }
}

function Enable-NoxGameMode {
    $file = Get-NoxBackupPath
    # The first backup holds the real originals, so turning it on twice must not overwrite it
    if (-not (Test-Path -LiteralPath $file)) {
        New-NoxRestorePoint
        $values = foreach ($setting in Get-NoxGameValues) {
            $key = Get-Item -LiteralPath $setting.Path -ErrorAction SilentlyContinue
            $existed = [bool]($key -and ($key.GetValueNames() -contains $setting.Name))
            @{
                Name    = $setting.Name
                Existed = $existed
                Value   = if ($existed) { $key.GetValue($setting.Name) } else { $null }
            }
        }
        @{ Plan = Get-NoxPowerPlan; Values = @($values) } | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $file -Encoding UTF8
    }

    $high = "8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c"
    powercfg.exe /setactive $high 2>$null
    if ($LASTEXITCODE -ne 0) {
        $copy = powercfg.exe /duplicatescheme $high 2>$null
        if ("$copy" -match '([0-9a-f]{8}-[0-9a-f-]{27})') { powercfg.exe /setactive $Matches[1] 2>$null }
    }
    foreach ($setting in Get-NoxGameValues) {
        if (-not (Test-Path -LiteralPath $setting.Path)) { New-Item -Path $setting.Path -Force | Out-Null }
        New-ItemProperty -LiteralPath $setting.Path -Name $setting.Name -Value $setting.Value -PropertyType $setting.Kind -Force | Out-Null
    }
    Add-NoxReport (Get-NoxText "Game Mode is on. Restart once." "Game Mode شغال: أداء عالي، وضع الألعاب، بدون تسجيل بالخلفية، بدون تسارع ماوس. أعد التشغيل مرة وحدة.")
}

function Disable-NoxGameMode {
    $file = Get-NoxBackupPath
    if (-not (Test-Path -LiteralPath $file)) { Add-NoxReport (Get-NoxText "Game Mode was not turned on by NOX." "Game Mode مش مفعل من NOX."); return }
    $backup = Get-Content -LiteralPath $file -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($backup.Plan -match '^[0-9a-f-]{36}$') { powercfg.exe /setactive $backup.Plan 2>$null }
    # Only the settings NOX itself knows about are ever written back
    foreach ($setting in Get-NoxGameValues) {
        $old = $backup.Values | Where-Object { $_.Name -eq $setting.Name } | Select-Object -First 1
        if (-not $old) { continue }
        if ($old.Existed) {
            New-ItemProperty -LiteralPath $setting.Path -Name $setting.Name -Value $old.Value -PropertyType $setting.Kind -Force | Out-Null
        } else {
            Remove-ItemProperty -LiteralPath $setting.Path -Name $setting.Name -Force -ErrorAction SilentlyContinue
        }
    }
    Remove-Item -LiteralPath $file -Force
    Add-NoxReport (Get-NoxText "Your previous settings are back." "رجعت الإعدادات زي ما كانت.")
}

# ---------------------------------------------------------------- startup programs

function Get-NoxStartupItems {
    # Same list and same on/off switch Task Manager uses, so every change can be undone from there too
    $approved = "Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved"
    $sources = @(
        @{ Run = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Run"; Approved = "HKCU:\$approved\Run" }
        @{ Run = "HKLM:\Software\Microsoft\Windows\CurrentVersion\Run"; Approved = "HKLM:\$approved\Run" }
        @{ Run = "HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Run"; Approved = "HKLM:\$approved\Run32" }
        @{ Folder = "$env:APPDATA\Microsoft\Windows\Start Menu\Programs\Startup"; Approved = "HKCU:\$approved\StartupFolder" }
        @{ Folder = "$env:ProgramData\Microsoft\Windows\Start Menu\Programs\Startup"; Approved = "HKLM:\$approved\StartupFolder" }
    )
    foreach ($source in $sources) {
        $names = @()
        if ($source.Run) {
            $key = Get-Item -LiteralPath $source.Run -ErrorAction SilentlyContinue
            if ($key) { $names = @($key.GetValueNames() | Where-Object { $_ }) }
            $commands = @{}
            foreach ($valueName in $names) { $commands[$valueName] = [string]$key.GetValue($valueName) }
        } else {
            $names = @(Get-ChildItem -LiteralPath $source.Folder -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne "desktop.ini" } | ForEach-Object { $_.Name })
            $commands = @{}
            foreach ($fileName in $names) { $commands[$fileName] = "`"$(Join-Path $source.Folder $fileName)`"" }
        }
        $state = Get-Item -LiteralPath $source.Approved -ErrorAction SilentlyContinue
        foreach ($name in $names) {
            $bytes = if ($state) { $state.GetValue($name) } else { $null }
            [pscustomobject]@{
                Name     = $name
                Approved = $source.Approved
                Command  = $commands[$name]
                # An odd first byte means disabled
                Enabled  = -not ($bytes -and ($bytes[0] % 2) -eq 1)
            }
        }
    }
}

function Set-NoxStartupItem {
    param([Parameter(Mandatory)]$Item, [bool]$Enabled)
    $bytes = [byte[]]::new(12)
    $bytes[0] = if ($Enabled) { 2 } else { 3 }
    if (-not (Test-Path -LiteralPath $Item.Approved)) { New-Item -Path $Item.Approved -Force | Out-Null }
    New-ItemProperty -LiteralPath $Item.Approved -Name $Item.Name -Value $bytes -PropertyType Binary -Force | Out-Null
}

function Update-NoxStartupList {
    $sync.WPFNoxStartupList.Items.Clear()
    foreach ($entry in @(Get-NoxStartupItems)) {
        $state = if ($entry.Enabled) { "ON" } else { "OFF" }
        Add-NoxRow $sync.WPFNoxStartupList $entry.Name $entry -Detail $state -IconPath (Get-NoxCommandPath $entry.Command) -WithIcon
    }
}

# ---------------------------------------------------------------- buttons

function Invoke-NoxButton {
    # Runs on the interface thread: reads the choices, asks, then hands the work to a job
    param([string]$Button)

    if ($Button -match '^WPFNoxGo(\d+)$') { Invoke-WPFTab "WPFTab$($Matches[1])BT"; return }
    switch ($Button) {
        { $_ -in "WPFNoxLang", "WPFNoxLangTop" } { Switch-NoxLanguage }
        "WPFNoxShowIp" { $sync.showIp = -not $sync.showIp; Update-NoxIpText }
        "WPFNoxDashRefresh" { Start-NoxDashboardRead }
        "WPFNoxTaskRefresh" { Update-NoxTaskList }
        "WPFNoxTaskEnd" { Stop-NoxSelectedProcess }
        "WPFNoxAppRemove" { Uninstall-NoxSelectedApp }
        "WPFNoxAppx" { Invoke-WPFTab "WPFTab6BT" }
        "WPFNoxSpaceOpen" { Open-NoxSelectedPath }
        { $_ -in "WPFNoxAnalyze", "WPFNoxClean" } {
            $ids = @((Get-NoxCleanList).Keys | Where-Object { $sync["NoxClean$_"].IsChecked })
            if ($ids.Count -eq 0) { return }
            $measure = $Button -eq "WPFNoxAnalyze"
            if (-not $measure) {
                $risky = @($ids | Where-Object { $_ -in "Bin", "WindowsOld" })
                if ($risky) {
                    $answer = Show-WinUtilMessage -Title "NOX" -Button "YesNo" -Icon "Warning" -Message (Get-NoxText "Recycle Bin and Windows.old are deleted for good. Continue?" "سلة المحذوفات و Windows.old حذفهم نهائي. بدك تكمل؟")
                    if ("$answer" -ne "Yes") { return }
                }
            }
            Start-WinUtilJob -Name "NOX Cleanup" -QueueIfBusy -Parameters @{ Ids = $ids; Measure = $measure } -ScriptBlock {
                param($Ids, $Measure)
                Invoke-NoxClean -Ids $Ids -MeasureOnly:$Measure
            }
        }
        "WPFNoxFull" {
            $answer = Show-WinUtilMessage -Title "NOX" -Button "YesNo" -Icon "Question" -Message (Get-NoxText "Full care: restore point, safe cleanup, then Windows repair. It can take a long time. Start?" "صيانة شاملة: نقطة استعادة، تنظيف آمن، ثم فحص وإصلاح ويندوز. ممكن تاخذ وقت طويل. نبدأ؟")
            if ("$answer" -ne "Yes") { return }
            $sync.WPFNoxReport.Visibility = "Visible"
            Start-WinUtilJob -Name "NOX Full Care" -QueueIfBusy -ScriptBlock {
                New-NoxRestorePoint
                Invoke-NoxClean -Ids "Temp", "Update", "Reports", "Thumbs", "Shader"
                Invoke-WPFSystemRepair
                Add-NoxReport (Get-NoxText "Care finished. Restart your PC." "انتهت الصيانة. أعد تشغيل الجهاز.")
            }
        }
        "WPFNoxRepair" { Start-WinUtilJob -Name "NOX System Repair" -QueueIfBusy -ScriptBlock { Invoke-WPFSystemRepair; Add-NoxReport (Get-NoxText "Windows check and repair finished." "انتهى فحص وإصلاح ويندوز.") } }
        "WPFNoxRuntimes" { Start-WinUtilJob -Name "NOX Runtimes" -QueueIfBusy -ScriptBlock { Install-NoxRuntimes } }
        "WPFNoxNetwork" { Start-WinUtilJob -Name "NOX Network Reset" -QueueIfBusy -ScriptBlock { Invoke-WPFFixesNetwork } }
        "WPFNoxUpdateFix" { Start-WinUtilJob -Name "NOX Update Reset" -QueueIfBusy -ScriptBlock { Invoke-WPFFixesUpdate } }
        "WPFNoxReset" {
            $answer = Show-WinUtilMessage -Title "NOX" -Button "YesNo" -Icon "Warning" -Message (Get-NoxText "This is the official Windows reset. Programs are removed; you can keep your files. Back up first. Open it?" "هاي إعادة ضبط ويندوز الرسمية. بتنحذف البرامج، وبتقدر تختار تحتفظ بملفاتك. خذ نسخة احتياطية أول. نفتحها؟")
            if ("$answer" -eq "Yes") { Start-Process "systemreset.exe" -ArgumentList "-factoryreset" }
        }
        "WPFNoxScan" { Start-WinUtilJob -Name "NOX Device Scan" -QueueIfBusy -ScriptBlock { Get-NoxReport } }
        "WPFNoxSpace" { Start-WinUtilJob -Name "NOX Disk Usage" -QueueIfBusy -ScriptBlock { Show-NoxLargeItems } }
        "WPFNoxDriverScan" { Start-WinUtilJob -Name "NOX Driver Scan" -QueueIfBusy -ScriptBlock { Invoke-NoxDrivers } }
        "WPFNoxDriverInstall" { Start-WinUtilJob -Name "NOX Driver Install" -QueueIfBusy -ScriptBlock { Invoke-NoxDrivers -Install } }
        "WPFNoxGameOn" { Start-WinUtilJob -Name "NOX Game Mode" -QueueIfBusy -ScriptBlock { Enable-NoxGameMode } }
        "WPFNoxGameOff" { Start-WinUtilJob -Name "NOX Game Mode Off" -QueueIfBusy -ScriptBlock { Disable-NoxGameMode } }
        { $_ -in "WPFNoxStartupOff", "WPFNoxStartupOn" } {
            foreach ($row in @($sync.WPFNoxStartupList.SelectedItems)) {
                Set-NoxStartupItem -Item $row.Tag -Enabled ($Button -eq "WPFNoxStartupOn")
            }
            Update-NoxStartupList
        }
    }
}
