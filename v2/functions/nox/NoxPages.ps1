# NOX pages: language, navigation, task manager, uninstaller and storage views.
# The task manager, uninstaller and disk views are NOX's own code.

function Get-NoxText {
    param([string]$En, [string]$Ar)
    if ($sync.lang -eq "en") { $En } else { $Ar }
}

function Get-NoxTranslation {
    # Translates one visible string. Unknown text is returned unchanged.
    param([string]$Text, [hashtable]$Map)
    if ([string]::IsNullOrWhiteSpace($Text)) { return $Text }
    $prefix = ""
    $body = $Text.Trim()
    # collapsible category headers carry a "- " or "+ " marker
    if ($body -cmatch '^([+-] )(.+)$') { $prefix = $Matches[1]; $body = $Matches[2] }
    if ($Map.ContainsKey($body)) { return "$prefix$($Map[$body])" }
    return $Text
}

function Get-NoxLanguageMap {
    param([string]$Language)
    $map = @{}
    foreach ($entry in $sync.configs.lang.PSObject.Properties) {
        if ($Language -eq "en") { $map[[string]$entry.Value] = $entry.Name } else { $map[$entry.Name] = [string]$entry.Value }
    }
    return $map
}

function Set-NoxElementLanguage {
    param($Node, [hashtable]$Map)
    # combo box items are read back by name in other places, so they stay as they are
    if ($Node -is [System.Windows.Controls.ComboBoxItem]) { return }
    if ($Node -is [System.Windows.Controls.TextBlock]) {
        if ($Node.Inlines.Count -le 1 -and $Node.Text) {
            $new = Get-NoxTranslation $Node.Text $Map
            if ($new -cne $Node.Text) { $Node.Text = $new }
        }
    } elseif ($Node -is [System.Windows.Controls.ContentControl] -and $Node.Content -is [string]) {
        $new = Get-NoxTranslation $Node.Content $Map
        if ($new -cne $Node.Content) { $Node.Content = $new }
    }
    if ($Node -is [System.Windows.Controls.HeaderedItemsControl] -and $Node.Header -is [string]) {
        $new = Get-NoxTranslation $Node.Header $Map
        if ($new -cne $Node.Header) { $Node.Header = $new }
    }
    foreach ($child in [System.Windows.LogicalTreeHelper]::GetChildren($Node)) {
        if ($child -is [System.Windows.DependencyObject]) { Set-NoxElementLanguage $child $Map }
    }
}

function Set-NoxLanguage {
    param([string]$Language, $Root)
    $sync.lang = $Language
    if (-not $Root) {
        $Root = $sync.Form
        $sync.WPFMainGrid.FlowDirection = if ($Language -eq "ar") { "RightToLeft" } else { "LeftToRight" }
    }
    Set-NoxElementLanguage $Root (Get-NoxLanguageMap $Language)
}

function Get-NoxSavedLanguage {
    $file = Join-Path $sync.winutildir "language.txt"
    if ((Test-Path -LiteralPath $file) -and (Get-Content -LiteralPath $file -TotalCount 1) -eq "en") { return "en" }
    return "ar"
}

function Switch-NoxLanguage {
    $language = if ($sync.lang -eq "en") { "ar" } else { "en" }
    Set-NoxLanguage -Language $language
    try {
        Set-Content -LiteralPath (Join-Path $sync.winutildir "language.txt") -Value $language -ErrorAction Stop
    } catch {
        Write-WinUtilLog -Level "WARN" -Component "NOX" -Message "Could not remember the language: $($_.Exception.Message)"
    }
    Update-NoxPage -Number $sync.noxPage
}

function Update-NoxPage {
    # Called whenever a page is opened
    param([int]$Number)
    $sync.noxPage = $Number
    # pages 8 to 11 and 14 write to the activity box
    $sync.WPFNoxReport.Visibility = if ($Number -in 8, 9, 10, 11, 14) { "Visible" } else { "Collapsed" }
    switch ($Number) {
        7 { Start-NoxDashboard }
        11 { Update-NoxStartupList }
        12 { Update-NoxTaskList }
        13 { Update-NoxAppList }
    }
    $item = $sync.WPFTabNav.Items[$Number - 1]
    if ($item) { Set-NoxLanguage -Language $sync.lang -Root $item }
}

function Add-NoxRow {
    param($List, [string]$Text, $Tag, [string]$Detail, [string]$IconPath, [switch]$WithIcon)
    $row = New-Object System.Windows.Controls.ListBoxItem
    if ($WithIcon) {
        $row.Content = New-NoxRowContent -Title $Text -Detail $Detail -Image (Get-NoxIcon $IconPath)
    } else {
        $row.Content = $Text
    }
    $row.Tag = $Tag
    $null = $List.Items.Add($row)
}

# ---------------------------------------------------------------- task manager

function Test-NoxProtectedProcess {
    # Ending any of these crashes or logs off Windows
    param([string]$Name, [int]$Id)
    return ($Id -le 4) -or ($Id -eq $PID) -or ($Name -in "System", "Idle", "Registry", "smss", "csrss", "wininit", "winlogon", "services", "lsass", "svchost", "fontdrvhost", "dwm", "Memory Compression")
}

function Update-NoxTaskList {
    $filter = [string]$sync.WPFNoxTaskFilter.Text
    $sync.WPFNoxTaskList.Items.Clear()
    $processes = @(Get-Process | Where-Object { -not $filter -or $_.ProcessName.IndexOf($filter, [StringComparison]::OrdinalIgnoreCase) -ge 0 } | Sort-Object WorkingSet64 -Descending)
    foreach ($process in $processes) {
        Add-NoxRow $sync.WPFNoxTaskList $process.ProcessName $process -Detail ("{0:N0} MB   PID {1}" -f ($process.WorkingSet64 / 1MB), $process.Id) -IconPath $process.Path -WithIcon
    }
}

function Stop-NoxSelectedProcess {
    $chosen = @($sync.WPFNoxTaskList.SelectedItems | ForEach-Object { $_.Tag } | Where-Object { -not (Test-NoxProtectedProcess -Name $_.ProcessName -Id $_.Id) })
    if ($chosen.Count -eq 0) { return }
    $names = ($chosen | ForEach-Object { $_.ProcessName } | Select-Object -Unique) -join ", "
    $answer = Show-WinUtilMessage -Title "NOX" -Button "YesNo" -Icon "Warning" -Message "$(Get-NoxText 'End these programs? Unsaved work is lost.' 'إنهاء هاي البرامج؟ الشغل غير المحفوظ بيضيع.')`n$names"
    if ("$answer" -ne "Yes") { return }
    foreach ($process in $chosen) {
        try { Stop-Process -InputObject $process -Force -ErrorAction Stop } catch { Write-WinUtilLog -Level "WARN" -Component "NOX" -Message "Could not end $($process.ProcessName): $($_.Exception.Message)" }
    }
    Update-NoxTaskList
}

# ---------------------------------------------------------------- uninstaller

function Get-NoxInstalledApps {
    $keys = @(
        "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*"
        "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*"
        "HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*"
    )
    Get-ItemProperty -Path $keys -ErrorAction SilentlyContinue |
        Where-Object { $_.DisplayName -and $_.UninstallString -and $_.SystemComponent -ne 1 -and -not $_.ParentKeyName } |
        Sort-Object DisplayName -Unique
}

function Get-NoxUninstallCommand {
    param([string]$UninstallString)
    # "msiexec /I{guid}" opens the repair dialog, /X removes
    return ($UninstallString -replace '(?i)(msiexec(\.exe)?"?\s+)/I\s*\{', '$1/X{')
}

function Update-NoxAppList {
    $filter = [string]$sync.WPFNoxAppFilter.Text
    $sync.WPFNoxAppList.Items.Clear()
    foreach ($app in @(Get-NoxInstalledApps)) {
        if ($filter -and $app.DisplayName.IndexOf($filter, [StringComparison]::OrdinalIgnoreCase) -lt 0) { continue }
        $size = if ($app.EstimatedSize) { "   {0:N0} MB" -f ($app.EstimatedSize / 1KB) } else { "" }
        Add-NoxRow $sync.WPFNoxAppList $app.DisplayName $app -Detail "$($app.DisplayVersion)$size" -IconPath (Get-NoxAppIconPath $app) -WithIcon
    }
}

function Uninstall-NoxSelectedApp {
    $row = $sync.WPFNoxAppList.SelectedItem
    if (-not $row) { return }
    $command = Get-NoxUninstallCommand $row.Tag.UninstallString
    # the exact command is shown because it comes from the registry and will run as administrator
    $answer = Show-WinUtilMessage -Title "NOX" -Button "YesNo" -Icon "Warning" -Message "$(Get-NoxText 'Uninstall this program?' 'بدك تحذف هذا البرنامج؟')`n$($row.Tag.DisplayName)`n`n$command"
    if ("$answer" -ne "Yes") { return }
    Start-Process -FilePath "cmd.exe" -ArgumentList "/c `"$command`"" -WindowStyle Hidden
}

# ---------------------------------------------------------------- storage

function Show-NoxLargeItems {
    $result = Get-NoxLargeItems
    $rows = @(
        foreach ($folder in $result.Folders) { @{ Text = "{0,8:N2} GB   [{1}]" -f ($folder.Value / 1GB), $folder.Key; Path = Join-Path $env:USERPROFILE $folder.Key } }
        foreach ($file in $result.Files) { @{ Text = "{0,8:N2} GB   {1}" -f ($file.Length / 1GB), $file.FullName; Path = $file.FullName } }
    )
    Invoke-WPFUIThread -Parameters @{ Rows = $rows } -ScriptBlock {
        param($Rows)
        $sync.WPFNoxSpaceList.Items.Clear()
        foreach ($entry in $Rows) { Add-NoxRow $sync.WPFNoxSpaceList $entry.Text $entry.Path }
    }
    Add-NoxReport (Get-NoxText "Done. NOX deletes nothing here." "خلص. NOX ما بيحذف شي من هون.")
}

function Open-NoxSelectedPath {
    $row = $sync.WPFNoxSpaceList.SelectedItem
    if ($row) { Start-Process -FilePath "explorer.exe" -ArgumentList "/select,`"$($row.Tag)`"" }
}
