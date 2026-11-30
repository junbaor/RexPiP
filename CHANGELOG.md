# Changelog

All notable changes to RexPiP are documented in this file.

## [0.3.1] - 2026-12-01

### Improved
- **Instant terminal switching (`<80ms`)**: Switching between "自动追踪焦点" and any pinned Rex terminal now immediately captures and renders the new target frame into `/api/preview.png`, matching the instant responsiveness of appearance settings.
- **0ms optimistic checkmark selection**: Tapping a terminal source immediately updates the selected checkmark in the iOS list before the network round-trip completes.

## [0.3.0] - 2026-12-01

### Added
- **Pinned live preview stage**: Video viewport, PiP button, telemetry bar, and `监控终端 / 画面外观` segmented switcher stay anchored at the top while scrolling.
- **Instant WYSIWYG preview (`<60ms`)**: Added `/api/preview.png` and immediate cached-HTML re-render on config changes so appearance edits reflect instantly in the pinned preview before the next HLS segment arrives.
- **Low-latency HLS tuning**: Switched to `0.6s` RFC 8216 compliant independent segments (`TARGETDURATION:1`) with `AVPlayerItem.configuredTimeOffsetFromLive = 0.9s`.
- **Rich visual personalization**:
  - 6 visual theme swatch cards (`midnight`, `oled`, `graphite`, `nord`, `espresso`, `paper`)
  - 5 macOS monospace fonts (`SF Mono`, `Google Sans Code`, `Menlo`, `Monaco`, `PT Mono`)
  - Auto-Fit Width mode matching active Rex pane PTY columns
  - Dynamic aspect ratios (`16:9`, `3:2`, `4:3`) with automatic pipeline rebuild & stream reconnect
  - Left/center content alignment, 4-level PiP corner safe-area insets, live clock toggle, and subtle top status edge glow bar

### Fixed
- Fixed primary "开启画中画" button icon blending into the tinted button background inside SwiftUI `List` rows; button icon and title are now explicitly centered and high-contrast in all states.

## [0.2.0] - 2026-12-01

### Changed
- Redesigned iOS client to follow Apple Human Interface Guidelines (`List(.insetGrouped)`, adaptive Light & Dark Mode, native controls & haptics).
- Removed quick-send keyboard/command controls to focus purely on terminal monitoring.
- Moved "自动追踪焦点" into the first row of the terminal source list.
- Upgraded Mac renderer canvas to `1280x720` with iOS PiP 4-corner rounded safe-area insets.

## [0.1.0] - 2026-11-30

### Added
- Initial Mac streaming prototype (`RexFrameRenderer.swift` + `rex_pip_server.py` + FFmpeg HLS).
- Initial native iOS `AVPictureInPictureController` client (`RexPiP`) and Pgyer build/upload script.
