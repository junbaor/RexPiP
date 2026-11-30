/**
 * [INPUT]: stdin JSON lines describing Rex terminal viewport (theme, fontFamily, fontSize, lineSpacing, cornerInset, alignment, showHeader, showClock, statusEdgeGlow, lines, savePng)
 * [OUTPUT]: continuous raw BGRA video frames at fixed FPS to stdout + optional instant atomic PNG snapshot for <60ms in-app live preview
 * [POS]: macOS CoreGraphics/CoreText headless frame renderer in server/, supporting 6 themes, 5 mono fonts, alignment, status accent edge, and iOS PiP corner safe areas
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */

import AppKit
import CoreGraphics
import CoreText
import Foundation

// MARK: - Input Models

struct SpanItem: Decodable {
    let t: String
    let fg: String?
    let bg: String?
    let b: Bool?
    let i: Bool?
}

struct FramePayload: Decodable {
    let title: String
    let subtitle: String?
    let status: String?
    let statusText: String?
    let mode: String?
    let clock: String?
    let fontSize: CGFloat?
    let fontFamily: String?     // "sf_mono" | "google_sans_code" | "menlo" | "monaco" | "pt_mono"
    let lineSpacing: String?    // "compact" | "normal" | "relaxed"
    let cornerInset: String?    // "none" | "tight" | "normal" | "wide"
    let alignment: String?      // "left" | "center"
    let showHeader: Bool?
    let showClock: Bool?
    let statusEdgeGlow: Bool?
    let theme: String?          // "midnight" | "oled" | "graphite" | "nord" | "espresso" | "paper"
    let terminalCols: Int?
    let lines: [[SpanItem]]
    let savePng: String?
}

// MARK: - Color & Theme Palettes

private func cgColor(hex: String, alpha: CGFloat = 1.0) -> CGColor {
    var cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines)
    if cleaned.hasPrefix("#") { cleaned.removeFirst() }
    guard cleaned.count == 6, let val = UInt64(cleaned, radix: 16) else {
        return CGColor(red: 0.9, green: 0.93, blue: 0.97, alpha: alpha)
    }
    let r = CGFloat((val >> 16) & 0xFF) / 255.0
    let g = CGFloat((val >> 8) & 0xFF) / 255.0
    let b = CGFloat(val & 0xFF) / 255.0
    return CGColor(red: r, green: g, blue: b, alpha: alpha)
}

private func nsColor(hex: String) -> NSColor {
    return NSColor(cgColor: cgColor(hex: hex)) ?? .white
}

private struct ThemeColors {
    let bg: CGColor
    let headerBg: CGColor
    let border: CGColor
    let defaultFg: NSColor
    let dimFg: NSColor
    let modeBg: CGColor
    let modeFg: NSColor
    let isLight: Bool
}

private func themePalette(for name: String) -> ThemeColors {
    switch name.lowercased() {
    case "oled":
        return ThemeColors(
            bg: cgColor(hex: "#000000"),
            headerBg: cgColor(hex: "#09090B"),
            border: cgColor(hex: "#1E222A"),
            defaultFg: nsColor(hex: "#F2F4F8"),
            dimFg: nsColor(hex: "#8E8E93"),
            modeBg: cgColor(hex: "#1C1C1E"),
            modeFg: nsColor(hex: "#64D2FF"),
            isLight: false
        )
    case "graphite":
        return ThemeColors(
            bg: cgColor(hex: "#1C1C1E"),
            headerBg: cgColor(hex: "#252528"),
            border: cgColor(hex: "#38383A"),
            defaultFg: nsColor(hex: "#F2F2F7"),
            dimFg: nsColor(hex: "#98989D"),
            modeBg: cgColor(hex: "#2C2C2E"),
            modeFg: nsColor(hex: "#64D2FF"),
            isLight: false
        )
    case "nord":
        return ThemeColors(
            bg: cgColor(hex: "#242933"),
            headerBg: cgColor(hex: "#2E3440"),
            border: cgColor(hex: "#434C5E"),
            defaultFg: nsColor(hex: "#ECEFF4"),
            dimFg: nsColor(hex: "#9AA5B8"),
            modeBg: cgColor(hex: "#3B4252"),
            modeFg: nsColor(hex: "#88C0D0"),
            isLight: false
        )
    case "espresso":
        return ThemeColors(
            bg: cgColor(hex: "#171311"),
            headerBg: cgColor(hex: "#211B18"),
            border: cgColor(hex: "#382D27"),
            defaultFg: nsColor(hex: "#F3E9DC"),
            dimFg: nsColor(hex: "#A89786"),
            modeBg: cgColor(hex: "#2E2520"),
            modeFg: nsColor(hex: "#F6C177"),
            isLight: false
        )
    case "paper", "light":
        return ThemeColors(
            bg: cgColor(hex: "#FAF7F2"),
            headerBg: cgColor(hex: "#F1ECE3"),
            border: cgColor(hex: "#DDD5C7"),
            defaultFg: nsColor(hex: "#1F1D1A"),
            dimFg: nsColor(hex: "#6E675F"),
            modeBg: cgColor(hex: "#E5ECF6"),
            modeFg: nsColor(hex: "#007AFF"),
            isLight: true
        )
    default: // "midnight"
        return ThemeColors(
            bg: cgColor(hex: "#0B0F17"),
            headerBg: cgColor(hex: "#121926"),
            border: cgColor(hex: "#233046"),
            defaultFg: nsColor(hex: "#E6EDF7"),
            dimFg: nsColor(hex: "#8B9BB4"),
            modeBg: cgColor(hex: "#1F2A40"),
            modeFg: nsColor(hex: "#7DD3FC"),
            isLight: false
        )
    }
}

private func statusPalette(for status: String, isLight: Bool) -> (dot: CGColor, pillBg: CGColor, pillText: NSColor, label: String) {
    switch status.lowercased() {
    case "working", "running", "busy":
        return isLight
            ? (cgColor(hex: "#007AFF"), cgColor(hex: "#DCEBFF"), nsColor(hex: "#0055B8"), "WORKING")
            : (cgColor(hex: "#38BDF8"), cgColor(hex: "#0C2D48"), nsColor(hex: "#7DD3FC"), "WORKING")
    case "waiting", "blocked", "attention", "needs_input":
        return isLight
            ? (cgColor(hex: "#D97706"), cgColor(hex: "#FEF3C7"), nsColor(hex: "#92400E"), "WAITING")
            : (cgColor(hex: "#FBBF24"), cgColor(hex: "#452C07"), nsColor(hex: "#FDE68A"), "WAITING")
    case "finished", "done", "success":
        return isLight
            ? (cgColor(hex: "#16A34A"), cgColor(hex: "#DCFCE7"), nsColor(hex: "#166534"), "DONE")
            : (cgColor(hex: "#34D399"), cgColor(hex: "#063729"), nsColor(hex: "#6EE7B7"), "DONE")
    case "failed", "error":
        return isLight
            ? (cgColor(hex: "#DC2626"), cgColor(hex: "#FEE2E2"), nsColor(hex: "#991B1B"), "ERROR")
            : (cgColor(hex: "#F87171"), cgColor(hex: "#451218"), nsColor(hex: "#FCA5A5"), "ERROR")
    default:
        return isLight
            ? (cgColor(hex: "#16A34A"), cgColor(hex: "#DCFCE7"), nsColor(hex: "#166534"), "LIVE")
            : (cgColor(hex: "#22C55E"), cgColor(hex: "#0B3320"), nsColor(hex: "#86EFAC"), "LIVE")
    }
}

// MARK: - CoreText Terminal Frame Renderer

final class TerminalRenderer {
    let width: Int
    let height: Int
    let bytesPerRow: Int
    let frameSize: Int
    private let colorSpace = CGColorSpaceCreateDeviceRGB()
    private var fontCache: [String: NSFont] = [:]

    init(width: Int, height: Int) {
        self.width = width
        self.height = height
        self.bytesPerRow = width * 4
        self.frameSize = width * height * 4
    }

    private func monoFont(family: String, size: CGFloat, bold: Bool, italic: Bool) -> NSFont {
        let key = "\(family)-\(Int(size * 10))-\(bold)-\(italic)"
        if let cached = fontCache[key] { return cached }

        var base: NSFont
        switch family.lowercased() {
        case "google_sans_code":
            base = NSFont(name: bold ? "GoogleSansCode-SemiBold" : "GoogleSansCode-Regular", size: size)
                ?? NSFont.monospacedSystemFont(ofSize: size, weight: bold ? .semibold : .regular)
        case "menlo":
            base = NSFont(name: bold ? "Menlo-Bold" : "Menlo-Regular", size: size)
                ?? NSFont.monospacedSystemFont(ofSize: size, weight: bold ? .semibold : .regular)
        case "monaco":
            base = NSFont(name: "Monaco", size: size)
                ?? NSFont.monospacedSystemFont(ofSize: size, weight: bold ? .semibold : .regular)
        case "pt_mono":
            base = NSFont(name: bold ? "PTMono-Bold" : "PTMono-Regular", size: size)
                ?? NSFont.monospacedSystemFont(ofSize: size, weight: bold ? .semibold : .regular)
        default: // "sf_mono"
            base = NSFont.monospacedSystemFont(ofSize: size, weight: bold ? .semibold : .regular)
        }

        if italic {
            base = NSFontManager.shared.convert(base, toHaveTrait: .italicFontMask)
        }
        fontCache[key] = base
        return base
    }

    private func uiFont(size: CGFloat, weight: NSFont.Weight) -> NSFont {
        return NSFont.systemFont(ofSize: size, weight: weight)
    }

    private func insetMetrics(for preset: String, w: CGFloat, h: CGFloat) -> (headerTop: CGFloat, headerSide: CGFloat, bodySide: CGFloat, bodyBottom: CGFloat) {
        switch preset.lowercased() {
        case "none":
            return (round(h * 0.008), round(w * 0.016), round(w * 0.016), round(h * 0.018))
        case "tight":
            return (round(h * 0.014), round(w * 0.032), round(w * 0.028), round(h * 0.044))
        case "wide":
            return (round(h * 0.032), round(w * 0.068), round(w * 0.060), round(h * 0.094))
        default: // "normal"
            return (round(h * 0.022), round(w * 0.048), round(w * 0.042), round(h * 0.068))
        }
    }

    private func lineHeightFactor(for spacing: String) -> CGFloat {
        switch spacing.lowercased() {
        case "compact": return 1.24
        case "relaxed": return 1.54
        default: return 1.36
        }
    }

    func render(payload: FramePayload) -> Data {
        var buffer = Data(count: frameSize)
        buffer.withUnsafeMutableBytes { rawPtr in
            guard let baseAddress = rawPtr.baseAddress else { return }
            let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
            guard let ctx = CGContext(
                data: baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: bytesPerRow,
                space: colorSpace,
                bitmapInfo: bitmapInfo
            ) else { return }

            ctx.setAllowsAntialiasing(true)
            ctx.setShouldAntialias(true)
            ctx.setAllowsFontSmoothing(true)
            ctx.setShouldSmoothFonts(true)

            let w = CGFloat(width)
            let h = CGFloat(height)
            let theme = themePalette(for: payload.theme ?? "midnight")
            let insets = insetMetrics(for: payload.cornerInset ?? "normal", w: w, h: h)
            let showHeader = payload.showHeader ?? true
            let showClock = payload.showClock ?? true
            let statusEdgeGlow = payload.statusEdgeGlow ?? false
            let st = statusPalette(for: payload.status ?? "live", isLight: theme.isLight)
            let fontFamily = payload.fontFamily ?? "sf_mono"

            // 1. Background
            ctx.setFillColor(theme.bg)
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))

            let bodyTopEdgeY: CGFloat
            let bodyTopPad: CGFloat

            if showHeader {
                let headerContentH = round(h * 0.066)
                let headerTotalH = insets.headerTop + headerContentH
                let headerBottomY = h - headerTotalH
                bodyTopEdgeY = headerBottomY
                bodyTopPad = round(h * 0.018)

                // Header bar background
                ctx.setFillColor(theme.headerBg)
                ctx.fill(CGRect(x: 0, y: headerBottomY, width: w, height: headerTotalH))

                ctx.setFillColor(theme.border)
                ctx.fill(CGRect(x: insets.bodySide, y: headerBottomY, width: w - insets.bodySide * 2, height: 1.0))

                // Status pill
                let statusLabel = (payload.statusText?.isEmpty == false ? payload.statusText! : st.label)
                let pillAttr = NSAttributedString(string: statusLabel, attributes: [
                    .font: uiFont(size: 14, weight: .bold),
                    .foregroundColor: st.pillText,
                ])
                let pillLine = CTLineCreateWithAttributedString(pillAttr)
                let pillTextW = ceil(CGFloat(CTLineGetTypographicBounds(pillLine, nil, nil, nil)))
                let pillH: CGFloat = 28
                let pillW = pillTextW + 32
                let pillX = insets.headerSide
                let pillY = headerBottomY + (headerContentH - pillH) / 2.0

                let pillPath = CGPath(roundedRect: CGRect(x: pillX, y: pillY, width: pillW, height: pillH), cornerWidth: 14, cornerHeight: 14, transform: nil)
                ctx.setFillColor(st.pillBg)
                ctx.addPath(pillPath)
                ctx.fillPath()

                ctx.setFillColor(st.dot)
                ctx.fillEllipse(in: CGRect(x: pillX + 10, y: pillY + (pillH - 8) / 2.0, width: 8, height: 8))

                ctx.textPosition = CGPoint(x: pillX + 23, y: pillY + 9)
                CTLineDraw(pillLine, ctx)

                // Right side: optional Clock + Mode Pill
                var rightEdge = w - insets.headerSide
                let textBaselineInHeader = headerBottomY + (headerContentH - 17) / 2.0 + 3
                if showClock, let clock = payload.clock, !clock.isEmpty {
                    let clockAttr = NSAttributedString(string: clock, attributes: [
                        .font: monoFont(family: "sf_mono", size: 16, bold: true, italic: false),
                        .foregroundColor: theme.dimFg,
                    ])
                    let clockLine = CTLineCreateWithAttributedString(clockAttr)
                    let cw = ceil(CGFloat(CTLineGetTypographicBounds(clockLine, nil, nil, nil)))
                    ctx.textPosition = CGPoint(x: rightEdge - cw, y: textBaselineInHeader)
                    CTLineDraw(clockLine, ctx)
                    rightEdge -= (cw + 14)
                }

                if let mode = payload.mode, !mode.isEmpty {
                    let modeAttr = NSAttributedString(string: mode.uppercased(), attributes: [
                        .font: uiFont(size: 13, weight: .semibold),
                        .foregroundColor: theme.modeFg,
                    ])
                    let modeLine = CTLineCreateWithAttributedString(modeAttr)
                    let mw = ceil(CGFloat(CTLineGetTypographicBounds(modeLine, nil, nil, nil)))
                    let mpW = mw + 18
                    let mpH: CGFloat = 24
                    let mpX = rightEdge - mpW
                    let mpY = headerBottomY + (headerContentH - mpH) / 2.0
                    let mpPath = CGPath(roundedRect: CGRect(x: mpX, y: mpY, width: mpW, height: mpH), cornerWidth: 6, cornerHeight: 6, transform: nil)
                    ctx.setFillColor(theme.modeBg)
                    ctx.addPath(mpPath)
                    ctx.fillPath()
                    ctx.textPosition = CGPoint(x: mpX + 9, y: mpY + 7)
                    CTLineDraw(modeLine, ctx)
                    rightEdge = mpX - 14
                }

                // Title
                let titleX = pillX + pillW + 14
                let maxTitleW = max(80, rightEdge - titleX)
                let fullTitle = payload.subtitle?.isEmpty == false ? "\(payload.title)  ·  \(payload.subtitle!)" : payload.title
                let titleAttr = NSAttributedString(string: fullTitle, attributes: [
                    .font: uiFont(size: 17, weight: .semibold),
                    .foregroundColor: theme.defaultFg,
                ])
                let rawTitleLine = CTLineCreateWithAttributedString(titleAttr)
                let truncToken = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: [
                    .font: uiFont(size: 17, weight: .semibold),
                    .foregroundColor: theme.dimFg,
                ]))
                let titleLine = CTLineCreateTruncatedLine(rawTitleLine, Double(maxTitleW), .end, truncToken) ?? rawTitleLine
                ctx.textPosition = CGPoint(x: titleX, y: textBaselineInHeader)
                CTLineDraw(titleLine, ctx)
            } else {
                bodyTopEdgeY = h
                bodyTopPad = insets.bodyBottom
            }

            // Optional subtle status accent bar at very top edge (great when header is hidden)
            if statusEdgeGlow {
                let barH: CGFloat = 6.0
                let barInset = insets.headerSide
                let barPath = CGPath(
                    roundedRect: CGRect(x: barInset, y: h - barH - 4, width: w - barInset * 2, height: barH),
                    cornerWidth: 3, cornerHeight: 3, transform: nil
                )
                ctx.setFillColor(st.dot)
                ctx.addPath(barPath)
                ctx.fillPath()
            }

            // 6. Terminal Lines
            let fontSize = max(10, min(32, payload.fontSize ?? 18))
            let lineHeight = round(fontSize * lineHeightFactor(for: payload.lineSpacing ?? "normal"))
            let usableW = w - insets.bodySide * 2
            let usableH = bodyTopEdgeY - bodyTopPad - insets.bodyBottom
            let maxVisibleLines = max(1, Int(floor(usableH / lineHeight)))
            let linesToDraw = Array(payload.lines.suffix(maxVisibleLines))

            // Build CTLines first so we can support crisp centered block alignment if requested
            var builtLines: [(CTLine?, CGFloat)] = []
            var maxBlockWidth: CGFloat = 0

            for spans in linesToDraw {
                if spans.isEmpty {
                    builtLines.append((nil, 0))
                    continue
                }
                let combined = NSMutableAttributedString()
                for span in spans {
                    if span.t.isEmpty { continue }
                    let font = monoFont(family: fontFamily, size: fontSize, bold: span.b ?? false, italic: span.i ?? false)
                    var attrs: [NSAttributedString.Key: Any] = [
                        .font: font,
                        .foregroundColor: span.fg.map(nsColor(hex:)) ?? theme.defaultFg,
                    ]
                    if let bgHex = span.bg {
                        attrs[.backgroundColor] = nsColor(hex: bgHex)
                    }
                    combined.append(NSAttributedString(string: span.t, attributes: attrs))
                }
                if combined.length == 0 {
                    builtLines.append((nil, 0))
                    continue
                }
                let ctLine = CTLineCreateWithAttributedString(combined)
                let lw = CGFloat(CTLineGetTypographicBounds(ctLine, nil, nil, nil))
                if lw > maxBlockWidth { maxBlockWidth = lw }
                builtLines.append((ctLine, lw))
            }

            let isCentered = (payload.alignment?.lowercased() == "center")
            let blockStartX: CGFloat
            if isCentered && maxBlockWidth > 0 && maxBlockWidth < usableW {
                blockStartX = insets.bodySide + floor((usableW - maxBlockWidth) / 2.0)
            } else {
                blockStartX = insets.bodySide
            }

            ctx.saveGState()
            ctx.clip(to: CGRect(x: insets.bodySide, y: insets.bodyBottom, width: usableW, height: usableH))

            for (idx, item) in builtLines.enumerated() {
                guard let ctLine = item.0 else { continue }
                let lineTopY = bodyTopEdgeY - bodyTopPad - CGFloat(idx) * lineHeight
                let baselineY = lineTopY - fontSize - (lineHeight - fontSize) * 0.24

                let runs = CTLineGetGlyphRuns(ctLine) as NSArray
                for runObj in runs {
                    let run = runObj as! CTRun
                    let attrs = CTRunGetAttributes(run) as NSDictionary
                    if let bg = attrs[NSAttributedString.Key.backgroundColor] as? NSColor {
                        let range = CTRunGetStringRange(run)
                        let xStart = CTLineGetOffsetForStringIndex(ctLine, range.location, nil)
                        let xEnd = CTLineGetOffsetForStringIndex(ctLine, range.location + range.length, nil)
                        ctx.setFillColor(bg.cgColor)
                        ctx.fill(CGRect(x: blockStartX + xStart, y: lineTopY - lineHeight + 2, width: max(0, xEnd - xStart), height: lineHeight))
                    }
                }

                ctx.textPosition = CGPoint(x: blockStartX, y: baselineY)
                CTLineDraw(ctLine, ctx)
            }
            ctx.restoreGState()

            if let pngPath = payload.savePng, !pngPath.isEmpty, let cgImg = ctx.makeImage() {
                let rep = NSBitmapImageRep(cgImage: cgImg)
                if let pngData = rep.representation(using: .png, properties: [:]) {
                    let tmpUrl = URL(fileURLWithPath: pngPath + ".tmp")
                    let dstUrl = URL(fileURLWithPath: pngPath)
                    try? pngData.write(to: tmpUrl)
                    _ = try? FileManager.default.replaceItemAt(dstUrl, withItemAt: tmpUrl)
                }
            }
        }
        return buffer
    }
}

// MARK: - CLI Entrypoint

func parseIntArg(_ flag: String, defaultValue: Int) -> Int {
    let args = CommandLine.arguments
    if let idx = args.firstIndex(of: flag), idx + 1 < args.count, let v = Int(args[idx + 1]) {
        return v
    }
    return defaultValue
}

let width = parseIntArg("--width", defaultValue: 1280)
let height = parseIntArg("--height", defaultValue: 720)
let fps = max(1, min(30, parseIntArg("--fps", defaultValue: 10)))

let renderer = TerminalRenderer(width: width, height: height)

let bootPayload = FramePayload(
    title: "RexPiP",
    subtitle: "Connecting to Rex…",
    status: "working",
    statusText: "STARTING",
    mode: "AUTO",
    clock: "--:--:--",
    fontSize: 18,
    fontFamily: "sf_mono",
    lineSpacing: "normal",
    cornerInset: "normal",
    alignment: "left",
    showHeader: true,
    showClock: true,
    statusEdgeGlow: false,
    theme: "midnight",
    terminalCols: nil,
    lines: [
        [SpanItem(t: "Connecting to local Rex server…", fg: "#7DD3FC", bg: nil, b: true, i: false)],
    ],
    savePng: nil
)

final class FrameStore: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Data
    private var stdinClosed = false

    init(initial: Data) {
        self.current = initial
    }

    func update(_ data: Data) {
        lock.lock()
        current = data
        lock.unlock()
    }

    func snapshot() -> (Data, Bool) {
        lock.lock()
        let copy = current
        let closed = stdinClosed
        lock.unlock()
        return (copy, closed)
    }

    func markClosed() {
        lock.lock()
        stdinClosed = true
        lock.unlock()
    }
}

let store = FrameStore(initial: renderer.render(payload: bootPayload))

DispatchQueue.global(qos: .userInitiated).async {
    let decoder = JSONDecoder()
    while let line = readLine(strippingNewline: true) {
        if line.isEmpty { continue }
        guard let data = line.data(using: .utf8),
              let payload = try? decoder.decode(FramePayload.self, from: data)
        else { continue }
        let frame = renderer.render(payload: payload)
        store.update(frame)
    }
    store.markClosed()
}

signal(SIGPIPE, SIG_IGN)

let intervalNs: UInt64 = 1_000_000_000 / UInt64(fps)
var nextTick = DispatchTime.now().uptimeNanoseconds

while true {
    let (frame, closed) = store.snapshot()
    if closed { break }

    let written = frame.withUnsafeBytes { ptr -> Bool in
        guard let base = ptr.baseAddress else { return false }
        var total = 0
        while total < ptr.count {
            let n = write(STDOUT_FILENO, base.advanced(by: total), ptr.count - total)
            if n <= 0 {
                return false
            }
            total += n
        }
        return true
    }
    if !written { break }

    nextTick += intervalNs
    let now = DispatchTime.now().uptimeNanoseconds
    if nextTick > now {
        let sleepNs = nextTick - now
        var ts = timespec(tv_sec: Int(sleepNs / 1_000_000_000), tv_nsec: Int(sleepNs % 1_000_000_000))
        nanosleep(&ts, nil)
    } else if now - nextTick > intervalNs * 5 {
        nextTick = now
    }
}
