# 划词 Base64

macOS 菜单栏工具。拖选包含 `feishu` 的 HTTP(S) 链接，或可解码为非空 UTF-8 文本的标准 Base64，即可从选区上方的浮条转换。可编辑选区原位替换，只读选区将结果复制到剪贴板。

## 构建

使用 Xcode 打开 `SelectionBase64.xcodeproj`，选择 `SelectionBase64` 方案，在 Mac 上运行。应用支持 macOS 14 及以上。也可以从项目目录执行单测。

```sh
xcodebuild -project SelectionBase64.xcodeproj -scheme SelectionBase64 -destination 'platform=macOS' test
```

发布方案默认使用临时签名。本机长期使用时，可创建 `LocalSigning.xcconfig` 并将 `SELECTION_BASE64_SIGNING_IDENTITY` 设为钥匙串中已有的代码签名证书指纹。后续构建沿用该证书和包标识，便于保留辅助功能授权。

## 初始化

从菜单栏 **B64 → 初始化设置** 检查辅助功能、官方豆包 CLI、登录和 `doubao-work-agent`。豆包 CLI 的安装需要 Apple Silicon 和 Node.js 18+。已有 CLI、登录和技能会优先复用，首次登录可在窗口内扫码。辅助功能授权在 macOS 系统设置中开启。
