# Contributing to RexPiP

Contributions, issues, and feature ideas are welcome.

## Development Workflow

1. Keep server and iOS changes cleanly separated in `server/` and `ios/`.
2. Never commit personal Tailscale IPs, Apple Team IDs, provisioning profiles, certificates, or Pgyer API keys. Put local values in `.env.local` (already in `.gitignore`).
3. When editing Swift files in `ios/`, regenerate the Xcode project with `make ios-proj` and verify compilation before opening a pull request:
   ```bash
   xcodebuild -project ios/RexPiP.xcodeproj -scheme RexPiP -configuration Release -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
   ```
4. When editing `server/RexFrameRenderer.swift`, verify compilation cleanly:
   ```bash
   swiftc -O server/RexFrameRenderer.swift -o server/.build/rex-frame-renderer -framework AppKit -framework CoreGraphics -framework CoreText
   ```
5. Follow the repository's `AGENTS.md` maps and keep L1/L2/L3 headers updated whenever files or module boundaries change.
