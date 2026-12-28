# ------------------------------------------------------------- game library, background apps and right-click actions
$script:noxGames = @{}

function Get-NoxGamesFile { Join-Path $winutildir "games.json" }
function Get-NoxOwnGames {
    $file = Get-NoxGamesFile
    if (Test-Path -LiteralPath $file) { @(Get-Content -LiteralPath $file -Raw -Encoding UTF8 | ConvertFrom-Json | ForEach-Object { $_ } | Where-Object { $_.path }) }
}
function Save-NoxOwnGames { param($Games) ConvertTo-Json -InputObject @($Games) | Set-Content -LiteralPath (Get-NoxGamesFile) -Encoding UTF8 }

function Find-NoxGameExe {
    param([string]$Folder)
    if (-not $Folder -or -not (Test-Path -LiteralPath $Folder)) { return "" }
    $exe = Get-ChildItem -LiteralPath $Folder -Filter *.exe -File -Recurse -Depth 3 -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -notmatch '(?i)unins|redist|setup|crash|report|helper|cef|launcher_installer|dxsetup|vcredist' } |
        Sort-Object Length -Descending | Select-Object -First 1
    if ($exe) { $exe.FullName } else { "" }
}

function Get-NoxGameLibrary {
    $steam = (Get-ItemProperty "HKCU:\Software\Valve\Steam" -ErrorAction SilentlyContinue).SteamPath
    if (-not $steam) { $steam = (Get-ItemProperty "HKLM:\SOFTWARE\WOW6432Node\Valve\Steam" -ErrorAction SilentlyContinue).InstallPath }
    if ($steam) {
        $steam = $steam -replace '/', '\'
        $libraries = @($steam)
        $vdf = Join-Path $steam "steamapps\libraryfolders.vdf"
        if (Test-Path -LiteralPath $vdf) { $libraries += [regex]::Matches((Get-Content -LiteralPath $vdf -Raw), '"path"\s+"([^"]+)"') | ForEach-Object { $_.Groups[1].Value -replace '\\\\', '\' } }
        foreach ($library in $libraries | Sort-Object -Unique) {
            foreach ($manifest in Get-ChildItem -Path (Join-Path $library "steamapps\appmanifest_*.acf") -ErrorAction SilentlyContinue) {
                $text = Get-Content -LiteralPath $manifest.FullName -Raw -Encoding UTF8
                $appid = if ($text -match '"appid"\s+"(\d+)"') { $Matches[1] } else { "" }
                $name = if ($text -match '"name"\s+"([^"]+)"') { $Matches[1] } else { "" }
                $dir = if ($text -match '"installdir"\s+"([^"]+)"') { Join-Path $library "steamapps\common\$($Matches[1])" } else { "" }
                if ($appid -and $name -and $appid -ne "228980") { @{ key = "steam:$appid"; name = $name; source = "Steam"; folder = $dir; exe = (Find-NoxGameExe $dir); start = "steam://rungameid/$appid" } }
            }
        }
    }
    foreach ($item in Get-ChildItem -Path (Join-Path $env:ProgramData "Epic\EpicGamesLauncher\Data\Manifests\*.item") -ErrorAction SilentlyContinue) {
        $game = Get-Content -LiteralPath $item.FullName -Raw -Encoding UTF8 | ConvertFrom-Json
        if (-not $game.DisplayName -or -not $game.InstallLocation -or -not $game.LaunchExecutable) { continue }
        $exe = Join-Path $game.InstallLocation $game.LaunchExecutable
        @{ key = "epic:$($game.AppName)"; name = "$($game.DisplayName)"; source = "Epic"; folder = "$($game.InstallLocation)"; exe = $exe; start = "com.epicgames.launcher://apps/$($game.AppName)?action=launch&silent=true" }
    }
    foreach ($own in Get-NoxOwnGames) {
        # a shortcut is followed to the program, so its icon and priority are the game's
        $target = "$($own.path)"
        if ($target -like "*.lnk") { try { $target = (New-Object -ComObject WScript.Shell).CreateShortcut($target).TargetPath } catch { $null = $_ } }
        $exe = Get-NoxFullPath $target
        @{ key = "own:$($own.path)"; name = "$($own.name)"; source = ""; folder = $(if ($exe) { Split-Path $exe -Parent } else { "" }); exe = $exe; start = "$($own.path)" }
    }
}

function Get-NoxBackgroundApps {
    $known = 'chrome|msedge|firefox|opera|brave|discord|spotify|steamwebhelper|epicgameslauncher|teams|ms-teams|onedrive|dropbox|telegram|whatsapp|skype|zoom|anydesk|teamviewer|acrobat|adobe|creative cloud|icue|wallpaper32|wallpaper64|utorrent|qbittorrent|obs64|winword|excel|powerpnt|outlook|notepad|phoneexperiencehost|yourphone|widgets|cortana'
    $mine = (Get-Process -Id $PID).SessionId
    Get-Process | Where-Object {
        $_.SessionId -eq $mine -and -not (Test-NoxProtectedProcess -Name $_.ProcessName -Id $_.Id) -and
        @("explorer", "nox", "msedgewebview2", "powershell", "conhost") -notcontains $_.ProcessName -and
        ($_.ProcessName -match "^($known)" -or $_.MainWindowHandle -ne 0)
    } | Group-Object ProcessName | ForEach-Object {
        $first = $_.Group | Where-Object Path | Select-Object -First 1
        @{ id = $_.Name; name = $_.Name; count = $_.Count; mb = [int](($_.Group | Measure-Object WorkingSet64 -Sum).Sum / 1MB); icon = (Get-NoxIconData $first.Path) }
    } | Sort-Object { $_.mb } -Descending
}

function Get-NoxGameChecks {
    $labels = @{ AutoGameModeEnabled = (Get-NoxText "Windows Game Mode" "وضع الألعاب تبع ويندوز"); GameDVR_Enabled = (Get-NoxText "Background recording off" "التسجيل بالخلفية مطفي")
        HwSchMode = (Get-NoxText "GPU scheduling" "جدولة كرت الشاشة"); MouseSpeed = (Get-NoxText "Mouse acceleration off" "تسارع الماوس مطفي") }
    foreach ($setting in Get-NoxGameValues) {
        if (-not $labels[$setting.Name]) { continue }
        $value = (Get-ItemProperty -LiteralPath $setting.Path -ErrorAction SilentlyContinue).($setting.Name)
        @{ name = $labels[$setting.Name]; on = ("$value" -eq "$($setting.Value)") }
    }
    @{ name = (Get-NoxText "High performance power" "خطة طاقة أداء عالي"); on = [bool]((powercfg.exe /getactivescheme) -match '8c5e7fda|e9a42b02|High performance|Ultimate') }
}

function Send-NoxLibrary {
    $script:noxGames = @{}
    $games = @(Get-NoxGameLibrary | Sort-Object { $_.name } | ForEach-Object {
            $script:noxGames[$_.key] = $_
            @{ id = $_.key; name = $_.name; source = $_.source; icon = $(if ($_.exe -and (Test-Path -LiteralPath $_.exe)) { Get-NoxIconData $_.exe } else { "" }) }
        })
    Send-Nox @{ t = "library"; games = $games; apps = @(Get-NoxBackgroundApps); checks = @(Get-NoxGameChecks) }
}

function Add-NoxGame {
    param([string]$Path)
    if (-not $Path) {
        $dialog = New-Object System.Windows.Forms.OpenFileDialog
        $dialog.Filter = "Games (*.exe;*.lnk;*.url)|*.exe;*.lnk;*.url"
        if ($dialog.ShowDialog() -ne "OK") { return }
        $Path = $dialog.FileName
    }
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return }
    $games = @(Get-NoxOwnGames | Where-Object { $_.path -ne $Path })
    Save-NoxOwnGames ($games + [pscustomobject]@{ name = [IO.Path]::GetFileNameWithoutExtension($Path); path = $Path })
    Send-NoxLibrary
}

function Start-NoxGame {
    param([string]$Id)
    $game = $script:noxGames[$Id]
    if (-not $game) { return }
    if (-not (Test-Path -LiteralPath (Get-NoxBackupPath))) { Enable-NoxGameMode; Send-Nox @{ t = "game"; on = $true } }
    Add-NoxReport (Get-NoxText "Starting $($game.name)..." "عم نشغّل $($game.name)...")
    if ($game.start -match '://') { Start-Process $game.start } else { Start-Process -FilePath $game.start -WorkingDirectory $game.folder }
    # raise the priority once the game is running; anti-cheat may refuse, which is fine
    for ($i = 0; $i -lt 45 -and $game.folder; $i++) {
        Start-Sleep -Seconds 2
        $running = @(Get-Process | Where-Object { $_.Path -and (Test-NoxInside $_.Path $game.folder) })
        if ($running.Count) {
            foreach ($process in $running) { try { $process.PriorityClass = "High" } catch { $null = $_ } }
            Add-NoxReport (Get-NoxText "The game got high priority." "اللعبة أخذت أولوية عالية.")
            return
        }
    }
}

function Close-NoxApps {
    param([string[]]$Names)
    $chosen = @(Get-NoxBackgroundApps | Where-Object { $Names -contains $_.id })
    if (-not $chosen.Count) { return }
    if ((Show-WinUtilMessage -Button "YesNo" -Message "$(Get-NoxText 'Close these programs? Unsaved work is lost.' 'نسكّر هاي البرامج؟ الشغل غير المحفوظ بيضيع.')`n$(($chosen | ForEach-Object { $_.name }) -join ', ')") -ne "Yes") { return }
    foreach ($app in $chosen) { Stop-Process -Name $app.id -Force -ErrorAction SilentlyContinue }
    Add-NoxReport (Get-NoxText "Closed $($chosen.Count) programs." "تسكّر $($chosen.Count) برنامج.")
    Start-Sleep -Milliseconds 600
    Send-NoxLibrary
}

function Show-NoxInFolder {
    param([string]$Path)
    if ($Path -and (Test-Path -LiteralPath $Path)) { Start-Process -FilePath "explorer.exe" -ArgumentList "/select,`"$Path`"" }
    else { Add-NoxReport (Get-NoxText "The file location is not known." "مكان الملف مش معروف.") }
}

function Invoke-NoxProcessAction {
    param($Command)
    $process = Get-Process -Id ([int]$Command.id) -ErrorAction SilentlyContinue
    if (-not $process) { return }
    $path = $process.Path
    if ($Command.action -eq "open") { Show-NoxInFolder $path; return }
    if (Test-NoxProtectedProcess -Name $process.ProcessName -Id $process.Id) { Add-NoxReport (Get-NoxText "Windows needs this process." "ويندوز بيحتاج هاي العملية."); return }
    switch ($Command.action) {
        "close" { if (-not $process.CloseMainWindow()) { Add-NoxReport (Get-NoxText "It has no window to close. Use End." "ما إله نافذة تتسكر. استعمل إنهاء.") } }
        "end" {
            if ((Show-WinUtilMessage -Button "YesNo" -Message "$(Get-NoxText 'End this program? Unsaved work is lost.' 'ننهي البرنامج؟ الشغل غير المحفوظ بيضيع.')`n$($process.ProcessName)") -ne "Yes") { return }
            & taskkill.exe /T /F /PID $process.Id | Out-Null
        }
        "delete" {
            if (-not $path -or (Test-NoxInside $path $env:windir)) { Add-NoxReport (Get-NoxText "This file belongs to Windows and is kept." "هاد ملف تبع ويندوز، ما بينمسح."); return }
            # a file of an installed program is removed by uninstalling that program
            $owner = Get-NoxInstalledApps | Where-Object {
                $folder = Get-NoxFullPath "$($_.InstallLocation)"
                if (-not $folder -and "$($_.DisplayIcon)" -match '^\s*"?([A-Za-z]:\\[^",]+)') { $folder = Get-NoxFullPath (Split-Path $Matches[1] -Parent) }
                $folder -and $folder.Length -gt 3 -and -not (Test-NoxInside $folder $env:windir) -and (Test-NoxInside $path $folder)
            } | Select-Object -First 1
            if ($owner) { Stop-Process -Id $process.Id -Force -ErrorAction SilentlyContinue; Invoke-NoxDeepUninstall ([pscustomobject]@{ id = $owner.PSPath }); return }
            if ((Show-WinUtilMessage -Button "YesNo" -Message "$(Get-NoxText 'End it and move its file to the Recycle Bin?' 'ننهيه وننقل ملفه على سلة المحذوفات؟')`n$path") -ne "Yes") { return }
            & taskkill.exe /T /F /PID $process.Id | Out-Null
            Start-Sleep -Milliseconds 800
            Add-Type -AssemblyName Microsoft.VisualBasic
            [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($path, "OnlyErrorDialogs", "SendToRecycleBin")
            Add-NoxReport "$(Get-NoxText 'Removed' 'انمسح'): $path"
        }
    }
}

function Remove-NoxStartup {
    param([string]$Id)
    $item = Get-NoxStartupItems | Where-Object { "$($_.Approved)|$($_.Name)" -eq $Id } | Select-Object -First 1
    if (-not $item) { return }
    if ((Show-WinUtilMessage -Button "YesNo" -Message "$(Get-NoxText 'Remove it from startup? The program itself stays.' 'نشيله من بدء التشغيل؟ البرنامج نفسه بيضل.')`n$($item.Name)") -ne "Yes") { return }
    if ($item.Approved -match 'StartupFolder$') {
        $file = "$($item.Command)".Trim('"')
        Add-Type -AssemblyName Microsoft.VisualBasic
        [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($file, "OnlyErrorDialogs", "SendToRecycleBin")
    } else {
        $run = $item.Approved -replace 'Explorer\\StartupApproved\\Run32$', 'Run' -replace 'Explorer\\StartupApproved\\Run$', 'Run'
        if ($item.Approved -match 'Run32$') { $run = "HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Run" }
        Add-Content -LiteralPath (Join-Path $winutildir "startup-removed.txt") -Value "$run | $($item.Name) = $($item.Command)" -Encoding UTF8
        Remove-ItemProperty -LiteralPath $run -Name $item.Name -ErrorAction Stop
    }
    Add-NoxReport "$(Get-NoxText 'Removed from startup' 'انشال من بدء التشغيل'): $($item.Name)"
}

# ----------------------------------------------------- hide game overlays while playing (Xbox/Nvidia/AMD/Discord)
# This only hides the overlay widgets themselves (Win+G bar, GeForce/Radeon overlay, Discord overlay) -
# it never touches Windows Defender, the firewall, Core Isolation or Windows Update. Those stay on.
function Get-NoxOverlayBackupPath { Join-Path (Join-Path $env:ProgramData "NOX") "overlay.json" }
$script:noxOverlayPolicy = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\GameDVR"
$script:noxOverlayProcs = @("GameBar", "GameBarFTServer", "GameBarPresenceWriter", "NVIDIA Share", "nvsphelper64", "nvsphelper32", "RadeonSoftware", "GameOverlayUI")

function Get-NoxDiscordSettingsFiles {
    @("discord", "discordptb", "discordcanary") | ForEach-Object {
        $path = Join-Path $env:APPDATA "$_\settings.json"
        if (Test-Path -LiteralPath $path) { $path }
    }
}

function Set-NoxOverlayHide {
    param([bool]$Off)
    $file = Get-NoxOverlayBackupPath
    $folder = Split-Path -Parent $file
    if (-not (Test-Path -LiteralPath $folder)) { New-Item -ItemType Directory -Path $folder -Force | Out-Null }
    if ($Off) {
        if (-not (Test-Path -LiteralPath $file)) {
            $old = (Get-ItemProperty -Path $script:noxOverlayPolicy -Name AllowGameDVR -ErrorAction SilentlyContinue).AllowGameDVR
            $discord = @(Get-NoxDiscordSettingsFiles | ForEach-Object {
                $text = Get-Content -LiteralPath $_ -Raw -Encoding UTF8
                @{ Path = $_; Had = ($text -match '"IS_OVERLAY_ENABLED"\s*:\s*(true|false)'); Value = if ($Matches) { $Matches[1] } else { $null } }
            })
            @{ AllowGameDVR = $old; Discord = @($discord) } | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $file -Encoding UTF8
        }
        if (-not (Test-Path -LiteralPath $script:noxOverlayPolicy)) { New-Item -Path $script:noxOverlayPolicy -Force | Out-Null }
        New-ItemProperty -Path $script:noxOverlayPolicy -Name AllowGameDVR -PropertyType DWord -Value 0 -Force | Out-Null
        foreach ($settingsFile in Get-NoxDiscordSettingsFiles) {
            $text = Get-Content -LiteralPath $settingsFile -Raw -Encoding UTF8
            if ($text -match '"IS_OVERLAY_ENABLED"\s*:\s*(true|false)') {
                $text = $text -replace '"IS_OVERLAY_ENABLED"\s*:\s*(true|false)', '"IS_OVERLAY_ENABLED": false'
            } else {
                $text = $text -replace '^\{', '{"IS_OVERLAY_ENABLED": false, '
            }
            Set-Content -LiteralPath $settingsFile -Value $text -Encoding UTF8
        }
        foreach ($name in $script:noxOverlayProcs) { Get-Process -Name $name -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue }
        Add-NoxReport (Get-NoxText "Game overlays hidden (Xbox Game Bar, Discord). Real-time protection and the firewall are untouched." "اوفرليهات الألعاب مخفية (Xbox Game Bar، Discord). الحماية الفورية والفايروول ما انلمسوا.")
    } else {
        if (Test-Path -LiteralPath $file) {
            $backup = Get-Content -LiteralPath $file -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($null -ne $backup.AllowGameDVR) {
                New-ItemProperty -Path $script:noxOverlayPolicy -Name AllowGameDVR -PropertyType DWord -Value $backup.AllowGameDVR -Force | Out-Null
            } else {
                Remove-ItemProperty -Path $script:noxOverlayPolicy -Name AllowGameDVR -ErrorAction SilentlyContinue
            }
            foreach ($entry in @($backup.Discord)) {
                if (-not (Test-Path -LiteralPath $entry.Path)) { continue }
                $text = Get-Content -LiteralPath $entry.Path -Raw -Encoding UTF8
                if ($entry.Had) {
                    $text = $text -replace '"IS_OVERLAY_ENABLED"\s*:\s*(true|false)', "`"IS_OVERLAY_ENABLED`": $($entry.Value)"
                } else {
                    $text = $text -replace '\s*"IS_OVERLAY_ENABLED"\s*:\s*(true|false),?\s*', ''
                }
                Set-Content -LiteralPath $entry.Path -Value $text -Encoding UTF8
            }
            Remove-Item -LiteralPath $file -Force
        }
        Add-NoxReport (Get-NoxText "Game overlays restored." "رجّعنا اوفرليهات الألعاب متل ما كانت.")
    }
}

function Send-NoxOverlayStatus { Send-Nox @{ t = "overlay"; off = [bool](Test-Path -LiteralPath (Get-NoxOverlayBackupPath)) } }

# ------------------------------------------------------------------------- set display scale to 100% for playing
function Get-NoxScaleBackupPath { Join-Path (Join-Path $env:ProgramData "NOX") "scale.json" }
$script:noxScalePath = "HKCU:\Control Panel\Desktop\WindowMetrics"

function Set-NoxDisplayScale100 {
    $file = Get-NoxScaleBackupPath
    $folder = Split-Path -Parent $file
    if (-not (Test-Path -LiteralPath $folder)) { New-Item -ItemType Directory -Path $folder -Force | Out-Null }
    if (-not (Test-Path -LiteralPath $file)) {
        $old = (Get-ItemProperty -Path $script:noxScalePath -Name AppliedDPI -ErrorAction SilentlyContinue).AppliedDPI
        @{ AppliedDPI = $old } | ConvertTo-Json | Set-Content -LiteralPath $file -Encoding UTF8
    }
    if (-not (Test-Path -LiteralPath $script:noxScalePath)) { New-Item -Path $script:noxScalePath -Force | Out-Null }
    New-ItemProperty -Path $script:noxScalePath -Name AppliedDPI -PropertyType DWord -Value 96 -Force | Out-Null
    Add-NoxReport (Get-NoxText "Display set to 100%. Sign out and back in once for it to show everywhere." "ضبطنا مقياس الشاشة 100%. سجّل خروج ورجوع مرة وحدة عشان يبين بكل مكان.")
}

function Restore-NoxDisplayScale {
    $file = Get-NoxScaleBackupPath
    if (-not (Test-Path -LiteralPath $file)) { Add-NoxReport (Get-NoxText "Display scale was not changed by NOX." "مقياس الشاشة مش متغيّر من NOX."); return }
    $backup = Get-Content -LiteralPath $file -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($null -ne $backup.AppliedDPI) {
        New-ItemProperty -Path $script:noxScalePath -Name AppliedDPI -PropertyType DWord -Value $backup.AppliedDPI -Force | Out-Null
    } else {
        Remove-ItemProperty -Path $script:noxScalePath -Name AppliedDPI -ErrorAction SilentlyContinue
    }
    Remove-Item -LiteralPath $file -Force
    Add-NoxReport (Get-NoxText "Display scale restored. Sign out and back in once for it to show." "رجّعنا مقياس الشاشة متل ما كان. سجّل خروج ورجوع مرة وحدة عشان يبين.")
}

function Send-NoxScaleStatus { Send-Nox @{ t = "scale"; on = [bool](Test-Path -LiteralPath (Get-NoxScaleBackupPath)) } }
