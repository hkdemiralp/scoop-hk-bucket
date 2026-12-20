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

This installs Edge Viewer and ADBPlugin and pulls in `doublecmd-snapshot` when needed. Edge Viewer requires the Microsoft Edge WebView2 Runtime.

Open and close Double Commander Snapshot once to create its Scoop profile before installing the add-ons. First-install registration backs up `doublecmd.xml` and preserves existing entries. If Scoop reports registration pending, address the reported issue and run the printed retry command. If both user and global Snapshot installations exist, use the intended Scoop root as the retry command's sole `-SnapshotRoots` value.

Updates preserve plugin settings and enabled state. If the Snapshot profile cannot close, close it normally and retry the update. Uninstalling the package keeps its profile entries so reinstalling can reuse them. You can remove those entries through the Double Commander plugin settings.

## Available packages

| Package              | Description                                               |
|----------------------|-----------------------------------------------------------|
| `bettertrumpet`      | BetterTrumpet portable package.                           |
| `doublecmd-addons` | Edge Viewer and Android ADB plugins for Double Commander Snapshot. |
| `doublecmd-snapshot` | Double Commander snapshot build with persistent settings. |
| `omnisshagent`       | SSH agent for Windows with OpenSSH, Pageant, and Cygwin/MSYS2 support. |

## Maintenance

This repository includes helper scripts for maintaining package manifests and locally installed Scoop apps.

See:

```text
docs/maintenance-scripts.md
```

## License

This repository is licensed under the MIT License.

Package manifests may refer to third-party software distributed under their own licenses.
