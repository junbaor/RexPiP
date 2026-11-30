# server/
> L2 | Parent: ../AGENTS.md

## 成员清单
- `RexFrameRenderer.swift`: macOS CoreGraphics/CoreText 离屏终端渲染器，支持 6 套主题（午夜蓝/纯黑 OLED/石墨灰/北欧雾/暖琥珀/暖白纸）、5 款等宽字体、11–28pt 字号、行距、左右/居中对齐、四档 PiP 圆角安全区、顶栏/时钟开关与顶部状态微光条，同时支持原子输出瞬时预览 PNG。
- `rex_html_parser.py`: 无状态 Rex HTML 解析器与显示常量表，负责 ANSI 颜色映射、样式解析及东亚宽字符自适应折行。
- `rex_http.py`: 支持 HTTP Range 与 CORS 的多线程 HTTP 请求处理器，提供 `/`、`/api/state`、`/api/target`、`/api/preview.png` 与 `/hls/*`。
- `rex_pip_server.py`: Mac 端低延迟推流与控制面编排器，自动按需重启编解码管线以支持 `16:9`/`3:2`/`4:3` 动态画幅，驱动 `RexFrameRenderer | ffmpeg` 生成 0.6s 独立 HLS 切片。
- `web_index.html`: 遵循系统浅色/深色配色的 iOS Safari 兜底页。

[PROTOCOL]: Update this header on change, then check AGENTS.md
