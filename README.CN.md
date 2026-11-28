# 鹌鹑工具箱音乐插件

[English](README.md)

音乐是鹌鹑工具箱的 Windows x64 原生插件，提供音乐库、桌面迷你播放器、播放命令和托盘控制，支持哔哩哔哩音频与歌单。

## 安装

使用 `0.1.0-alpha.3` 或更新版本的鹌鹑工具箱。打开「设置 → 插件 → 从 GitHub 安装…」，输入 `SuperQuail/quailcrate-music` 或具体 Release ZIP 的下载链接。安装完成后，在插件列表中启用「音乐」。原生插件以当前 Windows 用户的完整权限运行，宿主会在启用时提示确认。

启用后，可在应用窗口或托盘中打开「音乐库」。

## 构建与测试

需要 Windows x64、PowerShell 7、Node.js 24、pnpm `12.3.4`，以及带有「使用 C++ 的桌面开发」工作负载和 Windows SDK 的 Visual Studio 2022。

```powershell
pwsh -NoProfile -File .\scripts\build.ps1
pwsh -NoProfile -File .\scripts\test.ps1
```

构建产物为 `dist/superquail.music.qcplugin.zip` 及其配套的 `dist/superquail.music.qcplugin.zip.sha256`。测试校验包内容和摘要，重新构建前端，并执行 BVID/WBI 向量、AAC 播放、缓冲停顿和原生 ABI 测试。Windows 无音频输出设备时跳过播放测试。

发布时可用 `-Version 0.2.0` 指定包版本，默认版本取自 `package/manifest.json`。发布工作流使用推送的 `v*` 标签版本。

本地联调时，先退出鹌鹑工具箱以释放 DLL。将应用的工作目录传入 `-InstallLocal`，随后重新启动并扫描插件。

```powershell
pwsh -NoProfile -File .\scripts\build.ps1 -InstallLocal 'C:\Tools\QuailCrate'
```

联调脚本将插件包复制到指定工作目录下的 `data/user-plugins/superquail.music`。宿主通过 `QUAILCRATE_PLUGIN_DATA_DIR` 向 DLL 提供数据目录。

WebView 消息、播放状态和示例见 [音乐插件契约](docs/music-plugin-contract.md)。
