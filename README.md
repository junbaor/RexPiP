# RexPiP

**Monitor live [Rex](https://www.superlogical.com/rex/docs) terminal sessions in a native iOS Picture-in-Picture (PiP) floating window.**

RexPiP moves terminal rasterization and video encoding to macOS (CoreText + FFmpeg low-latency HLS), allowing your iPhone or iPad to play a true native H.264 video stream via `AVPictureInPictureController`. You can switch to any other app (WeChat, Safari, Notes, Home Screen) while keeping a crisp, live terminal or AI coding agent viewport floating on screen — without iOS background WebSocket suspension.

---

## Architecture

```
+-------------------------------------------------------------+
|                         macOS Host                          |
|                                                             |
|   Rex Server  --(rex capture / block call)-->  Python API   |
|                                                (port 8787)  |
|                                                     |       |
|                              JSON frame + config    v       |
|                                            RexFrameRenderer |
|                                            (Swift CoreText) |
|                                                     |       |
|                           +-------------------------+       |
|                           |                         |       |
|                   raw BGRA @ 10fps           atomic PNG     |
|                           v                         v       |
|                        FFmpeg                 /api/preview  |
|                 (H.264 + silent AAC)           (<60ms UI)   |
|                           |                                 |
|                   0.6s HLS segments                         |
+---------------------------+---------------------------------+
                            |  Tailscale / LAN HTTP
                            v
+-------------------------------------------------------------+
|                         iOS Client                          |
|                                                             |
|  AVPlayerLayer + AVPictureInPictureController (System PiP)  |
|  Pinned Preview Stage + Instant PNG Overlay + SwiftUI HIG   |
+-------------------------------------------------------------+
```

---

## Key Features

### Mac Streaming Server (`server/`)
- **Zero third-party Python dependencies**: Pure Python 3 stdlib HTTP server + single-file native Swift CoreText renderer (`swiftc` auto-compiled on startup).
- **Crisp typography & CJK/Emoji support**: Renders via native macOS `CoreGraphics` + `CoreText` with automatic font fallback (`SF Mono`, `Google Sans Code`, `Menlo`, `Monaco`, `PT Mono`, PingFang SC, Apple Color Emoji) and ANSI 16/256/RGB colors.
- **Low-latency streaming + instant tuning**:
  - `0.6s` independent HLS segments (RFC 8216 `TARGETDURATION:1`, silent AAC track for stable iOS PiP).
  - `/api/preview.png` renders cached terminal HTML in `<50ms` so appearance changes reflect immediately inside the iOS preview stage while HLS catches up.
- **Rex integration**: Discovers all Rex sessions/windows/panes, reads live titles, PTY column widths, and OSC 7501 `program_status` (`working` / `waiting` / `done` / `error`).
- **Built-in Safari fallback**: Open `http://<mac-ip>:8787` directly in iOS Safari for browser-based PiP without installing the native app.

### Native iOS Client (`ios/`)
- **Apple HIG native interface**: Built with SwiftUI (`List(.insetGrouped)`), semantic Light & Dark Mode support, system typography, and haptics.
- **Anchored live preview stage**: The live terminal viewport and primary PiP toggle stay pinned at the top while scrolling terminals or appearance settings below.
- **Automatic background PiP**: Supports one-tap PiP and automatic Picture-in-Picture when swiping back to the Home Screen (`canStartPictureInPictureAutomaticallyFromInline`).
- **Terminal source picker**: First row is always **Auto-Track Focus (自动追踪焦点)**; tap any Rex terminal below to pin it.
- **Deep visual personalization**:
  - 6 curated canvas themes (`midnight`, `oled`, `graphite`, `nord`, `espresso`, `paper`)
  - Auto-Fit Width to terminal PTY columns or manual `11–28 pt` font size slider
  - 5 monospace font families, 3 line spacings, left/center alignment
  - Dynamic aspect ratios (`16:9` / `3:2` / `4:3`) to eliminate side margins on narrow split panes
  - 4-level PiP rounded-corner safe-area insets (`none` / `tight` / `normal` / `wide`)
  - Optional top status bar, live clock, and subtle top status edge indicator

---

## Repository Layout

```text
RexPiP/
├── server/                       # macOS renderer, HLS pipeline & control API
│   ├── RexFrameRenderer.swift    # CoreGraphics/CoreText persistent BGRA renderer
│   ├── rex_html_parser.py        # ANSI HTML parser & CJK-aware soft wrapper
│   ├── rex_http.py               # Threaded HTTP server with Range support for HLS
│   ├── rex_pip_server.py         # Rex poller & FFmpeg HLS orchestrator entrypoint
│   └── web_index.html            # Responsive iOS Safari fallback page
├── ios/                          # Native SwiftUI + AVKit iOS application
│   ├── project.yml               # XcodeGen project specification
│   ├── build_and_upload_pgyer.sh # Release arm64 signing & Pgyer OTA release script
│   ├── Resources/                # Info.plist & Asset Catalog (AppIcon, LaunchBg)
│   └── Sources/                  # RexPiPApp, ContentView, ThemeSwatchStrip, PiPPlayerController, RexAPIClient
├── Makefile                      # Convenience tasks (server, ios-proj, release-pgyer)
├── .env.example                  # Local configuration template
├── CHANGELOG.md                  # Release history
├── CONTRIBUTING.md               # Contribution guide
└── LICENSE                       # MIT License
```

---

## Prerequisites

- **macOS** (Apple Silicon recommended) with:
  - [Rex](https://www.superlogical.com/rex/docs) CLI (`rex`) installed and running
  - `ffmpeg` (`brew install ffmpeg`)
  - Python 3.9+ and Swift command-line tools (`swiftc`)
- **For building the iOS app**:
  - Xcode 16+ and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`)
  - iOS 17.0+ physical device (iOS Simulator does not support full system PiP backgrounding)
- **Networking**: [Tailscale](https://tailscale.com/) (recommended for remote access) or same LAN

---

## Quick Start

### 1. Start the Mac Streaming Server

```bash
make server
# or directly:
python3 server/rex_pip_server.py --host 0.0.0.0 --port 8787
```

On first run, `RexFrameRenderer.swift` is automatically compiled to `server/.build/rex-frame-renderer`. Once running, the server prints both your local URL (`http://127.0.0.1:8787`) and Tailscale URL (`http://<tailscale-ip>:8787`).

### 2. Run the iOS App via Xcode

```bash
cp .env.example .env.local
# Edit .env.local with your Apple Team ID and Mac Tailscale URL

make ios-proj
open ios/RexPiP.xcodeproj
```

Select your Apple Development team in Xcode Signing & Capabilities, choose your iPhone, and press **Run**. Inside the app, tap the top-right gear icon to point to `http://<your-mac-tailscale-ip>:8787`.

### 3. Optional: Build Signed IPA & Upload to Pgyer (蒲公英)

Populate `.env.local` (gitignored):

```dotenv
REXPIP_TEAM_ID=YOUR_APPLE_TEAM_ID
REXPIP_BUNDLE_ID=com.junbaor.rexpip
REXPIP_DEFAULT_SERVER_URL=http://<your-mac-tailscale-ip>:8787
PGYER_API_KEY=your_pgyer_api_key
```

Then run:

```bash
make release-pgyer DESC="v0.3.0 release"
```

---

## HTTP API Reference

| Method | Path | Description |
| --- | --- | --- |
| `GET` | `/` | Safari fallback web player & controls |
| `GET` | `/hls/stream.m3u8` | Live HLS playlist (`0.6s` independent MPEG-TS segments) |
| `GET` | `/api/preview.png` | Instantaneous PNG snapshot of the latest rendered frame |
| `GET` | `/api/state` | Current sessions, windows, terminal blocks, dimensions, and display config |
| `POST` | `/api/target` | Update target (`mode`, `block_id`) or appearance (`theme`, `font_size`, `auto_fit_width`, `font_family`, `line_spacing`, `alignment`, `aspect_ratio`, `corner_inset`, `show_header`, `show_clock`, `status_edge_glow`) |

---

## Notes & Caveats

- **Read-only monitoring by design**: iOS Picture-in-Picture does not forward arbitrary touch or keyboard input; RexPiP focuses purely on crisp, low-latency visual monitoring.
- **App Store distribution**: Apple Review Guideline 2.5.4 restricts Picture-in-Picture and background `audio` modes to video/audio playback and video calls. RexPiP is intended for personal development builds, TestFlight, or Ad Hoc/enterprise distribution.

---

## License

[MIT](LICENSE) © 2026 junbaor
