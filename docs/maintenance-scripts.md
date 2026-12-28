# Maintenance Scripts

This document explains the local helper scripts used to maintain package manifests in this Scoop bucket.

## Files

```text
scripts/packages.json
scripts/update-scoop-manifest.ps1
```

## Package update configuration

Package update rules are stored in:

```text
scripts/packages.json
```

Each package entry defines:

- `repo`: GitHub repository used for latest release lookup
- `manifest`: Scoop manifest path
- `asset_template`: release asset filename pattern for a single-asset package
- `architecture_asset_templates`: release asset filename patterns keyed by architecture for a multi-architecture package. Use exactly one of these two fields.
- `tag_prefix`: release tag prefix to remove from the version
- `hash_source`: source used for the manifest hash

Current supported hash source:

```text
github_asset_digest
```

This reads the SHA-256 digest exposed by GitHub release assets. The updater uses the release metadata for those downloads.

The `doublecmd-addons` entry points to `scripts/addons/doublecmd-addons.sources.json`. Its `core` entries define the component order and pins for the Scoop manifest and the existing add-on builder. Keep the URL, hash, and extraction directory aligned across the two files.

## Update one package

```powershell
.\scripts\update-scoop-manifest.ps1 bettertrumpet
```

This updates the following fields inside the related Scoop manifest:

- `version`
- `url`
- `hash`

Run `git diff` after the script finishes to review the manifest changes.

## Update all configured packages

```powershell
.\scripts\update-scoop-manifest.ps1 all-packages
```

This checks every package defined in `scripts/packages.json`, including the Double Commander add-on bundle.

## Update Double Commander add-ons

```powershell
.\scripts\update-scoop-manifest.ps1 doublecmd-addons
```

The updater checks each component independently. `github_latest_release` uses an exact asset from a stable GitHub release and its published SHA-256. `archive_text_first_line` downloads the configured publisher ZIP to temporary storage, checks its required files, reads the first-line version, and computes SHA-256 locally.

If one or more verified versions are newer, the updater changes those pins in the source list and the matching manifest URL and hash pairs, then increments the bundle patch version once. If all pins match, both files stay byte-for-byte unchanged. Same-version drift, an ambiguous or failed lookup, and a mismatch between the source list and manifest require review before either file is changed.

## Commit an update

After reviewing the diff:

```powershell
git add bucket/bettertrumpet.json
git commit -m "build(bettertrumpet): update to 3.0.13"
git push
```

## Design note

The update script intentionally does not commit or push changes automatically.

This keeps the update process reviewable and avoids publishing accidental manifest changes.

## Release update workflow

When a new upstream version is released, update the related manifest with the local helper script.

1. Verify the upstream version, the exact release asset and SHA-256 digest for each supported architecture.
2. Review the manifest diff. For a new package, check its shared updater registration, README install command and package table entry. Update this guide if the updater or automation coverage changes.
3. Validate the manifest and updater behavior. For a new package or a change to installation behavior, test installation and launch in a clean Windows environment and record which architectures were tested.
4. Review the complete diff and run `git diff --check`. Commit the related files together when authorized, and verify the remote ref after any authorized push.

### Update one package

```powershell
.\scripts\update-scoop-manifest.ps1 bettertrumpet
git diff -- bucket/bettertrumpet.json
git add bucket/bettertrumpet.json
git commit -m "build(bettertrumpet): update to 3.0.13"
git push
scoop update
scoop update bettertrumpet
```

### Update all configured packages

```powershell
.\scripts\update-scoop-manifest.ps1 all-packages
git diff -- bucket
```

Review the diff carefully before committing. The update helper writes manifest updates and the companion component pins for `doublecmd-addons`, then shows the diff. It does not run Scoop update commands, commit changes, or push to GitHub.

## Update installed Scoop apps

Use this helper to update Scoop apps installed on the current Windows system:

```powershell
.\scripts\update-installed-scoop-apps.ps1
```

This script is different from `update-scoop-manifest.ps1`.

`update-scoop-manifest.ps1` updates bucket manifest files in this repository.
`update-installed-scoop-apps.ps1` updates apps already installed on the local machine.

The installed-app updater attempts to update each outdated package reported by Scoop. For the apps listed below, it also closes a running process before the update and restarts it afterwards if it was running.

Apps configured for automatic stop and restart

```txt
bettertrumpet
super-productivity
```

For Double Commander Snapshot, the helper requests a normal close of the instance using the package's persistent Scoop profile. If it cannot close that instance, it defers the update. If it closed the instance, it requests a restart with the same profile after the update attempt.
