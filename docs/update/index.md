# LRemote iOS 更新源

把下面地址添加到 **AltStore / SideStore** 的 Sources：

```
https://maple1314who.github.io/zremote/update/altstore.json
```

之后每当 GitHub Release 发布新的未签名 IPA，源里会出现新版本；AltStore / SideStore 会用你自己的 Apple ID 重签安装，不再需要从电脑传包。

> iOS 不允许普通 App 自装更新；这条更新源是自签场景下最接近「手机自动更新」的方式。首次安装 LRemote 仍需手动完成。

## 直下 IPA

发布页：<https://github.com/maple1314who/zremote/releases>

如果使用其他签名工具，也可以在手机上下载 `LRemote-v<版本>-ios-unsigned.ipa` 后自行签名安装。
