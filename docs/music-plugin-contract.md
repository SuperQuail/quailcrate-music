# 音乐插件接口契约（A1）

本文档定义 `superquail.music` 的打包网页、原生 DLL、宿主与桌面迷你播放器之间的消息约定。插件清单位于 [`package/manifest.json`](../package/manifest.json)，示例数据位于 [`fixtures/`](../fixtures/)。

## 1. 所有权与生命周期

- DLL 通过 `data.state` 或 `state.set` 交由宿主持久化歌单、曲目来源标识（`bvid`、`aid`、`cid`、`page`）、队列、播放模式、音量、账号展示信息与播放位置。`tab_state` 返回宿主可接受的不超过 512 KiB 的 `data.pageState` 快照。
- DLL 在 `QUAILCRATE_PLUGIN_DATA_DIR` 下维护音频缓存和下载索引，并用 Windows DPAPI 加密保存登录 Cookie。播放先查本地下载、缓存和预缓冲，再按需解析 B 站地址。临时播放地址保存在内存中。
- 前端保存输入框文本、歌单与分 P 的选中状态、抽屉展开状态和拖动中的预览进度。提交后通过页面桥把操作发给 DLL。
- 关闭曲库窗口后音频会话继续运行。托盘和桌面迷你播放器共享当前播放状态，重开页面时会同步实时进度。宿主停用或重载插件时发送 `stop`，DLL 取消网络任务和播放会话，并回收后台工作线程。

---

## 2. 四类消息约定

### 2.1 页面 → DLL（`page.message`）

页面调用 `window.quailcrate.send(operation, args)`。宿主转发 `event.type == "page.message"`，并将 `operation` 和 `args` 分别放在 `event.controlId` 和 `event.detail` 中。

| 操作名 (`operation`) | `args` 字段 | 说明 |
| --- | --- | --- |
| `library.refresh` | `{}` | 请求同步实时播放状态（如页面重开后校验位置） |
| `playlist.create` | `{name, desc?, color?}` | 创建歌单 |
| `playlist.update` | `{playlistId, name, desc?, color?}` | 编辑歌单名称、描述与色标 |
| `playlist.delete` | `{playlistId}` | 删除自定义歌单 |
| `playlist.addTracks` | `{playlistId, trackIds}` | 将已有曲目加入歌单（去重） |
| `playlist.removeTrack` | `{playlistId, trackId}` | 从歌单移除曲目 |
| `track.toggleFavorite` | `{trackId}` | 切换收藏（我喜欢的） |
| `track.delete` | `{trackId}` | 从曲库与各歌单移除曲目 |
| `view.select` | `{viewId, sortBy?}` | 记录当前视图（`smart_all`/`smart_fav`/`smart_recent`/歌单 ID）与排序（`custom`/`added`/`title`/`duration`） |
| `bilibili.loginStart` | `{}` | 申请新的 Bilibili 登录二维码并启动 2.5s 轮询 |
| `bilibili.loginCancel` | `{}` | 取消当前扫码轮询 |
| `bilibili.loginRefresh` | `{}` | 刷新已过期二维码或核验现有登录态 |
| `bilibili.logout` | `{}` | 清除插件保存的 Cookie 并退出登录 |
| `bilibili.setQuality` | `{quality}` | 设置偏好音质（`flac`/`192k`/`132k`/`64k`） |
| `bilibili.preview` | `{input}` | 解析 BV/av/视频链接/b23.tv/收藏夹，返回待选条目与部分错误 |
| `bilibili.import` | `{playlistId?, items}` | 仅导入用户选中的条目（按 `bvid + page/cid` 去重） |
| `bilibili.clearPreview` | `{}` | 清空导入预览态 |
| `playback.playTrack` | `{trackId, queueTrackIds?, toggleCurrent?}` | 曲目行传 `toggleCurrent: true`，同曲点按暂停或原位续播；选择另一首时可替换队列 |
| `download.start` / `download.remove` | `{trackId}` | 后台下载到应用私有目录，或移除本机下载。动作独立于当前播放会话 |
| `playback.playPlaylist` | `{viewId, shuffle?}` | 播放指定歌单或智能视图 |
| `playback.toggle` | `{}` | 播放 / 暂停 |
| `playback.next` / `playback.prev` / `playback.stop` | `{}` | 切歌或停止 |
| `playback.seek` | `{positionMs}` 或 `{ratio}` | 跳播（拖动结束单次提交） |
| `playback.setVolume` | `{volume, muted?}` | 调整音量（0–1）或静音 |
| `playback.cycleMode` / `playback.setMode` | `{mode?}` | 切换播放模式（`sequence`/`shuffle`/`repeat_one`） |
| `queue.add` / `queue.playNext` / `queue.remove` / `queue.clear` | `{trackId?}` | 队列追加、插为下一首、移除、清空 |

### 2.2 DLL → 页面（`pageState` 快照和 `pageReply` 回执）

- `pageState` 结构包含：`version`、`locale`、`activeView`、`sortBy`、`preferredQuality`、`playlists[]`、`tracks[]`、`recentIds[]`、`queue[]`、`account`、`login`、`importPreview`、`playback`（含 `trackId`/`status`/`positionMs`/`durationMs`/`seekable`/`volume`/`muted`/`mode`/`error`）、`notice`。
- `downloads` 以曲目 ID 为键，记录 `status`（`downloading`、`downloaded`、`error`）、可选的 `percent` 与错误信息。`smart_downloaded` 展示下载状态。手动下载长期保存，自动缓存按播放顺序保留最近 30 首，播放历史保留 50 首。仅预取的曲目在实际播放前不计入历史和缓存名额。
- `pageReply` 同步回执为小对象，如 `{"ok":true,"playlistId":"pl_..."}`、`{"pending":true}` 或 `{"ok":false,"code":"invalid_input","message":"..."}`。
- 可加载样例：
  - [播放成功快照](../fixtures/snapshot-success.json)
  - [空曲库快照](../fixtures/snapshot-empty.json)
  - [异常恢复快照](../fixtures/snapshot-error.json)

### 2.3 DLL → 宿主（异步通知）

宿主通过 `quailcrate_bind_host` 注册回调。网络、扫码轮询与音频播放在 DLL 内执行，完成后通过该回调发送 JSON 通知。

- `page.notify` 请求刷新 `library` 页的状态快照。
- `widget.refresh` 请求重绘 `mini-player`。
- `state.set` 提交持久化状态。宿主保存状态并通知相关界面刷新。

### 2.4 桌面迷你播放器 → DLL（`widget.action`）

- 按钮点击触发 `event.type == "widget.action"`，`controlId` 为 `prev`、`play_pause`、`next` 或 `cycle_mode`。
- 进度滑块提交时使用 `controlId == "seek"`，`inputValue` 为 `0..1` 的浮点数。拖动时本地预览，松手或使用方向键调整时提交。

完整消息示例见 [`messages-sample.json`](../fixtures/messages-sample.json)。
