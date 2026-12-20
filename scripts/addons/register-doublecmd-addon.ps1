[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string]$ScoopRoot,
    [string[]]$SnapshotRoots = @($ScoopRoot),
    [ValidateSet('Register', 'Upgrade', 'RegisterCsvtab', 'Close', 'Restart')]
    [string]$Action = 'Register',
    [object]$ClosedProfile,
    [version]$PreviousVersion = '1.0.0'
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Read-ProfileXml([byte[]]$Bytes) {
    $settings = New-Object System.Xml.XmlReaderSettings
    $settings.DtdProcessing = [System.Xml.DtdProcessing]::Prohibit
    $settings.XmlResolver = $null
    $stream = [IO.MemoryStream]::new($Bytes, $false)
    try {
        $reader = [Xml.XmlReader]::Create($stream, $settings)
        try {
            $xml = New-Object System.Xml.XmlDocument
            $xml.PreserveWhitespace = $true
            $xml.XmlResolver = $null
            $xml.Load($reader)
            if (-not $xml.SelectSingleNode('/doublecmd')) { throw 'Expected a doublecmd XML root.' }
            return ,$xml
        } finally { $reader.Dispose() }
    } finally { $stream.Dispose() }
}

function Get-SnapshotProfile {
    $snapshots = @(foreach ($root in ($SnapshotRoots | Where-Object { $_ } | Select-Object -Unique)) {
        $exe = Join-Path $root 'apps\doublecmd-snapshot\current\doublecmd.exe'
        if (Test-Path -LiteralPath $exe -PathType Leaf) {
            [pscustomobject]@{
                Executable = $exe
                Settings = [IO.Path]::GetFullPath((Join-Path $root 'persist\doublecmd-snapshot\settings'))
            }
        }
    })
    if ($snapshots.Count -ne 1) { throw "Expected exactly one Scoop Double Commander Snapshot installation. Found $($snapshots.Count)." }
    $snapshots[0]
}

function Get-TargetProcess($Profile) {
    if (-not (Get-Process -Name doublecmd -ErrorAction SilentlyContinue)) { return }

    $pattern = '(?:^|\s)(?:"--config-dir=([^\"]+)"|--config-dir(?:=|\s+)(?:"([^\"]+)"|(\S+)))(?=\s|$)'
    $appDirectory = Split-Path -Parent (Split-Path -Parent $Profile.Executable)
    foreach ($process in Get-CimInstance Win32_Process -Filter "Name = 'doublecmd.exe'") {
        if (-not $process.ExecutablePath) { throw "Cannot identify Double Commander PID $($process.ProcessId)." }
        $arguments = [regex]::Matches([string]$process.CommandLine, $pattern, 'IgnoreCase')
        $isSnapshot = $process.ExecutablePath.StartsWith($appDirectory + '\', [StringComparison]::OrdinalIgnoreCase)
        if ($arguments.Count -ne 1) {
            if ($isSnapshot) { throw "Cannot identify the profile for Double Commander PID $($process.ProcessId)." }
            continue
        }
        $config = ($arguments[0].Groups | Select-Object -Skip 1 | Where-Object Success).Value
        if (-not [IO.Path]::IsPathRooted($config)) {
            if ($isSnapshot) { throw "Double Commander PID $($process.ProcessId) has a relative profile path." }
            continue
        }
        if ([IO.Path]::GetFullPath($config).TrimEnd('\', '/') -ieq $Profile.Settings) {
            if (-not $isSnapshot) { throw "Double Commander PID $($process.ProcessId) uses the target profile from a different installation." }
            Get-Process -Id $process.ProcessId -ErrorAction SilentlyContinue
        }
    }
}

function Close-SnapshotProfile($Profile) {
    $running = @(Get-TargetProcess $Profile)
    if ($running.Count -gt 1) { throw 'More than one Double Commander instance uses the target profile.' }
    if ($running.Count -eq 0) { return }

    $process = $running[0]
    if (-not $process.CloseMainWindow() -or -not $process.WaitForExit(8000)) {
        throw "Double Commander PID $($process.Id) could not close gracefully. Close its window and retry."
    }
    $Profile
}

function Restart-SnapshotProfile($Profile) {
    if (-not $Profile) { return }
    try {
        if (-not (Test-Path -LiteralPath $Profile.Executable -PathType Leaf)) {
            Write-Warning "Double Commander restart skipped because the executable is unavailable: '$($Profile.Executable)'."
            return
        }
        if (-not (Get-TargetProcess $Profile)) {
            Start-Process -FilePath $Profile.Executable -ArgumentList ('--config-dir="{0}"' -f $Profile.Settings)
        }
    } catch {
        Write-Warning "Could not restart Double Commander with '$($Profile.Settings)'. $($_.Exception.Message)"
    }
}

if ($Action -eq 'Restart') {
    Restart-SnapshotProfile $ClosedProfile
    return
}
if ($Action -eq 'Close') {
    # Scoop calls this from pre_uninstall, before it can unlink current.
    if (Get-Process -Name doublecmd -ErrorAction SilentlyContinue) {
        Close-SnapshotProfile (Get-SnapshotProfile)
    }
    return
}

$current = Join-Path $ScoopRoot 'apps\doublecmd-addons\current'
$addons = @(
    [pscustomobject]@{
        Kind = 'Wlx'
        Name = 'EdgeViewer'
        IntroducedIn = [version]'1.0.0'
        Path = Join-Path $current 'plugins\wlx\edge-viewer\EdgeViewer.wlx64'
        DetectString = 'EXT="MD" | EXT="MARKDOWN"'
    }
    [pscustomobject]@{
        Kind = 'Wfx'
        Name = 'ADBPlugin'
        IntroducedIn = [version]'1.0.0'
        Path = Join-Path $current 'plugins\wfx\adbplugin-windows\ADBPlugin.wfx64'
        DetectString = $null
    }
    [pscustomobject]@{
        Kind = 'Wlx'
        Name = 'CudaLister'
        IntroducedIn = [version]'1.1.0'
        Path = Join-Path $current 'plugins\wlx\cudalister\cudalister.wlx64'
        DetectString = 'EXT="PS1" | EXT="PSM1" | EXT="PSD1" | EXT="PY" | EXT="JS" | EXT="C" | EXT="H" | EXT="CPP" | EXT="HPP"'
    }
    [pscustomobject]@{
        Kind = 'Wlx'
        Name = 'csvtab'
        IntroducedIn = [version]'1.2.0'
        Path = Join-Path $current 'plugins\wlx\csvtab\csvtab.wlx64'
        DetectString = 'EXT="CSV"'
    }
    [pscustomobject]@{
        Kind = 'Wlx'
        Name = 'sqlite-wlx'
        IntroducedIn = [version]'1.3.0'
        Path = Join-Path $current 'plugins\wlx\sqlite-wlx\sqlite-wlx.wlx64'
        DetectString = 'MULTIMEDIA & ([0]="S" & [1]="Q" & [2]="L" & [3]="i" & [4]="t" & [5]="e")'
    }
)
if ($Action -eq 'Upgrade') {
    $addons = @($addons | Where-Object { $_.IntroducedIn -gt $PreviousVersion })
    if (-not $addons.Count) {
        Restart-SnapshotProfile $ClosedProfile
        return
    }
} elseif ($Action -eq 'RegisterCsvtab') {
    $addons = @($addons | Where-Object Name -eq 'csvtab')
}
$retry = Join-Path $current $MyInvocation.MyCommand.Name
$stagedPath = $null

try {
    foreach ($addon in $addons) {
        if (-not (Test-Path -LiteralPath $addon.Path -PathType Leaf)) { throw "Plugin file is missing: $($addon.Path)" }
    }
    $profile = Get-SnapshotProfile
    $xmlPath = Join-Path $profile.Settings 'doublecmd.xml'
    if (-not (Test-Path -LiteralPath $xmlPath -PathType Leaf)) {
        throw "No profile exists at '$xmlPath'. Open and close Double Commander Snapshot once."
    }

    # Closing Double Commander can flush settings. Re-read before editing.
    do {
        $original = [IO.File]::ReadAllBytes($xmlPath)
        $xml = Read-ProfileXml $original
        $plugins = $xml.SelectNodes('/doublecmd/Plugins')
        if ($plugins.Count -gt 1) { throw 'The profile contains ambiguous plugin sections.' }
        $missing = @(foreach ($addon in $addons) {
            $kind = $addon.Kind
            $sections = $xml.SelectNodes("/doublecmd/Plugins/${kind}Plugins")
            if ($sections.Count -gt 1) { throw "The profile contains ambiguous ${kind}Plugins sections." }
            $registered = $false
            foreach ($entry in $xml.SelectNodes("/doublecmd/Plugins/${kind}Plugins/${kind}Plugin")) {
                $entryName = $entry.SelectSingleNode('Name')
                $entryPath = $entry.SelectSingleNode('Path')
                $fileName = if ($entryPath) { [IO.Path]::GetFileNameWithoutExtension($entryPath.InnerText.Replace('/', '\')) }
                if (($entryName -and $entryName.InnerText -ieq $addon.Name) -or $fileName -ieq $addon.Name) {
                    $registered = $true
                    break
                }
            }
            if (-not $registered) { $addon }
        })
        if ($missing.Count -eq 0) {
            Write-Host 'The requested add-ons are already registered. Existing settings were preserved.'
            Restart-SnapshotProfile $ClosedProfile
            return
        }
        $closed = $null
        if (-not $ClosedProfile) {
            $closed = Close-SnapshotProfile $profile
            if ($closed) { $ClosedProfile = $closed }
        }
    } while ($closed)

    $pluginContainer = $plugins.Item(0)
    if (-not $pluginContainer) { $pluginContainer = $xml.DocumentElement.AppendChild($xml.CreateElement('Plugins')) }
    foreach ($addon in $missing) {
        $kind = $addon.Kind
        $section = $pluginContainer.SelectSingleNode("${kind}Plugins")
        if (-not $section) { $section = $pluginContainer.AppendChild($xml.CreateElement("${kind}Plugins")) }
        $node = $xml.CreateElement("${kind}Plugin")
        $node.SetAttribute('Enabled', 'True')
        $node.AppendChild($xml.CreateElement('Name')).InnerText = $addon.Name
        $node.AppendChild($xml.CreateElement('Path')).InnerText = $addon.Path
        if ($addon.DetectString) { $node.AppendChild($xml.CreateElement('DetectString')).InnerText = $addon.DetectString }
        $null = $section.AppendChild($node)
    }

    $stagedPath = "$xmlPath.$([guid]::NewGuid().ToString('N')).tmp"
    $xml.Save($stagedPath)
    $validated = Read-ProfileXml ([IO.File]::ReadAllBytes($stagedPath))
    if ($validated.OuterXml -cne $xml.OuterXml) { throw 'The staged XML differs from the intended profile.' }
    if ((Get-TargetProcess $profile) -or
        [Convert]::ToBase64String([IO.File]::ReadAllBytes($xmlPath)) -cne [Convert]::ToBase64String($original)) {
        throw 'The profile reopened or changed during registration. Close it and retry.'
    }
    $backup = "$xmlPath.$([guid]::NewGuid().ToString('N')).scoop.bak"
    [IO.File]::Copy($xmlPath, $backup, $false)
    [IO.File]::Replace($stagedPath, $xmlPath, [NullString]::Value)
    Write-Host "Registered $($missing.Name -join ', '). Backup: $backup"
    Restart-SnapshotProfile $ClosedProfile
} catch {
    Write-Warning "Double Commander add-on registration is pending. $($_.Exception.Message)"
    $roots = ($SnapshotRoots | ForEach-Object { "'" + $_.Replace("'", "''") + "'" }) -join ', '
    $retryPath = $retry.Replace("'", "''")
    $retryRoot = $ScoopRoot.Replace("'", "''")
    $retryVersion = if ($Action -eq 'Upgrade') { " -PreviousVersion '$PreviousVersion'" } else { '' }
    Write-Host "Retry: & '$retryPath' -ScoopRoot '$retryRoot' -SnapshotRoots @($roots) -Action $Action$retryVersion"
    Restart-SnapshotProfile $ClosedProfile
} finally {
    if ($stagedPath -and (Test-Path -LiteralPath $stagedPath)) { Remove-Item -LiteralPath $stagedPath }
}
