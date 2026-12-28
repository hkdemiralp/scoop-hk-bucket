param(
    [Parameter(Mandatory = $true, Position = 0)]
    [string]$PackageName
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

function Get-OptionalStringProperty {
    param(
        [Parameter(Mandatory)]
        [pscustomobject]$Object,

        [Parameter(Mandatory)]
        [string]$Name,

        [string]$Default = ""
    )

    $property = $Object.PSObject.Properties[$Name]
    if ($null -eq $property -or $null -eq $property.Value) {
        return $Default
    }

    return [string]$property.Value
}

function Resolve-Template {
    param(
        [Parameter(Mandatory)]
        [string]$Template,

        [Parameter(Mandatory)]
        [hashtable]$Values
    )

    $result = $Template
    foreach ($key in $Values.Keys) {
        $result = $result.Replace("{$key}", [string]$Values[$key])
    }

    return $result
}

$RepoRoot = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$ConfigPath = Join-Path $RepoRoot "scripts/packages.json"

if (-not (Test-Path $ConfigPath)) {
    throw "Package config not found: $ConfigPath"
}

$config = Get-Content $ConfigPath -Raw | ConvertFrom-Json

function Get-PackageNames {
    param($ConfigObject)

    $ConfigObject.PSObject.Properties.Name
}


function Get-GitHubRelease([string]$Repo) {
    Invoke-RestMethod -Uri "https://api.github.com/repos/$Repo/releases/latest" -TimeoutSec 30 -Headers @{
        "Accept" = "application/vnd.github+json"
        "User-Agent" = "scoop-hk-bucket-manifest-updater"
    }
}

function Get-GitHubAsset($Release, [string]$AssetName, [string]$Name, [string]$ExpectedUrl, [bool]$AllowMissingDigest) {
    $matches = @($Release.assets | Where-Object { $_.name -ceq $AssetName })
    if ($matches.Count -ne 1) {
        $available = ($Release.assets | ForEach-Object { $_.name }) -join ', '
        throw "Expected one '$AssetName' asset for '$Name', found $($matches.Count). Available assets: $available"
    }

    $url = Get-OptionalStringProperty -Object $matches[0] -Name 'browser_download_url'
    if (-not $url) { throw "Asset '$AssetName' does not include browser_download_url" }
    if ($ExpectedUrl -and $url -cne $ExpectedUrl) {
        throw "Unexpected download URL for '$AssetName': $url"
    }
    $digest = Get-OptionalStringProperty -Object $matches[0] -Name 'digest'
    if (-not $digest -and $AllowMissingDigest -and $ExpectedUrl) {
        $archivePath = [IO.Path]::GetTempFileName()
        try {
            Invoke-WebRequest -Uri $url -OutFile $archivePath -UseBasicParsing -TimeoutSec 60
            $hash = (Get-FileHash -LiteralPath $archivePath -Algorithm SHA256).Hash.ToLowerInvariant()
            return [pscustomobject]@{ Url = $url; Hash = $hash; Evidence = 'locally computed SHA-256' }
        } finally { Remove-Item -LiteralPath $archivePath }
    }
    if ($digest -cnotmatch '\Asha256:[0-9a-fA-F]{64}\z') {
        throw "Missing or invalid digest for '$AssetName': expected 'sha256:' and 64 hexadecimal digits"
    }
    [pscustomobject]@{ Url = $url; Hash = $digest.Substring('sha256:'.Length); Evidence = 'GitHub published SHA-256' }
}

function Get-AddonGitHubAssetName($Source, [string]$Version, [string]$Tag) {
    Resolve-Template -Template $Source.asset_template -Values @{ version = $Version; tag = $Version; raw_tag = $Tag }
}

function Get-AddonCandidate($Source) {
    switch ($Source.version_source.type) {
        'github_latest_release' {
            $release = Get-GitHubRelease $Source.repo
            $tag = [string]$release.tag_name
            $prefix = Get-OptionalStringProperty -Object $Source.version_source -Name 'tag_prefix'
            if ($release.draft -or $release.prerelease -or -not $tag.StartsWith($prefix, [StringComparison]::Ordinal)) {
                throw "Ambiguous release tag '$tag'; expected a stable release with prefix '$prefix'"
            }
            $version = $tag.Substring($prefix.Length)
            if ($version -cnotmatch '\A[0-9]+(?:\.[0-9]+){1,3}\z') { throw "Ambiguous stable version '$version'" }
            $assetName = Get-AddonGitHubAssetName $Source $version $tag
            $expectedUrl = "https://github.com/$($Source.repo)/releases/download/$tag/$assetName"
            $optIn = $Source.version_source.PSObject.Properties['allow_missing_digest']
            $allowMissingDigest = $null -ne $optIn -and $optIn.Value -is [bool] -and $optIn.Value
            $asset = Get-GitHubAsset $release $assetName $Source.name $expectedUrl $allowMissingDigest
            [pscustomobject]@{ Version = $version; Url = $asset.Url; Hash = $asset.Hash; Evidence = $asset.Evidence }
        }
        'archive_text_first_line' {
            $archivePath = [IO.Path]::GetTempFileName()
            try {
                Invoke-WebRequest -Uri $Source.url -OutFile $archivePath -UseBasicParsing -TimeoutSec 60
                Add-Type -AssemblyName System.IO.Compression.FileSystem
                $archive = [IO.Compression.ZipFile]::OpenRead($archivePath)
                try {
                    $versionFile = @($archive.Entries | Where-Object FullName -CEQ $Source.version_source.path)
                    if ($versionFile.Count -ne 1) { throw "Expected one '$($Source.version_source.path)' in the publisher ZIP" }
                    foreach ($path in $Source.required_files) {
                        if (@($archive.Entries | Where-Object FullName -CEQ $path).Count -ne 1) {
                            throw "Missing or ambiguous required file '$path' in the publisher ZIP"
                        }
                    }
                    $reader = [IO.StreamReader]::new($versionFile[0].Open())
                    try { $version = ([string]$reader.ReadLine()).Trim() } finally { $reader.Dispose() }
                    if ($version -cnotmatch '\A[0-9]+(?:\.[0-9]+){1,3}\z') { throw "Ambiguous archive version '$version'" }
                } finally { $archive.Dispose() }
                $hash = (Get-FileHash -LiteralPath $archivePath -Algorithm SHA256).Hash.ToLowerInvariant()
                [pscustomobject]@{ Version = $version; Url = $Source.url; Hash = $hash; Evidence = 'locally computed SHA-256' }
            } finally { Remove-Item -LiteralPath $archivePath }
        }
        default { throw "Unsupported version source '$($Source.version_source.type)'" }
    }
}

function Save-AddonUpdate([string]$ManifestPath, $Manifest, [byte[]]$ManifestBefore,
    [string]$SourcesPath, $SourceList, [byte[]]$SourcesBefore) {
    $token = [guid]::NewGuid().ToString('N')
    $manifestTemp = "$ManifestPath.$token.tmp"
    $sourcesTemp = "$SourcesPath.$token.tmp"
    $sourcesBackup = "$SourcesPath.$token.bak"
    $encoding = [Text.UTF8Encoding]::new($false)
    $mutex = [Threading.Mutex]::new($false, 'ScoopHKBucket.DoubleCmdAddons.Update')
    $locked = $false
    try {
        try { $locked = $mutex.WaitOne(0) } catch [Threading.AbandonedMutexException] { $locked = $true }
        if (-not $locked) { throw 'Another add-on update is writing the component pins. Retry when it finishes.' }
        if ([Convert]::ToBase64String([IO.File]::ReadAllBytes($ManifestPath)) -cne [Convert]::ToBase64String($ManifestBefore) -or
            [Convert]::ToBase64String([IO.File]::ReadAllBytes($SourcesPath)) -cne [Convert]::ToBase64String($SourcesBefore)) {
            throw 'The add-on manifest or component pins changed during discovery. Recheck and retry.'
        }
        [IO.File]::WriteAllText($manifestTemp, ($Manifest | ConvertTo-Json -Depth 30).Replace("`r`n", "`n") + "`n", $encoding)
        [IO.File]::WriteAllText($sourcesTemp, ($SourceList | ConvertTo-Json -Depth 30).Replace("`r`n", "`n") + "`n", $encoding)
        [IO.File]::Replace($sourcesTemp, $SourcesPath, $sourcesBackup)
        try {
            [IO.File]::Replace($manifestTemp, $ManifestPath, [NullString]::Value)
        } catch {
            try { [IO.File]::Replace($sourcesBackup, $SourcesPath, [NullString]::Value) }
            catch { throw "Could not roll back component pins. Original pins are at '$sourcesBackup'. $($_.Exception.Message)" }
            throw
        }
        Remove-Item -LiteralPath $sourcesBackup
    } finally {
        try {
            foreach ($path in @($manifestTemp, $sourcesTemp)) {
                if (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path }
            }
        } finally {
            if ($locked) { $mutex.ReleaseMutex() }
            $mutex.Dispose()
        }
    }
}

function Update-AddonManifest([string]$Name, $PackageConfig) {
    $manifestPath = (Resolve-Path -LiteralPath (Join-Path $RepoRoot $PackageConfig.manifest)).Path
    $sourcesPath = (Resolve-Path -LiteralPath (Join-Path $RepoRoot $PackageConfig.components)).Path
    $manifestBefore = [IO.File]::ReadAllBytes($manifestPath)
    $sourcesBefore = [IO.File]::ReadAllBytes($sourcesPath)
    $manifest = [Text.Encoding]::UTF8.GetString($manifestBefore).TrimStart([char]0xFEFF) | ConvertFrom-Json
    $sourceList = [Text.Encoding]::UTF8.GetString($sourcesBefore).TrimStart([char]0xFEFF) | ConvertFrom-Json
    $sources = @($sourceList.sources | Where-Object status -CEQ 'core')
    $assets = $manifest.architecture.'64bit'
    if ($sourceList.package -cne $Name -or -not $sources.Count -or
        @($sources.name | Select-Object -Unique).Count -ne $sources.Count -or
        @($sources.target_dir | Select-Object -Unique).Count -ne $sources.Count -or
        $assets.url -isnot [array] -or $assets.hash -isnot [array] -or $assets.extract_to -isnot [array] -or
        $assets.url.Count -ne $sources.Count -or $assets.hash.Count -ne $sources.Count -or $assets.extract_to.Count -ne $sources.Count) {
        throw "Manifest/config mismatch for '$Name': expected one ordered URL, hash, and extraction directory per component"
    }
    if ([string]$manifest.version -cnotmatch '\A[0-9]+\.[0-9]+\.[0-9]+\z') { throw "Invalid bundle version '$($manifest.version)'" }
    $oldVersion = [version]$manifest.version

    for ($i = 0; $i -lt $sources.Count; $i++) {
        $source = $sources[$i]
        if ($source.target_dir -cne $assets.extract_to[$i] -or $source.url -cne $assets.url[$i] -or
            $source.hash -ine $assets.hash[$i] -or $source.hash_algorithm -ine 'sha256' -or
            $source.hash -cnotmatch '\A[0-9a-fA-F]{64}\z' -or $source.version -cnotmatch '\A[0-9]+(?:\.[0-9]+){1,3}\z') {
            throw "Manifest/config mismatch for '$($source.name)' at index $i"
        }
        if ($source.version_source.type -eq 'github_latest_release') {
            $tag = (Get-OptionalStringProperty -Object $source.version_source -Name 'tag_prefix') + $source.version
            $assetName = Get-AddonGitHubAssetName $source $source.version $tag
            if ($source.url -cne "https://github.com/$($source.repo)/releases/download/$tag/$assetName") {
                throw "Manifest/config mismatch: pinned version and release URL disagree for '$($source.name)'"
            }
        }
    }

    Write-Host "==> $Name"
    $problems = [Collections.Generic.List[string]]::new()
    $updates = @(for ($i = 0; $i -lt $sources.Count; $i++) {
        $source = $sources[$i]
        try {
            $candidate = Get-AddonCandidate $source
            $comparison = ([version]$candidate.Version).CompareTo([version]$source.version)
            if ($comparison -lt 0) { throw "Upstream version $($candidate.Version) is older than pin $($source.version)" }
            if ($comparison -eq 0 -and ($candidate.Hash -ine $source.hash -or $candidate.Url -cne $source.url)) {
                throw "Same-version URL or hash drift at $($source.version)"
            }
            Write-Host "$($source.name): $($source.version) -> $($candidate.Version) | $($candidate.Evidence): $($candidate.Hash)"
            if ($comparison -gt 0) { [pscustomobject]@{ Index = $i; Candidate = $candidate } }
        } catch {
            $problems.Add("$($source.name): $($_.Exception.Message)")
        }
    })
    if ($problems.Count) { throw ("$Name requires review. " + ($problems -join ' | ')) }
    if (-not $updates.Count) {
        Write-Host "Already up to date: $($PackageConfig.manifest)"
        return
    }

    foreach ($update in $updates) {
        $index = $update.Index
        $candidate = $update.Candidate
        $sources[$index].version = $candidate.Version
        $sources[$index].url = $candidate.Url
        $sources[$index].hash = $candidate.Hash
        $assets.url[$index] = $candidate.Url
        $assets.hash[$index] = $candidate.Hash
    }
    $manifest.version = "$($oldVersion.Major).$($oldVersion.Minor).$($oldVersion.Build + 1)"
    Save-AddonUpdate $manifestPath $manifest $manifestBefore $sourcesPath $sourceList $sourcesBefore
    Write-Host "Updated $($updates.Count) components. Bundle version: $oldVersion -> $($manifest.version)"
}

function Update-ScoopManifest {
    param(
        [string]$Name,
        [object]$PackageConfig
    )

    if (-not $PackageConfig.repo) {
        throw "Package '$Name' is missing 'repo' in packages.json"
    }

    if (-not $PackageConfig.manifest) {
        throw "Package '$Name' is missing 'manifest' in packages.json"
    }

    $assetTemplate = Get-OptionalStringProperty -Object $PackageConfig -Name "asset_template"
    $architectureTemplates = $PackageConfig.PSObject.Properties["architecture_asset_templates"]
    if ([bool]$assetTemplate -eq [bool]$architectureTemplates) {
        throw "Package '$Name' must define exactly one of 'asset_template' and 'architecture_asset_templates' in packages.json"
    }

    $repo = [string]$PackageConfig.repo
    $manifestRelativePath = [string]$PackageConfig.manifest
    $tagPrefix = Get-OptionalStringProperty -Object $PackageConfig -Name "tag_prefix" -Default ""
    $versionTemplate = Get-OptionalStringProperty -Object $PackageConfig -Name "version_template" -Default "{tag}"

    Write-Host "==> $Name"
    Write-Host "Repo: $repo"

    $release = Get-GitHubRelease $repo

    $rawTag = [string]$release.tag_name
    if (-not $rawTag) {
        throw "Latest release for '$repo' does not include tag_name"
    }

    $tag = $rawTag
    if ($tagPrefix -and $tag.StartsWith($tagPrefix)) {
        $tag = $tag.Substring($tagPrefix.Length)
    }

    $version = Resolve-Template -Template $versionTemplate -Values @{
        tag = $tag
        raw_tag = $rawTag
    }

    $manifestPath = Join-Path $RepoRoot $manifestRelativePath
    if (-not (Test-Path $manifestPath)) {
        throw "Manifest not found for '$Name': $manifestPath"
    }

    $manifest = Get-Content $manifestPath -Raw | ConvertFrom-Json

    $oldVersion = [string]$manifest.version

    $targets = if ($architectureTemplates) {
        $templates = $architectureTemplates.Value
        if ($templates -isnot [pscustomobject] -or @($templates.PSObject.Properties).Count -eq 0) {
            throw "Package '$Name' must define a nonempty 'architecture_asset_templates' object in packages.json"
        }
        $architecture = $manifest.PSObject.Properties["architecture"]
        if (-not $architecture -or $architecture.Value -isnot [pscustomobject]) {
            throw "Manifest '$manifestRelativePath' is missing an 'architecture' object"
        }

        foreach ($template in $templates.PSObject.Properties) {
            $entry = $architecture.Value.PSObject.Properties[$template.Name]
            if (-not $entry -or $entry.Value -isnot [pscustomobject]) {
                throw "Manifest '$manifestRelativePath' is missing architecture '$($template.Name)'"
            }
            if ($template.Value -isnot [string] -or [string]::IsNullOrWhiteSpace($template.Value)) {
                throw "Package '$Name' has no asset template for architecture '$($template.Name)'"
            }
            [pscustomobject]@{
                Architecture = $template.Name
                Template = $template.Value
                Entry = $entry.Value
            }
        }
    } else {
        [pscustomobject]@{
            Architecture = $null
            Template = $assetTemplate
            Entry = $manifest
        }
    }

    $changed = $oldVersion -ne $version
    $hashLines = foreach ($target in $targets) {
        $assetName = Resolve-Template -Template $target.Template -Values @{
            tag = $tag
            raw_tag = $rawTag
            version = $version
        }
        $asset = Get-GitHubAsset $release $assetName $Name
        $downloadUrl = $asset.Url
        $hash = $asset.Hash
        if ($target.Entry.url -ne $downloadUrl -or $target.Entry.hash -ne $hash) {
            $target.Entry.url = $downloadUrl
            $target.Entry.hash = $hash
            $changed = $true
        }

        if ($target.Architecture) {
            "Hash ($($target.Architecture)): $hash"
        } else {
            "Hash: $hash"
        }
    }

    if (-not $changed) {
        Write-Host "Already up to date: $manifestRelativePath"
        Write-Host "Version: $version"
        Write-Host ""
        return
    }
    
    $manifest.version = $version
    $json = $manifest | ConvertTo-Json -Depth 20
    [System.IO.File]::WriteAllText(
        (Resolve-Path $manifestPath),
        $json.Replace("`r`n", "`n") + "`n",
        [System.Text.UTF8Encoding]::new($false)
    )

    Write-Host "Updated: $manifestRelativePath"
    Write-Host "Version: $oldVersion -> $version"
    foreach ($hashLine in $hashLines) {
        Write-Host $hashLine
    }
    Write-Host ""
}

if ($PackageName -eq "all-packages") {
    $names = Get-PackageNames -ConfigObject $config
} else {
    $names = @($PackageName)
}

foreach ($name in $names) {
    $packageProperty = $config.PSObject.Properties[$name]

    if (-not $packageProperty) {
        $available = (Get-PackageNames -ConfigObject $config) -join ", "
        throw "Unknown package '$name'. Available packages: $available"
    }

    if ($packageProperty.Value.PSObject.Properties['components']) {
        Update-AddonManifest -Name $name -PackageConfig $packageProperty.Value
    } else {
        Update-ScoopManifest -Name $name -PackageConfig $packageProperty.Value
    }
}

Write-Host "Done."
Write-Host ""
git -C $RepoRoot diff -- bucket scripts
