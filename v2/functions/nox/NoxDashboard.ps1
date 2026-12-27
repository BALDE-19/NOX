# Live dashboard and program icons.

function Get-NoxDashboardData {
    # Runs in its own runspace, so it must not use $sync or other NOX functions
    param($Previous)
    $data = @{ Stamp = Get-Date }
    try {
        $os = Get-CimInstance Win32_OperatingSystem
        $data.RamTotal = $os.TotalVisibleMemorySize * 1KB
        $data.RamFree = $os.FreePhysicalMemory * 1KB
        $modules = @(Get-CimInstance Win32_PhysicalMemory)
        $data.RamUsedSlots = $modules.Count
        $data.RamSlots = (Get-CimInstance Win32_PhysicalMemoryArray | Measure-Object MemoryDevices -Sum).Sum
        $data.RamSpeed = ($modules | Select-Object -First 1).ConfiguredClockSpeed
        $data.RamType = switch (($modules | Select-Object -First 1).SMBIOSMemoryType) { 24 { "DDR3" } 26 { "DDR4" } 34 { "DDR5" } 30 { "LPDDR4" } 35 { "LPDDR5" } default { "-" } }
    } catch { $data.RamError = $_.Exception.Message }
    try {
        $letter = $env:SystemDrive
        $disk = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$letter'"
        $data.DiskName = "$letter  $($disk.VolumeName)"
        $data.DiskTotal = $disk.Size
        $data.DiskFree = $disk.FreeSpace
        $physical = Get-Partition -DriveLetter $letter.TrimEnd(':') -ErrorAction Stop | Get-Disk | Get-PhysicalDisk -ErrorAction Stop
        $data.DiskKind = "$($physical.BusType) $($physical.MediaType)"
    } catch { $data.DiskError = $_.Exception.Message }
    try {
        $cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
        $data.CpuName = $cpu.Name.Trim()
        $data.CpuCores = "$($cpu.NumberOfCores) / $($cpu.NumberOfLogicalProcessors)"
        $data.CpuUse = (Get-CimInstance Win32_PerfFormattedData_PerfOS_Processor -Filter "Name='_Total'").PercentProcessorTime
    } catch { $data.CpuError = $_.Exception.Message }
    try {
        $gpu = Get-CimInstance Win32_VideoController | Sort-Object { $_.Name -match "NVIDIA|Radeon RX|Arc" } -Descending | Select-Object -First 1
        $data.GpuName = $gpu.Name
        $data.GpuDriver = $gpu.DriverVersion
        # NVIDIA's own tool is the only dependable temperature source that needs no extra driver
        $smi = Join-Path $env:SystemRoot "System32\nvidia-smi.exe"
        if ($gpu.Name -match "NVIDIA" -and (Test-Path -LiteralPath $smi)) {
            $parts = (& $smi --query-gpu=utilization.gpu,temperature.gpu --format=csv,noheader,nounits | Select-Object -First 1) -split ","
            $data.GpuUse = [int]$parts[0]
            $data.GpuTemp = [int]$parts[1]
        } else {
            $sum = (Get-CimInstance Win32_PerfFormattedData_GPUPerformanceCounters_GPUEngine -ErrorAction Stop |
                Where-Object { $_.Name -like "*engtype_3D" } | Measure-Object UtilizationPercentage -Sum).Sum
            $data.GpuUse = [Math]::Min(100, [int]$sum)
        }
    } catch { $data.GpuError = $_.Exception.Message }
    try {
        $adapter = Get-NetAdapter -Physical | Where-Object { $_.Status -eq "Up" } | Select-Object -First 1
        $data.Connected = [bool]$adapter
        if ($adapter) {
            $data.NetKind = if ($adapter.PhysicalMediaType -match "802\.11|Wireless") { "Wi-Fi" } else { "Ethernet" }
            $data.NetSpeed = $adapter.LinkSpeed
            $stats = Get-NetAdapterStatistics -Name $adapter.Name
            $data.NetName = $adapter.Name
            $data.NetIn = $stats.ReceivedBytes
            $data.NetOut = $stats.SentBytes
            if ($Previous -and $Previous.NetName -eq $adapter.Name) {
                $seconds = ($data.Stamp - $Previous.Stamp).TotalSeconds
                if ($seconds -gt 0) {
                    $data.Down = [Math]::Max(0, ($data.NetIn - $Previous.NetIn) / $seconds)
                    $data.Up = [Math]::Max(0, ($data.NetOut - $Previous.NetOut) / $seconds)
                }
            }
            $config = Get-NetIPConfiguration -InterfaceIndex $adapter.ifIndex
            $data.Ip = ($config.IPv4Address | Select-Object -First 1).IPAddress
            $gateway = ($config.IPv4DefaultGateway | Select-Object -First 1).NextHop
            if ($gateway) {
                $reply = [System.Net.NetworkInformation.Ping]::new().Send($gateway, 800)
                if ($reply.Status -eq "Success") { $data.Ping = $reply.RoundtripTime }
            }
        }
    } catch { $data.NetError = $_.Exception.Message }
    return $data
}

function Format-NoxRate {
    param($BytesPerSecond)
    if ($null -eq $BytesPerSecond) { return "-" }
    if ($BytesPerSecond -ge 1MB) { return "{0:N1} MB/s" -f ($BytesPerSecond / 1MB) }
    return "{0:N0} KB/s" -f ($BytesPerSecond / 1KB)
}

function Get-NoxPercent {
    param($Used, $Total)
    if (-not $Total) { return 0 }
    return [int][Math]::Round(100 * $Used / $Total)
}

function Show-NoxDashboardData {
    param($Data)
    $sync.WPFNoxUser.Text = $env:USERNAME
    $sync.WPFNoxComputer.Text = $env:COMPUTERNAME
    if ($Data.DiskTotal) {
        $used = $Data.DiskTotal - $Data.DiskFree
        $sync.WPFNoxDiskName.Text = $Data.DiskName
        $sync.WPFNoxDiskKind.Text = "$($Data.DiskKind)"
        $sync.WPFNoxDiskUsed.Text = "{0:N1} GB / {1:N1} GB" -f ($used / 1GB), ($Data.DiskTotal / 1GB)
        $sync.WPFNoxDiskFree.Text = "{0:N1} GB" -f ($Data.DiskFree / 1GB)
        $sync.WPFNoxDiskBar.Value = Get-NoxPercent $used $Data.DiskTotal
    }
    if ($Data.RamTotal) {
        $used = $Data.RamTotal - $Data.RamFree
        $percent = Get-NoxPercent $used $Data.RamTotal
        $sync.WPFNoxRamPercent.Text = "$percent%"
        $sync.WPFNoxRamBar.Value = $percent
        $sync.WPFNoxRamUsed.Text = "{0:N1} / {1:N1} GB" -f ($used / 1GB), ($Data.RamTotal / 1GB)
        $sync.WPFNoxRamFree.Text = "{0:N1} GB" -f ($Data.RamFree / 1GB)
        $sync.WPFNoxRamType.Text = "$($Data.RamType)"
        $sync.WPFNoxRamSpeed.Text = if ($Data.RamSpeed) { "$($Data.RamSpeed) MHz" } else { "-" }
        $sync.WPFNoxRamSlots.Text = "$($Data.RamUsedSlots) / $($Data.RamSlots)"
    }
    $sync.WPFNoxCpuName.Text = "$($Data.CpuName)"
    $sync.WPFNoxCpuUse.Text = if ($null -ne $Data.CpuUse) { "$($Data.CpuUse)%" } else { "-" }
    $sync.WPFNoxCpuCores.Text = "$($Data.CpuCores)"
    $sync.WPFNoxGpuName.Text = "$($Data.GpuName)"
    $sync.WPFNoxGpuUse.Text = if ($null -ne $Data.GpuUse) { "$($Data.GpuUse)%" } else { "-" }
    $sync.WPFNoxGpuTemp.Text = if ($null -ne $Data.GpuTemp) { "$($Data.GpuTemp) C" } else { "-" }
    $sync.WPFNoxGpuDriver.Text = "$($Data.GpuDriver)"
    $sync.WPFNoxNetState.Text = if ($Data.Connected) { Get-NoxText "Connected" "متصل" } else { Get-NoxText "Not connected" "غير متصل" }
    $sync.WPFNoxNetDown.Text = Format-NoxRate $Data.Down
    $sync.WPFNoxNetUp.Text = Format-NoxRate $Data.Up
    $sync.WPFNoxNetKind.Text = "$($Data.NetKind)"
    $sync.WPFNoxNetSpeed.Text = "$($Data.NetSpeed)"
    $sync.WPFNoxNetPing.Text = if ($null -ne $Data.Ping) { "$($Data.Ping) ms" } else { "-" }
    $sync.dashIp = $Data.Ip
    Update-NoxIpText
}

function Update-NoxIpText {
    $sync.WPFNoxNetIp.Text = if ($sync.showIp -and $sync.dashIp) { $sync.dashIp } else { "••••••••" }
}

function Start-NoxDashboardRead {
    if ($sync.dashShell) { return }
    $shell = [powershell]::Create()
    $null = $shell.AddScript("param(`$Previous)`nfunction Get-NoxDashboardData {$(${function:Get-NoxDashboardData})}`nGet-NoxDashboardData -Previous `$Previous").AddArgument($sync.dashData)
    $sync.dashShell = $shell
    $sync.dashHandle = $shell.BeginInvoke()
}

function Invoke-NoxDashboardTick {
    # Runs on the interface thread once a second and never waits for the read
    if ($sync.dashShell) {
        if (-not $sync.dashHandle.IsCompleted) { return }
        try {
            $result = $sync.dashShell.EndInvoke($sync.dashHandle) | Select-Object -Last 1
            if ($result) {
                $sync.dashData = $result
                Show-NoxDashboardData $result
            }
        } catch {
            Write-WinUtilLog -Level "WARN" -Component "NOX" -Message "Dashboard read failed: $($_.Exception.Message)"
        } finally {
            $sync.dashShell.Dispose()
            $sync.dashShell = $null
            $sync.dashAge = 0
        }
        return
    }
    $sync.dashAge++
    if ($sync.noxPage -eq 7 -and $sync.NoxLive.IsChecked -and $sync.dashAge -ge 3 -and $sync.Form.WindowState -ne "Minimized") {
        Start-NoxDashboardRead
    }
}

function Start-NoxDashboard {
    if (-not $sync.dashTimer) {
        $timer = New-Object System.Windows.Threading.DispatcherTimer
        $timer.Interval = [TimeSpan]::FromSeconds(1)
        $timer.Add_Tick({ Invoke-NoxDashboardTick })
        $timer.Start()
        $sync.dashTimer = $timer
    }
    Start-NoxDashboardRead
}

# ---------------------------------------------------------------- program icons

function Get-NoxIconPath {
    # Turns a registry DisplayIcon value such as "C:\App\app.exe",0 into a local file path
    param([string]$DisplayIcon, [string]$InstallLocation)
    $path = [Environment]::ExpandEnvironmentVariables(($DisplayIcon -replace ',\s*-?\d+\s*$', '').Trim().Trim('"'))
    # network paths are skipped so that listing programs never contacts another machine
    if ($path -and -not $path.StartsWith("\\") -and (Test-Path -LiteralPath $path -PathType Leaf)) { return $path }
    $folder = [Environment]::ExpandEnvironmentVariables("$InstallLocation".Trim().Trim('"'))
    if ($folder -and -not $folder.StartsWith("\\") -and (Test-Path -LiteralPath $folder -PathType Container)) {
        $exe = Get-ChildItem -LiteralPath $folder -Filter *.exe -File -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -notmatch "unins|setup|update|crash" } | Sort-Object Length -Descending | Select-Object -First 1
        if ($exe) { return $exe.FullName }
    }
    return $null
}

function Get-NoxCommandPath {
    # The program part of a command line such as "C:\App\app.exe" /background
    param([string]$Command)
    $text = [Environment]::ExpandEnvironmentVariables("$Command").Trim()
    if ($text -match '^"([^"]+)"') { $path = $Matches[1] }
    elseif ($text -match '^(.+?\.(exe|lnk|ico))(\s|,|$)') { $path = $Matches[1] }
    else { return $null }
    if ($path -match '(?i)(msiexec|rundll32|cmd|powershell)(\.exe)?$' -or $path.StartsWith("\\")) { return $null }
    if (Test-Path -LiteralPath $path -PathType Leaf) { return $path }
    return $null
}

function Get-NoxStartMenuTargets {
    # Program name to file, read from the Start menu shortcuts
    if ($sync.startTargets) { return $sync.startTargets }
    $targets = @{}
    try {
        $shell = New-Object -ComObject WScript.Shell
        foreach ($root in "$env:ProgramData\Microsoft\Windows\Start Menu\Programs", "$env:APPDATA\Microsoft\Windows\Start Menu\Programs") {
            foreach ($link in @(Get-ChildItem -LiteralPath $root -Filter *.lnk -Recurse -File -ErrorAction SilentlyContinue)) {
                $path = $shell.CreateShortcut($link.FullName).TargetPath
                if ($path -and -not $path.StartsWith("\\")) { $targets[$link.BaseName] = $path }
            }
        }
    } catch {
        Write-Debug "Start menu could not be read: $($_.Exception.Message)"
    }
    $sync.startTargets = $targets
    return $targets
}

function Get-NoxAppIconPath {
    param($App)
    $path = Get-NoxIconPath -DisplayIcon $App.DisplayIcon -InstallLocation $App.InstallLocation
    if ($path) { return $path }
    $targets = Get-NoxStartMenuTargets
    $name = [string]$App.DisplayName
    $match = $targets.Keys | Where-Object { $name -eq $_ -or $name.StartsWith("$_ ") -or $_.StartsWith("$name ") } | Select-Object -First 1
    if ($match -and (Test-Path -LiteralPath $targets[$match] -PathType Leaf)) { return $targets[$match] }
    return Get-NoxCommandPath $App.UninstallString
}

function ConvertTo-NoxImage {
    param($Icon)
    $image = [System.Windows.Interop.Imaging]::CreateBitmapSourceFromHIcon($Icon.Handle, [System.Windows.Int32Rect]::Empty, [System.Windows.Media.Imaging.BitmapSizeOptions]::FromEmptyOptions())
    $image.Freeze()
    return $image
}

function Get-NoxIcon {
    # Never returns nothing: a program without its own icon gets the Windows program icon
    param([string]$Path)
    if ($null -eq $sync.iconCache) { $sync.iconCache = @{} }
    $key = "$Path"
    if ($sync.iconCache.ContainsKey($key)) { return $sync.iconCache[$key] }
    $image = $null
    try {
        Add-Type -AssemblyName System.Drawing
        if ($Path) {
            $icon = [System.Drawing.Icon]::ExtractAssociatedIcon($Path)
            try { $image = ConvertTo-NoxImage $icon } finally { $icon.Dispose() }
        }
    } catch {
        Write-Debug "No icon for $Path : $($_.Exception.Message)"
    }
    if (-not $image) {
        try { $image = ConvertTo-NoxImage ([System.Drawing.SystemIcons]::Application) } catch { Write-Debug "No default icon: $($_.Exception.Message)" }
    }
    $sync.iconCache[$key] = $image
    return $image
}

function New-NoxRowContent {
    # Picture, then the name with a smaller line of details under it
    param([string]$Title, [string]$Detail, $Image)
    $panel = New-Object System.Windows.Controls.StackPanel
    $panel.Orientation = "Horizontal"
    $picture = New-Object System.Windows.Controls.Image
    $picture.Source = $Image
    $picture.Width = 30
    $picture.Height = 30
    $picture.Margin = [System.Windows.Thickness]::new(0, 0, 12, 0)
    $null = $panel.Children.Add($picture)
    $lines = New-Object System.Windows.Controls.StackPanel
    $lines.VerticalAlignment = "Center"
    $name = New-Object System.Windows.Controls.TextBlock
    $name.Text = $Title
    $name.FontWeight = "SemiBold"
    $null = $lines.Children.Add($name)
    if ($Detail) {
        $more = New-Object System.Windows.Controls.TextBlock
        $more.Text = $Detail
        $more.FontSize = 11
        $more.Opacity = 0.55
        $null = $lines.Children.Add($more)
    }
    $null = $panel.Children.Add($lines)
    return $panel
}

function Get-NoxAppxLogo {
    param([string]$PackageId)
    try {
        $package = Get-AppxPackage -Name $PackageId -ErrorAction Stop | Select-Object -First 1
        if (-not $package) { return $null }
        [xml]$manifest = Get-Content -LiteralPath (Join-Path $package.InstallLocation "AppxManifest.xml") -Raw
        $logo = Join-Path $package.InstallLocation ([string]$manifest.Package.Properties.Logo)
        $folder = Split-Path -Parent $logo
        $pattern = "{0}*{1}" -f [IO.Path]::GetFileNameWithoutExtension($logo), [IO.Path]::GetExtension($logo)
        $file = Get-ChildItem -LiteralPath $folder -Filter $pattern -File -ErrorAction Stop | Sort-Object Length -Descending | Select-Object -First 1
        if (-not $file) { return $null }
        $image = [System.Windows.Media.Imaging.BitmapFrame]::Create([uri]$file.FullName, [System.Windows.Media.Imaging.BitmapCreateOptions]::None, [System.Windows.Media.Imaging.BitmapCacheOption]::OnLoad)
        $image.Freeze()
        return $image
    } catch {
        Write-Debug "No logo for $PackageId : $($_.Exception.Message)"
        return $null
    }
}

function Add-NoxAppxIcons {
    # Gives every entry on the built-in apps page its picture
    foreach ($entry in $sync.configs.appx.PSObject.Properties) {
        $box = $sync[$entry.Name]
        if (-not $box -or $box.Content -isnot [string]) { continue }
        $title = [string]$box.Content
        $image = Get-NoxAppxLogo -PackageId $entry.Value.PackageId
        if (-not $image) { $image = Get-NoxIcon "" }
        [System.Windows.Automation.AutomationProperties]::SetName($box, $title)
        $box.Content = New-NoxRowContent -Title $title -Image $image
    }
}
