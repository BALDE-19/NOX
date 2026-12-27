# Deep uninstall: run the program's own uninstaller, then list what it left behind.
# Matching is deliberately strict (exact names, or inside the install folder), so that
# another program's files are never offered.
$script:noxLeftovers = @{}

function Get-NoxNames {
    param($App)
    $name = "$($App.DisplayName)".Trim()
    $short = $name -replace '\s*\((x64|x86|64-bit|32-bit|User)[^)]*\)', '' -replace '\s+(version\s+)?v?\d+(\.\d+)+.*$', ''
    $generic = 'microsoft', 'windows', 'google', 'intel', 'amd', 'nvidia', 'common files', 'temp', 'packages', 'programs', 'update', 'setup', 'data', 'app', 'apps', 'tools', 'games', 'system', 'drivers', 'classes', 'policies', 'wow6432node', 'desktop', 'microsoft shared', 'windows nt'
    @($name, $short.Trim()) | Where-Object { $_.Length -ge 3 -and $generic -notcontains $_.ToLower() -and $_ -notmatch '[\\/:*?"<>|\[\]]' } | Select-Object -Unique
}

function Get-NoxFullPath {
    param([string]$Path)
    if (-not $Path) { return "" }
    $clean = [Environment]::ExpandEnvironmentVariables($Path.Trim().Trim('"'))
    try { if (-not [IO.Path]::IsPathRooted($clean)) { return "" }; [IO.Path]::GetFullPath($clean).TrimEnd('\', '/') } catch { "" }
}

function Test-NoxInside {
    param([string]$Path, [string]$Folder)
    if (-not $Path -or -not $Folder) { return $false }
    ($Path + [IO.Path]::DirectorySeparatorChar).StartsWith($Folder + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)
}

# A folder may go only if it is not a system or shared folder and no other program lives in it
function Test-NoxSafeFolder {
    param([string]$Path, [string[]]$Protected, [string[]]$Others, [string]$Windows)
    if (-not $Path -or $Path -eq [IO.Path]::GetPathRoot($Path).TrimEnd('\', '/')) { return $false }
    if ($Windows -and (Test-NoxInside $Path $Windows)) { return $false }
    foreach ($root in $Protected) { if ($root -and (Test-NoxInside $root $Path)) { return $false } }
    foreach ($other in $Others) { if ($other -and (Test-NoxInside $other $Path)) { return $false } }
    $item = Get-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
    $item -and $item.PSIsContainer -and -not ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)
}

function Find-NoxFolders {
    param($App, [string[]]$Roots, [string[]]$Protected, [string[]]$Others, [string]$Windows)
    $names = @(Get-NoxNames $App)
    $publisher = "$($App.Publisher)".Trim()
    $found = @()
    $location = Get-NoxFullPath "$($App.InstallLocation)"
    if ($location) { $found += $location }
    else {
        # guessed from the icon or uninstaller path, and only if the folder is named like the program
        foreach ($text in "$($App.DisplayIcon)", "$($App.UninstallString)") {
            if ($text -notmatch '^\s*"?([A-Za-z]:\\[^"]+?\.(exe|ico|cmd|bat))' -and $text -notmatch '^\s*"?(/[^"]+?\.(exe|ico|cmd|bat))') { continue }
            $folder = Get-NoxFullPath (Split-Path $Matches[1] -Parent)
            if (-not $folder) { continue }
            $leaf = (Split-Path $folder -Leaf) -replace '[^\p{L}\p{Nd}]', ''
            $like = @($names | ForEach-Object { $_ -replace '[^\p{L}\p{Nd}]', '' })
            if ($leaf.Length -ge 4 -and @($like | Where-Object { $_.Length -ge 4 -and ($_ -like "*$leaf*" -or $leaf -like "*$_*") }).Count) { $found += $folder }
        }
    }
    foreach ($root in $Roots) {
        if (-not $root) { continue }
        foreach ($name in $names) {
            $found += Join-Path $root $name
            if ($publisher -and $publisher -notmatch '[\\/:*?"<>|\[\]]') { $found += Join-Path (Join-Path $root $publisher) $name }
        }
    }
    $found | Where-Object { Test-NoxSafeFolder $_ $Protected $Others $Windows } | Sort-Object -Unique
}

function Find-NoxLeftovers {
    param($App, $Others)
    $env86 = ${env:ProgramFiles(x86)}
    $roots = @($env:ProgramFiles, $env86, $env:ProgramData, $env:LOCALAPPDATA, $env:APPDATA, (Join-Path $env:LOCALAPPDATA "Programs"))
    $protected = $roots + @($env:USERPROFILE, $env:PUBLIC, $env:windir, (Join-Path $env:USERPROFILE "Desktop"), (Join-Path $env:USERPROFILE "Documents"), (Join-Path $env:USERPROFILE "Downloads"), (Join-Path $env:LOCALAPPDATA "NOX"))
    $otherFolders = @($Others | ForEach-Object { Get-NoxFullPath "$($_.InstallLocation)" } | Where-Object { $_ })
    $otherNames = @($Others | ForEach-Object { Get-NoxNames $_ })
    $names = @(Get-NoxNames $App | Where-Object { $otherNames -notcontains $_ })
    $copy = [pscustomobject]@{ DisplayName = $(if ($names.Count) { $App.DisplayName } else { "" }); Publisher = $App.Publisher; InstallLocation = $App.InstallLocation; DisplayIcon = $App.DisplayIcon; UninstallString = $App.UninstallString }
    $rows = New-Object System.Collections.ArrayList
    $folders = @(Find-NoxFolders $copy $roots $protected $otherFolders $env:windir)
    foreach ($folder in $folders) { [void]$rows.Add(@{ kind = "folder"; path = $folder }) }
    $inside = { param($text) foreach ($folder in $folders) { if ($text -and "$text".IndexOf($folder + '\', [StringComparison]::OrdinalIgnoreCase) -ge 0) { return $true } }; $false }

    $menus = @([Environment]::GetFolderPath("Programs"), [Environment]::GetFolderPath("CommonPrograms"), [Environment]::GetFolderPath("Desktop"), [Environment]::GetFolderPath("CommonDesktopDirectory")) | Where-Object { $_ -and (Test-Path -LiteralPath $_) }
    $shell = try { New-Object -ComObject WScript.Shell } catch { $null }
    foreach ($menu in $menus) {
        foreach ($link in Get-ChildItem -LiteralPath $menu -Filter *.lnk -Recurse -File -ErrorAction SilentlyContinue) {
            $target = if ($shell) { try { $shell.CreateShortcut($link.FullName).TargetPath } catch { "" } } else { "" }
            if (($names -contains $link.BaseName) -or (& $inside $target)) { [void]$rows.Add(@{ kind = "shortcut"; path = $link.FullName }) }
        }
    }

    # a start menu folder left empty, or named after the program
    foreach ($menu in [Environment]::GetFolderPath("Programs"), [Environment]::GetFolderPath("CommonPrograms")) {
        if (-not $menu) { continue }
        foreach ($name in $names) {
            $dir = Join-Path $menu $name
            if (Test-Path -LiteralPath $dir -PathType Container) { [void]$rows.Add(@{ kind = "folder"; path = $dir }) }
        }
    }

    $keys = @()
    foreach ($hive in "HKCU:\Software", "HKLM:\SOFTWARE", "HKLM:\SOFTWARE\WOW6432Node") {
        foreach ($name in $names) {
            $keys += "$hive\$name"
            if ($App.Publisher) { $keys += "$hive\$("$($App.Publisher)".Trim())\$name" }
        }
    }
    $keys += "$($App.PSPath)" -replace '^.*?::HKEY_LOCAL_MACHINE', 'HKLM:' -replace '^.*?::HKEY_CURRENT_USER', 'HKCU:'
    foreach ($key in $keys | Sort-Object -Unique) {
        if ($key -match '^HK(LM|CU):\\' -and $key -notmatch '[*?\[\]]' -and (Test-Path -LiteralPath $key)) { [void]$rows.Add(@{ kind = "registry"; path = $key }) }
    }
    foreach ($run in "HKCU:\Software\Microsoft\Windows\CurrentVersion\Run", "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run") {
        $values = Get-ItemProperty -Path $run -ErrorAction SilentlyContinue
        foreach ($value in @($values.PSObject.Properties)) {
            if ($value.Name -notlike "PS*" -and (& $inside $value.Value)) { [void]$rows.Add(@{ kind = "startup"; path = $run; value = $value.Name }) }
        }
    }
    if ($folders.Count) {
        foreach ($service in Get-CimInstance Win32_Service -ErrorAction SilentlyContinue) {
            if (& $inside $service.PathName) { [void]$rows.Add(@{ kind = "service"; path = $service.Name }) }
        }
        foreach ($task in Get-ScheduledTask -ErrorAction SilentlyContinue) {
            if (@($task.Actions | Where-Object { & $inside "$($_.Execute)".Trim('"') }).Count) { [void]$rows.Add(@{ kind = "task"; path = $task.TaskPath; value = $task.TaskName }) }
        }
    }
    $rows
}

function Invoke-NoxDeepUninstall {
    param($Command)
    $all = @(Get-NoxInstalledApps)
    $app = $all | Where-Object { $_.PSPath -eq $Command.id } | Select-Object -First 1
    if (-not $app) { return }
    $run = Get-NoxUninstallCommand $app.UninstallString
    if ((Show-WinUtilMessage -Button "YesNo" -Message "$(Get-NoxText 'Uninstall this program, then look for leftovers?' 'بدك تحذف البرنامج وبعدين ندوّر على بقاياه؟')`n$($app.DisplayName)") -ne "Yes") { return }
    try { Checkpoint-Computer -Description "NOX uninstall" -RestorePointType APPLICATION_UNINSTALL -ErrorAction Stop } catch { Add-NoxReport (Get-NoxText "No restore point was made: $($_.Exception.Message)" "ما انعملت نقطة استعادة: $($_.Exception.Message)") }
    if ($run) {
        Step-WinUtilJob -Status (Get-NoxText "Finish the program's own uninstaller..." "كمّل نافذة الحذف تبعت البرنامج...")
        try { Start-Process -FilePath "cmd.exe" -ArgumentList "/c `"$run`"" -WindowStyle Hidden -Wait } catch { Add-NoxReport $_.Exception.Message }
        Start-Sleep -Seconds 2
    }
    $now = @(Get-NoxInstalledApps)
    if (@($now | Where-Object { $_.PSPath -eq $app.PSPath }).Count) {
        if ((Show-WinUtilMessage -Button "YesNo" -Message (Get-NoxText "The program is still listed. Did the uninstaller fail? Yes removes it by force. No stops here." "البرنامج لسا موجود. إذا الحذف فشل، اختار نعم لنمسحه بالقوة. إذا إنت لغيت الحذف، اختار لا.")) -ne "Yes") { return }
    }
    Step-WinUtilJob -Status (Get-NoxText "Looking for leftovers..." "عم ندوّر على البقايا...")
    $script:noxLeftovers = @{}
    $rows = @(foreach ($row in Find-NoxLeftovers $app @($now | Where-Object { $_.PSPath -ne $app.PSPath })) {
        $id = "$($script:noxLeftovers.Count)"
        $script:noxLeftovers[$id] = $row
        @{ id = $id; kind = $row.kind; name = $(if ($row.value) { "$($row.path)  >  $($row.value)" } else { $row.path }) }
    })
    Send-Nox @{ t = "leftovers"; app = "$($app.DisplayName)"; rows = $rows }
}

# Only what the last scan listed can be removed: the window sends ids, never paths
function Invoke-NoxPurge {
    param($Command)
    $chosen = @($Command.ids | ForEach-Object { $script:noxLeftovers["$_"] } | Where-Object { $_ })
    if (-not $chosen.Count) { return }
    if ((Show-WinUtilMessage -Button "YesNo" -Message (Get-NoxText "Remove $($chosen.Count) leftovers? Files go to the Recycle Bin, registry keys are backed up first." "نمسح $($chosen.Count) من البقايا؟ الملفات بتروح لسلة المحذوفات، والريجستري بينحفظ منه نسخة.")) -ne "Yes") { return }
    Add-Type -AssemblyName Microsoft.VisualBasic
    $backup = Join-Path $winutildir "uninstall-backup\$(Get-Date -Format yyyy-MM-dd_HH-mm-ss)"
    New-Item -ItemType Directory -Path $backup -Force | Out-Null
    $count = 0
    $order = "service", "task", "startup", "shortcut", "folder", "registry"
    foreach ($row in $chosen | Sort-Object { [array]::IndexOf($order, $_.kind) }) {
        try {
            switch ($row.kind) {
                "folder" { if (Test-Path -LiteralPath $row.path) { [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteDirectory($row.path, "OnlyErrorDialogs", "SendToRecycleBin") } }
                "shortcut" { if (Test-Path -LiteralPath $row.path) { [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($row.path, "OnlyErrorDialogs", "SendToRecycleBin") } }
                "registry" {
                    $count++
                    & reg.exe export ($row.path -replace '^(HK..):', '$1') (Join-Path $backup "key$count.reg") /y | Out-Null
                    if ($LASTEXITCODE -ne 0) { throw "backup failed, key kept" }
                    Remove-Item -LiteralPath $row.path -Recurse -Force -ErrorAction Stop
                }
                "startup" {
                    Add-Content -LiteralPath (Join-Path $backup "startup.txt") -Value "$($row.path) | $($row.value) = $((Get-ItemProperty -Path $row.path).($row.value))"
                    Remove-ItemProperty -Path $row.path -Name $row.value -ErrorAction Stop
                }
                "service" { Stop-Service -Name $row.path -Force -ErrorAction SilentlyContinue; & sc.exe delete $row.path | Out-Null; if ($LASTEXITCODE -ne 0) { throw "sc.exe $LASTEXITCODE" } }
                "task" { Unregister-ScheduledTask -TaskPath $row.path -TaskName $row.value -Confirm:$false -ErrorAction Stop }
            }
            Add-NoxReport "$(Get-NoxText 'Removed' 'انمسح'): $($row.path) $($row.value)"
        } catch {
            $script:jobErrors++
            Add-NoxReport "ERROR $($row.path): $($_.Exception.Message)"
        }
    }
    $script:noxLeftovers = @{}
    Send-Nox @{ t = "purged" }
}
