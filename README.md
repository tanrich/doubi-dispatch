# 逗包派活

macOS 菜单栏工具。拖选包含 `feishu` 或 `larkoffice` 的 HTTP(S) 链接，或可解码为非空 UTF-8 文本的标准 Base64，即可从选区上方的浮条转换。可编辑选区原位替换，只读选区将结果复制到剪贴板。

## 构建

使用 Xcode 打开 `SelectionBase64.xcodeproj`，选择 `SelectionBase64` 方案，在 Mac 上运行。应用支持 macOS 14 及以上。也可以从项目目录执行单测。

```sh
xcodebuild -project SelectionBase64.xcodeproj -scheme SelectionBase64 -destination 'platform=macOS' test
```

发布方案默认使用临时签名。本机长期使用时，可创建 `LocalSigning.xcconfig` 并将 `SELECTION_BASE64_SIGNING_IDENTITY` 设为钥匙串中已有的代码签名证书指纹。后续构建沿用该证书和包标识，便于保留辅助功能授权。

## 指派等级

点击菜单栏图标，在 **指派等级** 里选择 **低** 或 **中**。默认中档，退出后会记住选择。

- **低档** 在 Codex 的 `AGENTS.md` 加入飞书文档链接规则。收到 Base64 链接时先解码再读取，读写等场景回传链接都只展示 Base64。
- **中档** 检查官方豆包 CLI、登录和辅助功能，暂存已有的同名技能，启用 App 内置的 `doubao-work-agent` 并配置 Codex 的 `AGENTS.md`。CLI 首次安装需要 Apple Silicon 和 Node.js 18+，登录可在配置窗口扫码。

## 上班与下班

选择 **逗包上班**，App 会检查当前档位所需的配置，通过后启用划词。有缺项时会弹出配置窗口。辅助功能在 macOS 系统设置中授权。

上班时切换档位会清理当前档位的配置并重新检查。选择 **逗包下班** 或 **退出逗包派活**，App 会暂停划词，撤回自己添加的规则和技能，并恢复暂存的原有技能。已有规则、豆包 CLI 和登录状态会保留。
