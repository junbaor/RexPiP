# ios/
> L2 | Parent: ../AGENTS.md

## 成员清单
- `project.yml`: XcodeGen 声明文件，目标 `RexPiP`（Bundle ID `com.junbaor.rexpip`，v0.3.0，iOS 17.0+，默认通过 `REXPIP_DEFAULT_SERVER_URL` 注入默认服务地址）。
- `build_and_upload_pgyer.sh`: 自动加载根 `.env.local` 的一键 XcodeGen + Release arm64 Archive + 签名校验 + 蒲公英 COS API v2 上传脚本。
- `Resources/Info.plist`: 开启 `UIBackgroundModes: audio`、ATS 明文访问、本地网络权限文案与 `RexPiPDefaultServerURL`，自适应系统浅色/深色外观。
- `Resources/Assets.xcassets`: 自适应浅色/深色启动背景色 `LaunchBg` 与 1024×1024 `AppIcon`。
- `Sources/RexPiPApp.swift`: SwiftUI `@main` 应用入口。
- `Sources/RexAPIClient.swift`: 只读监控与深度外观定制客户端（`/api/state`、`/api/target`、`/api/preview.png`），含 6 套主题色卡定义、5 款字体、画幅/行距/圆角/对齐模型。
- `Sources/PiPPlayerController.swift`: `AVPlayerLayer` + `AVPictureInPictureController` 原生画中画引擎，配置 0.6s 缓冲与 `configuredTimeOffsetFromLive` 贴近直播前沿。
- `Sources/ThemeSwatchStrip.swift`: 横向 Apple Books 风格可视化主题色卡选择器组件。
- `Sources/ContentView.swift`: 遵循 Apple HIG 的顶部锚定预览 + 分段工作区界面（固定实时预览含瞬时快照层与居中画中画按钮；下方切换「监控终端」与「画面外观」分组列表，无快捷输入控件）。

[PROTOCOL]: Update this header on change, then check AGENTS.md
