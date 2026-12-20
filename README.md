# Keenblade Scoop Bucket

Personal Scoop bucket for Windows packages and portable tools maintained by Hakan Demiralp.

## Add bucket

```powershell
scoop bucket add keenblade https://github.com/hkdemiralp/scoop-hk-bucket
```

## Install packages

```powershell
scoop install keenblade/bettertrumpet
scoop install keenblade/doublecmd-snapshot
scoop install keenblade/omnisshagent
```

## Double Commander add-ons (Windows x64)

```powershell
scoop install keenblade/doublecmd-addons
```

This installs [Edge Viewer](https://github.com/rg-software/wlx-edge-viewer) and [ADBPlugin](https://www.uniqtec.eu/#products) and pulls in `doublecmd-snapshot` when needed. Edge Viewer requires the Microsoft Edge WebView2 Runtime.

[CudaLister](https://github.com/Alexey-T/CudaLister) adds a source-code viewer with syntax highlighting, including for PowerShell scripts.

[csvtab-wlx](https://github.com/little-brother/csvtab-wlx) opens CSV files in a table and detects the delimiter and encoding.

[sqlite-wlx](https://github.com/little-brother/sqlite-wlx) opens SQLite databases for browsing. Editing is disabled by default.

Open and close Double Commander Snapshot once to create its Scoop profile before installing the add-ons. First-install registration backs up `doublecmd.xml` and preserves existing entries. If Scoop reports registration pending, address the reported issue and run the printed retry command. If both user and global Snapshot installations exist, use the intended Scoop root as the retry command's sole `-SnapshotRoots` value.

Updates preserve plugin settings and enabled state. If the Snapshot profile cannot close, close it normally and retry the update. Uninstalling the package keeps its profile entries so reinstalling can reuse them. You can remove those entries through the Double Commander plugin settings.

## Available packages

| Package              | Description                                               | Homepage |
|----------------------|-----------------------------------------------------------|----------|
| `bettertrumpet`      | BetterTrumpet portable package.                           | [GitHub](https://github.com/xammen/BetterTrumpet) |
| `doublecmd-addons` | Edge Viewer, CudaLister, csvtab-wlx, sqlite-wlx, and Android ADB plugins for Double Commander Snapshot. | [Keenblade bucket](https://github.com/hkdemiralp/scoop-hk-bucket) |
| `doublecmd-snapshot` | Double Commander snapshot build with persistent settings. | [SourceForge](https://doublecmd.sourceforge.io/) |
| `omnisshagent`       | SSH agent for Windows with OpenSSH, Pageant, and Cygwin/MSYS2 support. | [GitHub](https://github.com/masahide/OmniSSHAgent) |

## Maintenance

This repository includes helper scripts for maintaining package manifests and locally installed Scoop apps.

See:

```text
docs/maintenance-scripts.md
```

## License

This repository is licensed under the MIT License.

Package manifests may refer to third-party software distributed under their own licenses.
