# How NOX presents itself to Windows: no console window, its own icon and a desktop shortcut.

function Hide-NoxConsole {
    try {
        if (-not ("NoxNative.Window" -as [type])) {
            Add-Type -Namespace NoxNative -Name Window -MemberDefinition @'
[DllImport("kernel32.dll")] public static extern System.IntPtr GetConsoleWindow();
[DllImport("user32.dll")] public static extern bool ShowWindow(System.IntPtr handle, int command);
'@
        }
        $handle = [NoxNative.Window]::GetConsoleWindow()
        if ($handle -ne [IntPtr]::Zero) { $null = [NoxNative.Window]::ShowWindow($handle, 0) }
    } catch {
        Write-WinUtilLog -Level "WARN" -Message "Could not hide the console: $($_.Exception.Message)"
    }
}

function Get-NoxIconFile {
    if (-not $sync.ScriptPath) { return $null }
    $file = Join-Path (Split-Path -Parent $sync.ScriptPath) "NOX.ico"
    if (Test-Path -LiteralPath $file) { return $file }
    return $null
}

function Get-NoxShortcutArguments {
    param([Parameter(Mandatory)][string]$ScriptPath)
    return "powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$ScriptPath`""
}

function Install-NoxShortcut {
    # Creates the desktop icon once. If the person deletes it, it stays deleted.
    $icon = Get-NoxIconFile
    if (-not $icon) { return }
    try {
        $link = Join-Path ([Environment]::GetFolderPath("Desktop")) "NOX.lnk"
        $marker = Join-Path $sync.winutildir "shortcut.created"
        if (-not (Test-Path -LiteralPath $link) -and (Test-Path -LiteralPath $marker)) { return }
        $shell = New-Object -ComObject WScript.Shell
        $shortcut = $shell.CreateShortcut($link)
        $shortcut.TargetPath = Join-Path $env:SystemRoot "System32\conhost.exe"
        $shortcut.Arguments = Get-NoxShortcutArguments -ScriptPath $sync.ScriptPath
        $shortcut.WorkingDirectory = Split-Path -Parent $sync.ScriptPath
        $shortcut.IconLocation = "$icon,0"
        $shortcut.WindowStyle = 7
        $shortcut.Description = "NOX Control Center"
        $shortcut.Save()
        # the "Run as administrator" flag of a shortcut file
        $bytes = [IO.File]::ReadAllBytes($link)
        $bytes[0x15] = $bytes[0x15] -bor 0x20
        [IO.File]::WriteAllBytes($link, $bytes)
        Set-Content -LiteralPath $marker -Value $sync.ScriptPath
    } catch {
        Write-WinUtilLog -Level "WARN" -Message "Could not create the desktop shortcut: $($_.Exception.Message)"
    }
}

function Set-NoxWindowIcon {
    $icon = Get-NoxIconFile
    if (-not $icon) { return }
    try {
        $sync.Form.Icon = [System.Windows.Media.Imaging.BitmapFrame]::Create([uri]$icon)
    } catch {
        Write-WinUtilLog -Level "WARN" -Message "Could not set the window icon: $($_.Exception.Message)"
    }
}

function Show-NoxStartError {
    # The console is hidden, so a failed start has to say so in a window
    try {
        Add-Type -AssemblyName PresentationFramework
        $null = [System.Windows.MessageBox]::Show("NOX could not start.`n`nLog: $($sync.logPath)", "NOX", "OK", "Error")
    } catch {
        Write-Host "NOX could not start. Log: $($sync.logPath)"
    }
}
