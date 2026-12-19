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

    $apiUrl = "https://api.github.com/repos/$repo/releases/latest"

    Write-Host "==> $Name"
    Write-Host "Repo: $repo"

    $release = Invoke-RestMethod `
        -Uri $apiUrl `
        -Headers @{
            "Accept" = "application/vnd.github+json"
            "User-Agent" = "scoop-hk-bucket-manifest-updater"
        }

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
        $asset = $release.assets | Where-Object { $_.name -eq $assetName } | Select-Object -First 1
        if (-not $asset) {
            $availableAssets = ($release.assets | ForEach-Object { $_.name }) -join ", "
            throw "Asset '$assetName' not found for '$Name'. Available assets: $availableAssets"
        }

        $downloadUrl = Get-OptionalStringProperty -Object $asset -Name "browser_download_url"
        if (-not $downloadUrl) {
            throw "Asset '$assetName' does not include browser_download_url"
        }

        $digest = Get-OptionalStringProperty -Object $asset -Name "digest"
        if (-not $digest) {
            throw "Asset '$assetName' does not include digest. Cannot update hash from GitHub asset digest."
        }
        if ($digest -cnotmatch '\Asha256:[0-9a-fA-F]{64}\z') {
            throw "Invalid digest for '$assetName': expected 'sha256:' followed by exactly 64 hexadecimal digits"
        }

        $hash = $digest.Substring("sha256:".Length)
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
        $json + "`n",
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

    Update-ScoopManifest -Name $name -PackageConfig $packageProperty.Value
}

Write-Host "Done."
Write-Host ""
git -C $RepoRoot diff -- bucket scripts
