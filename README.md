# Music for QuailCrate

[简体中文](README.CN.md)

Music is a native Windows x64 plugin for QuailCrate. It provides a Music Library app, desktop mini player, playback commands, and tray controls for Bilibili audio and playlists.

## Install

Use QuailCrate `0.1.0-alpha.3` or later. Open **Settings → Plugins → Install from GitHub…** and enter `SuperQuail/quailcrate-music` or a specific Release ZIP URL. Enable **Music** in the plugin list after installation. QuailCrate asks for confirmation because native plugins run with the current Windows user's full permissions.

After enabling it, open **Music Library** from the QuailCrate app window or the tray.

## Build and test

Use Windows x64, PowerShell 7, Node.js 24, pnpm `12.3.4`, and Visual Studio 2022 with the **Desktop development with C++** workload and Windows SDK.

```powershell
pwsh -NoProfile -File .\scripts\build.ps1
pwsh -NoProfile -File .\scripts\test.ps1
```

The build creates `dist/superquail.music.qcplugin.zip` and `dist/superquail.music.qcplugin.zip.sha256`. The tests verify the packaged files and checksum, rebuild the web frontend, and run the BVID/WBI, AAC playback, buffering, and native ABI checks. Playback tests skip when Windows has no audio output device.

Use `-Version 0.2.0` to set the package version for a release. The build reads the default version from `package/manifest.json`. The release workflow uses the version from a pushed `v*` tag.

For local development, exit QuailCrate before replacing an installed DLL. Pass the QuailCrate working directory to `-InstallLocal`, then restart QuailCrate and rescan plugins.

```powershell
pwsh -NoProfile -File .\scripts\build.ps1 -InstallLocal 'C:\Tools\QuailCrate'
```

The development install copies the package to `data/user-plugins/superquail.music` under the supplied directory. The native DLL uses the data directory supplied by QuailCrate via `QUAILCRATE_PLUGIN_DATA_DIR`.

See the [Music plugin contract](docs/music-plugin-contract.md) for WebView messages, player state, and examples.
