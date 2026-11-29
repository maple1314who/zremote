# LRemote

**中文** | [English](README.en.md)

LRemote 是 LCode 桌面端的远程控制伴侣 App（基于 ZRemote 二次开发）。扫码导入 LCode 远控链接后管理你的远控设备：多设备并行会话、会话总览、自动化任务、用量统计、Git 工作区概览，全部收在一个界面里。

## 演示截图

真机界面（1080×2400，OLED 纯黑 · 中文），已对设备名 / 工作区名 / 任务标题 / 账号与套餐名等敏感信息打码。完整图库见 [docs/screenshots/](docs/screenshots)。

**设备与连接**

<p align="center">
  <img src="docs/screenshots/01-devices.png" width="150" alt="设备与会话" />
  <img src="docs/screenshots/18-scanner.png" width="150" alt="扫码导入" />
  <img src="docs/screenshots/19-manage-empty.png" width="150" alt="0 设备空态" />
</p>

**会话与控制**

<p align="center">
  <img src="docs/screenshots/21-session-view.png" width="150" alt="会话控制页" />
  <img src="docs/screenshots/02-session-panel.png" width="150" alt="会话总览面板" />
  <img src="docs/screenshots/03-toolbox.png" width="150" alt="功能工具箱" />
</p>

**工具箱**

<p align="center">
  <img src="docs/screenshots/14-automation.png" width="150" alt="自动化·定时排程" />
  <img src="docs/screenshots/14b-automation-queue.png" width="150" alt="自动化·闲时任务" />
  <img src="docs/screenshots/05-assets.png" width="150" alt="资产浏览" />
  <img src="docs/screenshots/06-git-detail.png" width="150" alt="Git 详情" />
  <img src="docs/screenshots/07-git-diff.png" width="150" alt="全屏代码对比" />
</p>

**设置与诊断**

<p align="center">
  <img src="docs/screenshots/09-settings.png" width="150" alt="设置" />
  <img src="docs/screenshots/10-settings-repos.png" width="150" alt="设置·官方/当前仓库" />
  <img src="docs/screenshots/15-model-settings.png" width="150" alt="模型设置" />
  <img src="docs/screenshots/16-desktop-settings.png" width="150" alt="桌面设置遥控" />
  <img src="docs/screenshots/17-diagnostics.png" width="150" alt="连接诊断" />
</p>

## 快速开始

1. 电脑端 LCode 打开「远程控制」，出示二维码；手机 App **扫码**或**粘贴链接**导入设备
2. 首次进入需在桌面端**确认配对**；配对成功后同一房间重开免二次确认
3. 点击设备卡片进入控制会话；顶栏随时切换设备，工具箱集中管理各项能力

## 功能

**设备与连接**
- 扫码 / 粘贴链接 / 深链导入 LCode 配对链接（`https://code.lemon.vin/p/<roomId>#c=<capability>`，也支持自建 Worker 域名）
- 首次配对在桌面端确认；设备凭据由页面保存，重开同一房间免二次确认
- capability 一次性且 5 分钟过期，保存在安全存储；过期/房间作废/吊销均有明确提示
- iOS 同源单凭据槽，多设备并行重连受限；Android 用 WebView 多 profile 隔离
- 旧版 ZCode 设备记录保留展示但标记「已不支持」，可手动删除

**会话与控制**
- 多设备并行会话，切换不重连；顶栏标题随时切设备
- 会话总览面板：按今天 / 昨天 / 更早日历分组，状态胶囊与相对时间，搜索 + 状态过滤（全部 / 运行中 / 待输入），蓝点实时跟随正在查看的会话，点按跳转定位
- 远控页内嵌（LCode 官方手机网页镜像），深浅色与网页一并换肤
- 会话健康指示（加载中 / 已连接 / 异常）+ 一键刷新与自动重载兜底；长时间挂后台回前台自动重连
- 后台保活：前台守护服务 + 电池优化白名单引导

**工具箱（会话顶栏一键展开）**
- 自动化任务：闲时任务与定时计划创建 / 编辑 / 启停 / 删除，执行状态与排队实时上卡、失败原因可见、运行历史可展开，计划时间用「每周五 18:00」自然语言展示
- 用量统计：汇总读数、30 天热力图、每日模型趋势与占比，点按看当日明细（全部 / 近 7 天 / 近 30 天）
- 资产浏览：Skills / Commands / Subagents / MCP / Hooks / Memory 六类只读清单
- 模型设置：供应商与套餐连接、模型选择、密钥与连通性测试
- 桌面设置遥控：消息流显示思考 / TODO、任务自动归档、保活等桌面开关（敏感项逐项确认）
- Git 概览：详情页三来源（未暂存 / 已暂存 / 分支对比）带计数与 `+新增/-删除`，**全屏 unified diff**（行号、增删着色、按 hunk 折叠）
- 连接诊断：服务注册表 / 方法检查 / 实调用结果，可复制导出

**通知与审批**
- 审批请求、任务完成 / 失败系统通知；类型可分开关（默认仅审批），未读徽标一目了然；桌面端处理待办后通知自动撤回
- 原生审批动作（通知上的「批准 / 拒绝」）+ 会话卡「停止」

**设置与数据**
- 外观：语言（中 / 英 / 跟随系统）、主题（浅色 / 深色 / **OLED 纯黑**）、字号、动效、触感
- 安全：生物识别门禁（锁屏、自动锁定延时）
- 通知：类型开关 + 免打扰时段 + 每设备覆盖
- 行为：新任务默认权限模式（中文四档）、启动恢复策略、设备数量软上限
- 数据管理：分设备清理 WebView 缓存 / Cookie、诊断日志导出（脱敏）
- 关于：版本、官方仓库与当前仓库入口、检查更新（三态结果提示）

**平台与分发**
- Android / iOS / **鸿蒙（HarmonyOS NEXT）**：三端同一身份（`cn.song.zremote`），Release 同批产出三端包；模拟器走查报告见 [docs/验收文档/20261117-鸿蒙模拟器走查-车道D.md](docs/验收文档/20261117-鸿蒙模拟器走查-车道D.md)
- 深链 `https://code.lemon.vin/p/*`（App Links）与 `zrsong://import?url=...`
- Android 包名 `cn.song.zremote`：可与上游 `pjpv/zremote` 正式签名包**同机共存**（两者远控服务不同，不能互导设备）
- 中英双语

## 项目地址

- **官方开源仓库（上游）**：[pjpv/zremote](https://github.com/pjpv/zremote) —— 本项目在其基础上二次开发，感谢原作者与上游贡献者
- **当前仓库（本分支）**：[SongRenShuo/zremote](https://github.com/SongRenShuo/zremote) —— 本版本的发布与源码

## 下载与安装

到 [Releases](https://github.com/maple1314who/zremote/releases) 页获取最新版：

- **Android** —— `LRemote-v<版本>-android.apk`，下载后直接安装（包名 `cn.song.zremote`，与上游包共存）
- **iOS** —— `LRemote-v<版本>-ios-unsigned.ipa`，**未签名包，无法直接安装**：请使用 [AltStore](https://altstore.io)、[Sideloadly](https://sideloadly.io) 或 TrollStore 等工具，用自己的 Apple ID 签名后侧载（免费账号签名有效期 7 天，到期需重新签名）
- **iOS 自签自动更新（推荐）** —— 在 AltStore / SideStore 的 Sources 中添加 `https://maple1314who.github.io/zremote/update/altstore.json`；新版本会出现在更新列表，用你自己的 Apple ID 重签，不再需要电脑传包
- **鸿蒙** —— `LRemote-v<版本>-ohos.hap`（双 ABI：arm64 真机 + x86_64 模拟器）；HarmonyOS NEXT，未签名包需用华为签名证书签名后安装

## 构建

环境要求：

- Flutter ≥ 3.38（Dart ≥ 3.10）
- JDK 17（Android 构建）
- Xcode（iOS 构建，需 macOS）
- 鸿蒙：Flutter-OH SDK（CPF-Flutter/flutter_flutter）+ OpenHarmony SDK / DevEco Studio

```bash
flutter pub get

# Android
flutter build apk --release

# iOS（未签名）
flutter build ios --release --no-codesign

# 鸿蒙（未签名；需 Flutter-OH SDK，见 ohos/README.md）
flutter build hap --release --no-codesign
```

## 声明

LRemote 是社区开发的开源项目（ZRemote 的二次开发分支），非官方工具，与 LemonCode 官方无关联。LCode 及相关名称与商标归其各自所有者。

本项目是 [pjpv/zremote](https://github.com/pjpv/zremote) 的**二次开发分支**：上游原版由其作者与贡献者维护，本分支在其基础上做功能增强与问题修复，**上游代码与署名权归原作者所有**；如与上游行为不一致，请先向上游反馈。

## License

[MIT](LICENSE)
