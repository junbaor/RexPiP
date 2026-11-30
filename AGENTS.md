# RexPiP - Mac 端推流 + iOS 原生画中画悬浮看 Rex 终端

Swift 5.9 (CoreGraphics/CoreText + SwiftUI + AVKit) + Python 3 (stdlib) + FFmpeg (H.264/AAC 0.6s HLS) + XcodeGen + iOS 17.0+

<directory>
server/ - Mac 端 Rex 终端抓取、CoreText 高清离屏渲染、FFmpeg 低延迟 0.6s HLS 推流与控制 HTTP 服务（含 Safari 兜底页）
ios/ - 遵循 Apple HIG 的原生 iOS 画中画客户端（顶部锚定实时预览、AVPictureInPictureController、终端源选择、深度外观定制与蒲公英发布脚本）
</directory>

<config>
Makefile - 根级任务入口（server / ios-proj / release-pgyer / clean）
.env.example - 本地配置与签名变量模板（真实值放 .env.local，不入库）
ios/project.yml - XcodeGen 工程声明，生成 RexPiP.xcodeproj
server/rex_pip_server.py - Mac 推流与控制面主入口，默认监听 0.0.0.0:8787
</config>

## 架构约定
1. 视频渲染与编码全部在 Mac 端完成（`RexFrameRenderer.swift` 恒定帧率 BGRA 管道 -> `ffmpeg` H.264 + 静音 AAC 0.6s HLS 切片，并支持原子输出 `/api/preview.png` 实现改参瞬时预览），iOS 端仅消费标准 HLS 流以绕开后台保活限制。
2. iOS 端配置 `UIBackgroundModes: [audio]` 与主音频会话 `.playback`（不带 `.mixWithOthers`），保证 `AVPictureInPictureController` 手动与切后台自动悬浮均稳定触发。
3. 严禁在版本库中硬编码个人 Tailscale IP、Apple Team ID 或蒲公英密钥，统一经由 `.env.local` 与构建参数注入。
4. 本仓库 GEB 地图以 `AGENTS.md` 为单一事实来源，`CLAUDE.md` 仅保留 `@AGENTS.md`。

[PROTOCOL]: Update this header on change, then check AGENTS.md
