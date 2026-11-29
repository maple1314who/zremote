# LRemote iOS 自签更新与 GitHub 发布 — 开发计划

> **状态：已完成（2026-11-29 收口）**
> 范围：只改 `zremote` 仓；`LemonCode-main` 只读。

## 背景与目标

用户主要在 iOS 使用 LRemote，签名由用户自己完成（AltStore / SideStore 或其它的 Apple ID 签名工具）；现状是每次更新都要从电脑把 IPA 传到手机。

目标：

1. GitHub Releases 自动产出并发布**未签名 IPA**（用户自己的签名身份不进入 CI）。
2. 提供 **AltStore / SideStore 更新源**：手机端添加一次源，后续新版本自动出现，由用户自己的 Apple ID 重签更新。
3. App 内能检查新版本，并在 iOS 上给出「下载未签名 IPA / 复制更新源 / 打开发布页」入口。
4. 启动后静默检查更新（24h 节流），发现新版本提示一次。

## 关键限制

- iOS **不允许普通 App 在应用内安装 IPA**。因此不做自装；AltStore/SideStore 的源更新是平台允许范围内最接近「自动更新」的方式。
- **不做字节级增量（delta）**：iOS 侧是已签名/待重签的 IPA，字节级 patch 会破坏签名；整包 IPA 只有约 10MB，直接下载更稳。
- 首次安装 v0.0.1 仍需手动一次（版本重置 + 用户自己签名）；之后的更新由源驱动。
- 不改 Bundle ID（`cn.song.zremote`）、内部包名、深链 scheme，避免数据与链接断裂。

## 方案

### 1. 更新检查

- `UpdateChecker` 指向用户 fork `maple1314who/zremote` 的 `releases/latest`。
- 三态结果（最新 / 有更新 / 失败）保持不变；`UpdateInfo` 增加 `ipaUrl`、`ipaSize`、`apkSize`、`apkSha256`、`releaseNotes`。
- 资源选择：首个 `.apk` 与首个 `.ipa` 分别记录；发布页 URL 兜底。

### 2. App 内更新面板

- 设置页「检查更新」发现新版本后，行主按钮变为「更新」，打开更新面板。
- 面板：
  - 当前版本 → 最新版本、更新说明（截断展示）。
  - iOS：下载未签名 IPA、复制 AltStore 更新源、打开发布页；提示 iOS 需自行签名。
  - Android：下载 APK、打开发布页；鸿蒙：打开发布页。
- 更新面板和启动提示共用；不引入原生安装代码。

### 3. 启动自动检查

- `main()` 在 `runApp` 之后调用 `UpdateAutoCheck.checkOnStartup()`（不阻塞首屏，遵守鸿蒙启动铁律）。
- 24h 节流（`lremote.update.lastCheckMs`），成功检查后写时间戳；失败不写，下次启动重试。
- 发现更新通过 `ValueNotifier` 交给 `AppShell`，弹一次可点的 SnackBar；点击进更新面板。

### 4. AltStore / SideStore 更新源

- `docs/update/altstore.json`：源元数据 + `apps[0].versions`；GitHub Pages 从 `main /docs` 托管。
- `docs/update/icon.png`：1024 图标。
- `tool/update_altstore_source.py`：从指定 tag 的 GitHub Release 读取 `.ipa` 资产，写入版本、日期、下载 URL、大小、sha256，保留最近 20 个版本。
- `.github/workflows/altstore-source.yml`：`release: published` 或手动 dispatch 时刷新源并提交到 `main`；Pages 随 commit 重新构建。
- 源地址：`https://maple1314who.github.io/zremote/update/altstore.json`

### 5. 发布

- 版本 `0.0.1+1`；tag `v0.0.1`；资产名 `LRemote-v0.0.1-ios-unsigned.ipa`。
- `release.yml` 增加 tag 与 `pubspec.yaml` 版本一致性检查，避免更新检查看到错误版本。
- iOS 腿偶发被 macOS 容量取消（L49）；IPA 缺失时从 build-all 的 iOS artifact 补传，或本机按 L55 配方无签名构建后补传。

## 验收

- `flutter test` 全量绿；`flutter analyze` 0 error / 0 warning（本地 Flutter 3.50 的 `material.dart` info 不计入；CI 3.38.5 无此提示）。
- 更新检查/面板定向测试覆盖：双资产解析、IPA 展示、AltStore 源入口、发布页跳转。
- `docs/update/altstore.json` 含 v0.0.1 且 URL 可访问；Release v0.0.1 含 IPA。
- 手机 AltStore/SideStore 添加源后能看到 LRemote。

## 风险与未做项

- AltStore / SideStore 的签名刷新由用户端负责；免费 Apple ID 通常 7 天有效。
- GitHub Pages 在部分地区可能不可达；可改用 raw URL，但 App 内常量需同步。
- 未做 Android 应用内安装（本次 iOS 优先）；Android 走 APK 下载。
- 未做字节级 delta（见上）。

## 实施记录

- 2026-11-29：更新检查/IPA 解析、更新面板、启动自动检查、AltStore 源与 workflow、测试与文档落地。
- 2026-11-29 收口：本地 `flutter test` 843 通过；`flutter analyze` 0 error / 0 warning（本机 3.50.1 的 65 条 `material.dart` 弃用 info 不计入）。CI main `78ee33c` 的 ci / ios / ohos / build-all / pages 全部 success。
- 提交：`0900e59`（品牌/图标/0.0.1 + iOS 更新链路）、`6e1a587`（CHANGELOG 回填）、`78ee33c`（iOS 更新面板用例平台覆盖复位）、`d7f2cb0`（AltStore 源刷新，workflow 自动提交）。
- 发布：`v0.0.1` → <https://github.com/maple1314who/zremote/releases/tag/v0.0.1>；已上传 `LRemote-v0.0.1-ios-unsigned.ipa`（10,989,324 B，未签名）、`LRemote-v0.0.1-ohos.hap`（13,339,035 B）；`LRemote-v0.0.1-android.apk`（约 74 MB）补传中。
- 更新源：`altstore-source` run `46262505775` success；<https://maple1314who.github.io/zremote/update/altstore.json> 已含 `0.0.1`（downloadURL 指向 IPA，size 10,989,324，sha256 齐全）。
