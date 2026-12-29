# ------------------------------------------------------------- processor and graphics temperatures
# Windows does not give the processor temperature by itself. It takes the open source
# LibreHardwareMonitor library (MPL-2.0) and the PawnIO driver. Both are fetched only after
# the user agrees, at fixed versions, and every file is checked against its known hash.
$script:noxSensorPackages = @(
    "librehardwaremonitorlib|0.9.6|60db5e0d9135f4658b385cae139d3b9eaeac0a8e867d322d20b5dbe4c4039197"
    "diskinfotoolkit|1.1.2|a997f0b3701e20b2ab9296e07ee4f74f877e75015277fb6bd314ade1e2c4db13"
    "blacksharp.core|1.0.7|4f713fe18ee7c85a7c49f28309adaa815714333326aa81fd4d4a81619ecaa0ab"
    "system.memory|4.6.3|26078aeb758c9ae985e8bf851f973026061da6a5eb4837204d0c2d2204c72955"
    "system.buffers|4.6.1|b00451e91d016fbec091ad1e361f3a7015e1d91d4047f7e48a74455b2a673d79"
    "system.numerics.vectors|4.6.1|2bc500a86dcb02f2032d6d877f9e2d6e9e4a79080e57239b4198679d4031f2c7"
    "system.runtime.compilerservices.unsafe|6.1.2|5f6a7f53af3465f92beb6da873ebe0e496206c313313b98badee4355a6b25937"
    "hidsharp|2.6.4|cf55d4b4d7b42dc1d8496b7b592ba00d1ecd48a70bc07bd8dabd3e9976d108e7"
    "ramspdtoolkit-ndd|1.4.2|57c893824a68c71538055f242586616d4205a671c300897c21b2a6f88270ce64"
    "system.threading.accesscontrol|10.0.3|9f4f28238e13c6cc47b789a4a1d5647997747594dfcfd45c1526f9b671cde073"
    "system.security.accesscontrol|6.0.0|a8ec961016cdaf7123c92f9eb451bcff331bb8f8c0f8ef9d8bbd7b24ff42c728"
    "system.security.principal.windows|5.0.0|081390c25f6f78592b28ada853c24514488a221fe9f9a24efaaf5373643ff3d6"
)
$script:noxComputer = $null

# Program Files is writable by administrators only, so the elevated engine can trust what it loads
function Get-NoxSensorFolder { Join-Path $env:ProgramFiles "NOX\sensors" }

function Test-NoxSensorFiles { Test-Path -LiteralPath (Join-Path (Get-NoxSensorFolder) "ready.txt") }
function Test-NoxPawnIO { [bool](Get-CimInstance Win32_SystemDriver -Filter "Name='PawnIO'" -ErrorAction SilentlyContinue) -or (Test-Path "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\PawnIO") }

function Install-NoxSensorFiles {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $folder = Get-NoxSensorFolder
    New-Item -ItemType Directory -Path $folder -Force | Out-Null
    foreach ($line in $script:noxSensorPackages) {
        $name, $version, $hash = $line.Split("|")
        Step-WinUtilJob -Status (Get-NoxText "Downloading $name..." "عم ننزّل $name...")
        $package = Join-Path $folder "$name.zip"
        Invoke-WebRequest -UseBasicParsing -Uri "https://api.nuget.org/v3-flatcontainer/$name/$version/$name.$version.nupkg" -OutFile $package
        if ((Get-FileHash -LiteralPath $package -Algorithm SHA256).Hash -ne $hash) { Remove-Item -LiteralPath $package -Force; throw "$name $version did not match its expected hash" }
        $zip = [IO.Compression.ZipFile]::OpenRead($package)
        try {
            foreach ($target in "runtimes/win-x64/lib/net472", "lib/net472", "lib/net462", "lib/net461", "lib/netstandard2.0") {
                $files = @($zip.Entries | Where-Object { $_.FullName -like "$target/*.dll" })
                if ($files.Count) {
                    foreach ($file in $files) { [IO.Compression.ZipFileExtensions]::ExtractToFile($file, (Join-Path $folder $file.Name), $true) }
                    break
                }
            }
        } finally { $zip.Dispose() }
        Remove-Item -LiteralPath $package -Force
    }
    Set-Content -LiteralPath (Join-Path $folder "ready.txt") -Value "0.9.6"
}

function Open-NoxSensors {
    if ($script:noxComputer) { return }
    # the packages ask for slightly different versions of each other: hand out whatever is loaded
    $resolve = [ResolveEventHandler] {
        param($source, $request)
        $short = $request.Name.Split(",")[0]
        $loaded = [AppDomain]::CurrentDomain.GetAssemblies() | Where-Object { $_.GetName().Name -eq $short } | Select-Object -First 1
        if ($loaded) { return $loaded }
        if ($short -eq "System.Management") { return [Reflection.Assembly]::LoadWithPartialName($short) }
        $null
    }
    [AppDomain]::CurrentDomain.add_AssemblyResolve($resolve)
    foreach ($file in Get-ChildItem -LiteralPath (Get-NoxSensorFolder) -Filter *.dll) { try { [void][Reflection.Assembly]::LoadFrom($file.FullName) } catch { $null = $_ } }
    $computer = New-Object LibreHardwareMonitor.Hardware.Computer
    $computer.IsCpuEnabled = $true
    $computer.IsGpuEnabled = $true
    $computer.Open()
    $script:noxComputer = $computer
}

function Get-NoxTemperature {
    param($Hardware, [string]$Prefer)
    $sensors = @($Hardware | ForEach-Object { $_.Update(); $_.Sensors } | Where-Object { "$($_.SensorType)" -eq "Temperature" -and $_.Value -gt 0 -and $_.Value -lt 130 })
    if (-not $sensors.Count) { return $null }
    $best = $sensors | Where-Object { $_.Name -match $Prefer } | Select-Object -First 1
    if (-not $best) { $best = $sensors | Sort-Object Value -Descending | Select-Object -First 1 }
    [int][math]::Round($best.Value)
}

function Get-NoxTemperatureReadings {
    $state = "ok"; $cpu = $null; $gpu = $null
    if (-not (Test-NoxSensorFiles)) { $state = "missing" }
    else {
        Open-NoxSensors
        $cpu = Get-NoxTemperature @($script:noxComputer.Hardware | Where-Object { "$($_.HardwareType)" -eq "Cpu" }) 'Tctl|Tdie|Package|Core Average'
        $gpu = Get-NoxTemperature @($script:noxComputer.Hardware | Where-Object { "$($_.HardwareType)" -like "Gpu*" }) 'GPU Core'
        if ($null -eq $cpu -and -not (Test-NoxPawnIO)) { $state = "nodriver" }
    }
    @{ state = $state; cpu = $cpu; gpu = $gpu }
}

function Send-NoxTemperatures {
    $r = Get-NoxTemperatureReadings
    Send-Nox @{ t = "temps"; state = $r.state; cpu = $r.cpu; gpu = $r.gpu }
}

function Enable-NoxSensors {
    if ((Show-WinUtilMessage -Button "YesNo" -Message (Get-NoxText "To read the processor temperature NOX downloads two free tools: LibreHardwareMonitor (from nuget.org) and the PawnIO driver (with winget). Some anti-cheat or antivirus programs may object to hardware drivers. Continue?" "لقراءة حرارة المعالج بينزّل NOX أداتين مجانيتين: LibreHardwareMonitor (من nuget.org) وتعريف PawnIO (عن طريق winget). بعض برامج الحماية من الغش أو الأنتي فايروس ممكن تعترض على تعريفات الهاردوير. نكمّل؟")) -ne "Yes") { return }
    if (-not (Test-NoxSensorFiles)) { Install-NoxSensorFiles }
    if (-not (Test-NoxPawnIO)) {
        Step-WinUtilJob -Status (Get-NoxText "Installing the PawnIO driver..." "عم نثبّت تعريف PawnIO...")
        & winget.exe install --id namazso.PawnIO --exact --source winget --silent --accept-package-agreements --accept-source-agreements --disable-interactivity | Out-Host
        if (-not (Test-NoxPawnIO)) { throw (Get-NoxText "The driver was not installed. Install PawnIO from pawnio.eu and try again." "التعريف ما تثبّت. ثبّت PawnIO من pawnio.eu وجرّب كمان مرة.") }
    }
    Add-NoxReport (Get-NoxText "Temperature reading is ready." "قراءة الحرارة جاهزة.")
    Send-NoxTemperatures
}
