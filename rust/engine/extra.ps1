# ------------------------------------------------------------- storage browser with safe delete
$script:noxFiles = @{}

function Get-NoxFolderSize {
    param([string]$Path)
    [long]$total = 0
    $stack = New-Object System.Collections.Generic.Stack[string]
    $stack.Push($Path)
    while ($stack.Count) {
        try {
            foreach ($item in (New-Object IO.DirectoryInfo $stack.Pop()).EnumerateFileSystemInfos()) {
                if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
                if ($item -is [IO.DirectoryInfo]) { $stack.Push($item.FullName) } else { $total += $item.Length }
            }
        } catch { $null = $_ }
    }
    $total
}

# Whole personal and system folders are never deleted from here, only what is inside them
function Test-NoxDeletable {
    param([string]$Path)
    $profileRoot = $env:USERPROFILE.TrimEnd('\')
    if (-not $Path.StartsWith("$profileRoot\", [StringComparison]::OrdinalIgnoreCase)) { return $false }
    if ((Split-Path $Path -Leaf) -like "ntuser*") { return $false }
    $keep = @("AppData", "AppData\Local", "AppData\Roaming", "AppData\LocalLow", "AppData\Local\NOX", "AppData\Local\Microsoft", "AppData\Roaming\Microsoft", "Desktop", "Documents", "Downloads", "Pictures", "Videos", "Music", "OneDrive", "Favorites")
    foreach ($name in $keep) { if ($Path.TrimEnd('\') -eq "$profileRoot\$name") { return $false } }
    -not (Test-NoxInside $Path (Join-Path $profileRoot "AppData\Local\NOX"))
}

function Invoke-NoxFileList {
    param($Command)
    $root = $env:USERPROFILE.TrimEnd('\')
    $folder = $root
    if ($Command.id) { $folder = $script:noxFiles["$($Command.id)"] }
    elseif ($Command.path) {
        $asked = Get-NoxFullPath "$($Command.path)"
        if (Test-NoxInside $asked $root) { $folder = $asked }
    }
    if (-not $folder -or -not (Test-Path -LiteralPath $folder -PathType Container)) { $folder = $root }
    $items = @(Get-ChildItem -LiteralPath $folder -Force -ErrorAction SilentlyContinue | Where-Object {
            $_.Name -notlike "ntuser*" -and -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) -and -not ($_.Attributes -band [IO.FileAttributes]::System -and -not $_.PSIsContainer) })
    $done = 0
    $sized = foreach ($item in $items) {
        Step-WinUtilJob -Status (Get-NoxText "Measuring: $($item.Name)" "عم نحسب: $($item.Name)") -Percent ([int](100 * $done++ / [math]::Max(1, $items.Count)))
        [pscustomobject]@{ Item = $item; Size = $(if ($item.PSIsContainer) { Get-NoxFolderSize $item.FullName } else { $item.Length }) }
    }
    $script:noxFiles = @{}
    $rows = @(foreach ($entry in $sized | Sort-Object Size -Descending | Select-Object -First 100) {
            $id = "$($script:noxFiles.Count)"
            $script:noxFiles[$id] = $entry.Item.FullName
            @{ id = $id; name = $entry.Item.Name; mb = [math]::Round($entry.Size / 1MB, 1); folder = [bool]$entry.Item.PSIsContainer; keep = -not (Test-NoxDeletable $entry.Item.FullName) }
        })
    Send-Nox @{ t = "files"; path = $folder; top = ($folder -eq $root); parent = $(if ($folder -ne $root) { Split-Path $folder -Parent } else { "" }); rows = $rows }
}

function Invoke-NoxFileDelete {
    param($Command)
    $paths = @($Command.ids | ForEach-Object { $script:noxFiles["$_"] } | Where-Object { $_ -and (Test-NoxDeletable $_) -and (Test-Path -LiteralPath $_) })
    if (-not $paths.Count) { return }
    $names = ($paths | Select-Object -First 8 | ForEach-Object { Split-Path $_ -Leaf }) -join "`n"
    $warn = if ($paths -match '\\AppData\\') { "`n`n" + (Get-NoxText "These are inside AppData: programs may lose their settings." "هدول جوّا AppData: ممكن برامج تخسر إعداداتها.") } else { "" }
    if ((Show-WinUtilMessage -Button "YesNo" -Message "$(Get-NoxText 'Move to the Recycle Bin?' 'ننقلهم على سلة المحذوفات؟') ($($paths.Count))`n$names$warn") -ne "Yes") { return }
    Add-Type -AssemblyName Microsoft.VisualBasic
    foreach ($path in $paths) {
        try {
            if (Test-Path -LiteralPath $path -PathType Container) { [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteDirectory($path, "OnlyErrorDialogs", "SendToRecycleBin") }
            else { [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($path, "OnlyErrorDialogs", "SendToRecycleBin") }
            Add-NoxReport "$(Get-NoxText 'Removed' 'انمسح'): $path"
        } catch { $script:jobErrors++; Add-NoxReport "ERROR ${path}: $($_.Exception.Message)" }
    }
    Invoke-NoxFileList ([pscustomobject]@{ path = (Split-Path $paths[0] -Parent) })
}

# ------------------------------------------------------------- duplicate files finder
# Looks only inside the common personal folders (not all of AppData/Local, which is mostly
# program caches, not personal files worth comparing) - same size first, then a hash, so it
# never has to hash every file on the PC.
$script:noxDupFiles = @{}

function Invoke-NoxDuplicateScan {
    try {
        $root = $env:USERPROFILE.TrimEnd('\')
        $folders = @(@("Documents", "Downloads", "Pictures", "Videos", "Music", "Desktop") | ForEach-Object { Join-Path $root $_ } | Where-Object { Test-Path -LiteralPath $_ })
        Add-NoxReport (Get-NoxText "Looking for duplicate files (may take a bit)..." "عم ندوّر على ملفات مكررة (ممكن ياخذ شوي)...")
        $files = New-Object System.Collections.Generic.List[object]
        foreach ($folder in $folders) {
            foreach ($item in @(Get-ChildItem -LiteralPath $folder -Recurse -File -Force -ErrorAction SilentlyContinue)) {
                $isReparse = ([int]$item.Attributes -band [int][IO.FileAttributes]::ReparsePoint) -ne 0
                if ($item.Length -gt 4KB -and -not $isReparse) { $files.Add($item) }
            }
        }
        $bySize = @($files | Group-Object -Property Length | Where-Object { $_.Count -gt 1 })
        $script:noxDupFiles = @{}
        $groups = New-Object System.Collections.Generic.List[object]
        $sizeTotal = [Math]::Max(1, $bySize.Count)
        $done = 0
        foreach ($sizeGroup in $bySize) {
            $done++
            Step-WinUtilJob -Status (Get-NoxText "Checking same-size files..." "عم نفحص ملفات نفس الحجم...") -Percent ([int](100.0 * $done / $sizeTotal))
            $byHash = @($sizeGroup.Group | Group-Object -Property { (Get-FileHash -LiteralPath $_.FullName -Algorithm MD5 -ErrorAction SilentlyContinue).Hash } | Where-Object { $_.Name -and $_.Count -gt 1 })
            foreach ($hashGroup in $byHash) {
                $items = @($hashGroup.Group | Sort-Object LastWriteTime)
                $paths = New-Object System.Collections.Generic.List[object]
                $first = $items[0].FullName
                foreach ($item in $items) {
                    $fid = "$($script:noxDupFiles.Count)"
                    $script:noxDupFiles[$fid] = $item.FullName
                    $paths.Add(@{ id = $fid; path = $item.FullName; keep = ($item.FullName -eq $first) })
                }
                # "copies", not "count" - a hashtable's own .Count property would shadow a custom key named that
                $groups.Add(@{ id = "$($groups.Count)"; mb = [Math]::Round([double]$items[0].Length / 1MB, 2); copies = [int]$items.Count; files = @($paths) })
                if ($groups.Count -ge 60) { break }
            }
            if ($groups.Count -ge 60) { break }
        }
        [double]$reclaim = 0
        foreach ($g in $groups) { $reclaim += [double]$g.mb * ([int]$g.copies - 1) }
        $reclaimMb = [Math]::Round($reclaim, 1)
        Send-Nox @{ t = "duplicates"; groups = @($groups); reclaimMb = $reclaimMb }
    } catch {
        Add-NoxReport "ERROR duplicates: $($_.Exception.GetType().FullName): $($_.Exception.Message) @ line $($_.InvocationInfo.ScriptLineNumber): $($_.InvocationInfo.Line.Trim())"
        Send-Nox @{ t = "duplicates"; groups = @(); reclaimMb = 0 }
    }
}

function Invoke-NoxDuplicateDelete {
    param($Command)
    $root = $env:USERPROFILE.TrimEnd('\')
    $paths = @($Command.ids | ForEach-Object { $script:noxDupFiles["$_"] } |
            Where-Object { $_ -and (Test-Path -LiteralPath $_ -PathType Leaf) -and $_.StartsWith("$root\", [StringComparison]::OrdinalIgnoreCase) })
    if (-not $paths.Count) { return }
    Add-Type -AssemblyName Microsoft.VisualBasic
    foreach ($path in $paths) {
        try { [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($path, "OnlyErrorDialogs", "SendToRecycleBin"); Add-NoxReport "$(Get-NoxText 'Removed' 'انمسح'): $path" }
        catch { $script:jobErrors++; Add-NoxReport "ERROR ${path}: $($_.Exception.Message)" }
    }
    Invoke-NoxDuplicateScan
}

# ------------------------------------------------------------- device profiles
$script:noxProfiles = @{
    weak   = @{ tweaks = "WPFTweaksRestorePoint", "WPFTweaksDisplay", "WPFTweaksDisableBGapps", "WPFTweaksServices", "WPFTweaksTelemetry", "WPFTweaksConsumerFeatures", "WPFTweaksDeliveryOptimization", "WPFTweaksActivity", "WPFTweaksDeleteTempFiles"; game = $false }
    strong = @{ tweaks = "WPFTweaksRestorePoint", "WPFTweaksServices", "WPFTweaksTelemetry", "WPFTweaksConsumerFeatures", "WPFTweaksActivity", "WPFTweaksEndTaskOnTaskbar", "WPFTweaksDeleteTempFiles"; game = $false }
    gaming = @{ tweaks = "WPFTweaksRestorePoint", "WPFTweaksServices", "WPFTweaksTelemetry", "WPFTweaksConsumerFeatures", "WPFTweaksDeliveryOptimization", "WPFTweaksDeleteTempFiles"; game = $true }
}

function Get-NoxProfileFile { Join-Path $winutildir "profile.json" }
function Send-NoxProfile {
    $file = Get-NoxProfileFile
    $name = if (Test-Path -LiteralPath $file) { (Get-Content -LiteralPath $file -Raw | ConvertFrom-Json).name } else { "" }
    Send-Nox @{ t = "profile"; active = "$name" }
}

function Invoke-NoxProfileApply {
    param([string]$Name)
    $wanted = $script:noxProfiles[$Name]
    if (-not $wanted) { return }
    if (Test-Path -LiteralPath (Get-NoxProfileFile)) { Invoke-NoxProfileUndo }
    $ids = @($wanted.tweaks | Where-Object { $sync.configs.tweaks.PSObject.Properties[$_] })
    $gameWasOn = Test-Path -LiteralPath (Get-NoxBackupPath)
    $plan = Get-NoxPowerPlan
    @{ name = $Name; tweaks = $ids; game = ($wanted.game -and -not $gameWasOn); plan = $plan } | ConvertTo-Json | Set-Content -LiteralPath (Get-NoxProfileFile) -Encoding UTF8
    $sync.selectedTweaks = $ids
    $sync.WPFchangedns = [pscustomobject]@{ text = "Default" }
    Invoke-WPFtweaksbutton
    if ($wanted.game) { Enable-NoxGameMode }
    else {
        powercfg.exe /setactive 8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c 2>$null
        if ($LASTEXITCODE -ne 0) { Add-NoxReport (Get-NoxText "This PC has no High performance power plan." "جهازك ما فيه خطة طاقة (أداء عالي).") }
    }
    Add-NoxReport (Get-NoxText "Profile applied. Restart the PC once." "انطبّق البروفايل. أعد تشغيل الجهاز مرة.")
    Send-NoxProfile
}

function Invoke-NoxProfileUndo {
    $file = Get-NoxProfileFile
    if (-not (Test-Path -LiteralPath $file)) { return }
    $state = Get-Content -LiteralPath $file -Raw | ConvertFrom-Json
    $sync.selectedTweaks = @($state.tweaks | Where-Object { "WPFTweaksRestorePoint", "WPFTweaksDeleteTempFiles" -notcontains $_ })
    Invoke-WPFundoall
    if ($state.game) { Disable-NoxGameMode }
    if ("$($state.plan)" -match '^[0-9a-f-]{36}$') { powercfg.exe /setactive $state.plan 2>$null }
    Remove-Item -LiteralPath $file -Force
    Send-NoxProfile
}

# ------------------------------------------------------------- check the PC and suggest settings
function Get-NoxAdviceData {
    $system = Get-CimInstance Win32_ComputerSystem
    $cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
    $ram = [math]::Round($system.TotalPhysicalMemory / 1GB)
    $gpus = @(Get-CimInstance Win32_VideoController | ForEach-Object { "$($_.Name)" })
    $dedicated = [bool]($gpus -match 'NVIDIA|GeForce|Quadro|Radeon RX|Radeon Pro|Arc ')
    $laptop = [bool](Get-CimInstance Win32_Battery -ErrorAction SilentlyContinue)
    $disk = try { "$((Get-Partition -DriveLetter $env:SystemDrive[0] | Get-Disk | Get-PhysicalDisk).MediaType)" } catch { "" }
    $volume = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$($env:SystemDrive)'"
    $free = if ($volume.Size) { [int](100 * [double]$volume.FreeSpace / [double]$volume.Size) } else { 100 }
    $startup = @(Get-NoxStartupItems | Where-Object Enabled).Count
    $suggested = if ($ram -le 8 -or $cpu.NumberOfLogicalProcessors -le 4 -or $disk -eq "HDD") { "weak" } elseif ($dedicated) { "gaming" } else { "strong" }
    $facts = @(
        "$($cpu.Name.Trim())  ($($cpu.NumberOfCores) / $($cpu.NumberOfLogicalProcessors))"
        "RAM: $ram GB"
        "GPU: $($gpus -join ' + ')"
        "$(Get-NoxText 'System disk' 'قرص النظام'): $(if ($disk) { $disk } else { '?' }) - $free% $(Get-NoxText 'free' 'فاضي')"
    )
    $tips = New-Object System.Collections.ArrayList
    if ($ram -le 8) { [void]$tips.Add((Get-NoxText "8 GB or less: closing background programs matters; more RAM would help." "الرام 8 جيجا أو أقل: سكّر برامج الخلفية، وزيادة الرام بتفرق.")) }
    if ($disk -eq "HDD") { [void]$tips.Add((Get-NoxText "Windows is on a hard disk. An SSD is the biggest upgrade you can make." "الويندوز على هارد عادي. تركيب SSD أكبر فرق ممكن تعمله.")) }
    if ($free -lt 15) { [void]$tips.Add((Get-NoxText "Little free space: run Cleanup and check Storage." "المساحة الفاضية قليلة: شغّل التنظيف وشوف التخزين.")) }
    if ($startup -gt 8) { [void]$tips.Add((Get-NoxText "$startup programs start with Windows. Switch some off in Game mode page." "$startup برنامج بيشتغلوا مع الويندوز. طفّي اللي ما بدك من صفحة وضع الألعاب.")) }
    if ($laptop) { [void]$tips.Add((Get-NoxText "Laptop: high performance drains the battery faster." "لابتوب: الأداء العالي بيخلّص البطارية أسرع.")) }
    return @{ profile = $suggested; facts = $facts; tips = @($tips); startup = $startup; free = $free }
}

function Invoke-NoxAdvice {
    $a = Get-NoxAdviceData
    Send-Nox @{ t = "advice"; profile = $a.profile; facts = $a.facts; tips = $a.tips }
}
