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

This reads the SHA256 digest exposed by GitHub release assets. The script does not download the release zip file.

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

This updates every package defined in `scripts/packages.json`. The manifest updater currently manages `bettertrumpet`, `doublecmd-snapshot`, and `omnisshagent` (AMD64 and ARM64).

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

Review the diff carefully before committing. The update helper only updates manifest files and shows diffs. It does not run Scoop update commands, commit changes, or push to GitHub.

## Update installed Scoop apps

Use this helper to update Scoop apps installed on the current Windows system:

```powershell
.\scripts\update-installed-scoop-apps.ps1
```

This script is different from `update-scoop-manifest.ps1`.

`update-scoop-manifest.ps1` updates bucket manifest files in this repository.
`update-installed-scoop-apps.ps1` updates apps already installed on the local machine.

For managed GUI or tray apps, the script can close the running process before update and restart it afterwards only if it was already running.

Apps managed by the installed-app updater:

```txt
bettertrumpet
super-productivity
```
