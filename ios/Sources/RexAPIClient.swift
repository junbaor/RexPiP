/**
 * [INPUT]: depends on Foundation, SwiftUI Color, UIKit UIImage, and Mac RexPiP `/api/state`, `/api/target`, `/api/preview.png`
 * [OUTPUT]: exports display customization enums (themes, fonts, aspect ratios, spacing, insets, alignment), RexServerState, RexConfigReply, and RexAPIClient
 * [POS]: Network and domain models in ios/Sources/ communicating with the Mac streaming server
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */

import Foundation
import SwiftUI
import UIKit

enum RexFontFamily: String, CaseIterable, Identifiable {
    case sfMono = "sf_mono"
    case googleSansCode = "google_sans_code"
    case menlo = "menlo"
    case monaco = "monaco"
    case ptMono = "pt_mono"

    var id: String { rawValue }
    var title: String {
        switch self {
        case .sfMono: return "SF Mono"
        case .googleSansCode: return "Google Sans Code"
        case .menlo: return "Menlo"
        case .monaco: return "Monaco"
        case .ptMono: return "PT Mono"
        }
    }
}

enum RexAspectRatio: String, CaseIterable, Identifiable {
    case wide16x9 = "16:9"
    case balanced3x2 = "3:2"
    case tall4x3 = "4:3"

    var id: String { rawValue }
    var title: String {
        switch self {
        case .wide16x9: return "16:9 宽屏"
        case .balanced3x2: return "3:2 均衡"
        case .tall4x3: return "4:3 高屏"
        }
    }

    var ratio: CGFloat {
        switch self {
        case .wide16x9: return 16.0 / 9.0
        case .balanced3x2: return 3.0 / 2.0
        case .tall4x3: return 4.0 / 3.0
        }
    }
}

enum RexLineSpacing: String, CaseIterable, Identifiable {
    case compact
    case normal
    case relaxed

    var id: String { rawValue }
    var title: String {
        switch self {
        case .compact: return "紧凑"
        case .normal: return "标准"
        case .relaxed: return "宽松"
        }
    }
}

enum RexCornerInset: String, CaseIterable, Identifiable {
    case none
    case tight
    case normal
    case wide

    var id: String { rawValue }
    var title: String {
        switch self {
        case .none: return "关闭"
        case .tight: return "微调"
        case .normal: return "标准"
        case .wide: return "宽松"
        }
    }
}

enum RexAlignment: String, CaseIterable, Identifiable {
    case left
    case center

    var id: String { rawValue }
    var title: String {
        switch self {
        case .left: return "靠左"
        case .center: return "居中"
        }
    }
}

enum RexCanvasTheme: String, CaseIterable, Identifiable {
    case midnight
    case oled
    case graphite
    case nord
    case espresso
    case paper

    var id: String { rawValue }
    var title: String {
        switch self {
        case .midnight: return "午夜蓝"
        case .oled: return "纯黑"
        case .graphite: return "石墨灰"
        case .nord: return "北欧雾"
        case .espresso: return "暖琥珀"
        case .paper: return "暖白纸"
        }
    }

    var swatchBackground: Color {
        switch self {
        case .midnight: return Color(red: 0.043, green: 0.059, blue: 0.090)
        case .oled: return .black
        case .graphite: return Color(red: 0.110, green: 0.110, blue: 0.118)
        case .nord: return Color(red: 0.141, green: 0.161, blue: 0.200)
        case .espresso: return Color(red: 0.090, green: 0.075, blue: 0.067)
        case .paper: return Color(red: 0.980, green: 0.969, blue: 0.949)
        }
    }

    var swatchHeader: Color {
        switch self {
        case .midnight: return Color(red: 0.071, green: 0.098, blue: 0.149)
        case .oled: return Color(red: 0.055, green: 0.055, blue: 0.065)
        case .graphite: return Color(red: 0.145, green: 0.145, blue: 0.157)
        case .nord: return Color(red: 0.180, green: 0.204, blue: 0.251)
        case .espresso: return Color(red: 0.129, green: 0.106, blue: 0.094)
        case .paper: return Color(red: 0.945, green: 0.925, blue: 0.890)
        }
    }

    var swatchAccent: Color {
        switch self {
        case .midnight: return Color(red: 0.220, green: 0.741, blue: 0.973)
        case .oled: return Color(red: 0.392, green: 0.824, blue: 1.0)
        case .graphite: return Color(red: 0.392, green: 0.824, blue: 1.0)
        case .nord: return Color(red: 0.533, green: 0.753, blue: 0.816)
        case .espresso: return Color(red: 0.965, green: 0.757, blue: 0.467)
        case .paper: return Color(red: 0.0, green: 0.478, blue: 1.0)
        }
    }

    var swatchLinePrimary: Color {
        self == .paper ? Color(red: 0.12, green: 0.11, blue: 0.10).opacity(0.75) : Color.white.opacity(0.78)
    }

    var swatchLineSecondary: Color {
        self == .paper ? Color(red: 0.43, green: 0.40, blue: 0.37).opacity(0.45) : Color.white.opacity(0.32)
    }
}

struct RexBlockInfo: Codable, Identifiable, Equatable {
    let sessionId: String
    let sessionLabel: String
    let windowId: String
    let windowLabel: String
    let blockId: String
    let label: String
    let title: String?
    let status: String?
    let columns: Int?
    let isFocused: Bool?

    var id: String { blockId }

    var displayTitle: String {
        if let t = title, !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return t
        }
        return label
    }

    var statusLabel: String {
        switch (status ?? "live").lowercased() {
        case "working", "running", "busy": return "运行中"
        case "waiting", "blocked", "attention", "needs_input": return "等待确认"
        case "done", "finished", "success": return "已完成"
        case "failed", "error": return "异常"
        default: return "在线"
        }
    }

    enum CodingKeys: String, CodingKey {
        case sessionId = "session_id"
        case sessionLabel = "session_label"
        case windowId = "window_id"
        case windowLabel = "window_label"
        case blockId = "block_id"
        case label
        case title
        case status
        case columns
        case isFocused = "is_focused"
    }
}

struct RexWindowInfo: Codable, Identifiable, Equatable {
    let windowId: String
    let label: String
    let isActive: Bool
    let focusedBlockId: String?
    let blocks: [RexBlockInfo]

    var id: String { windowId }

    enum CodingKeys: String, CodingKey {
        case windowId = "window_id"
        case label
        case isActive = "is_active"
        case focusedBlockId = "focused_block_id"
        case blocks
    }
}

struct RexSessionInfo: Codable, Identifiable, Equatable {
    let sessionId: String
    let label: String
    let activeWindowId: String?
    let windows: [RexWindowInfo]

    var id: String { sessionId }

    enum CodingKeys: String, CodingKey {
        case sessionId = "session_id"
        case label
        case activeWindowId = "active_window_id"
        case windows
    }
}

struct RexConfigReply: Codable {
    let ok: Bool
    let renderSeq: Int?
    let streamGeneration: Int?
    let effectiveFontSize: Int?
    let canvasWidth: Int?
    let canvasHeight: Int?

    enum CodingKeys: String, CodingKey {
        case ok
        case renderSeq = "render_seq"
        case streamGeneration = "stream_generation"
        case effectiveFontSize = "effective_font_size"
        case canvasWidth = "canvas_width"
        case canvasHeight = "canvas_height"
    }
}

struct RexServerState: Codable, Equatable {
    let ok: Bool
    let mode: String
    let aspectRatio: String
    let canvasWidth: Int
    let canvasHeight: Int
    let autoFitWidth: Bool
    let fontSize: Int
    let effectiveFontSize: Int
    let fontFamily: String
    let lineSpacing: String
    let cornerInset: String
    let alignment: String
    let showHeader: Bool
    let showClock: Bool
    let statusEdgeGlow: Bool
    let theme: String
    let renderSeq: Int
    let streamGeneration: Int
    let pinnedBlockId: String?
    let activeTarget: RexBlockInfo?
    let sessions: [RexSessionInfo]
    let streamPath: String
    let tailscaleIp: String?
    let hlsReady: Bool
    let lastError: String?

    enum CodingKeys: String, CodingKey {
        case ok
        case mode
        case aspectRatio = "aspect_ratio"
        case canvasWidth = "canvas_width"
        case canvasHeight = "canvas_height"
        case autoFitWidth = "auto_fit_width"
        case fontSize = "font_size"
        case effectiveFontSize = "effective_font_size"
        case fontFamily = "font_family"
        case lineSpacing = "line_spacing"
        case cornerInset = "corner_inset"
        case alignment
        case showHeader = "show_header"
        case showClock = "show_clock"
        case statusEdgeGlow = "status_edge_glow"
        case theme
        case renderSeq = "render_seq"
        case streamGeneration = "stream_generation"
        case pinnedBlockId = "pinned_block_id"
        case activeTarget = "active_target"
        case sessions
        case streamPath = "stream_path"
        case tailscaleIp = "tailscale_ip"
        case hlsReady = "hls_ready"
        case lastError = "last_error"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = try c.decodeIfPresent(Bool.self, forKey: .ok) ?? false
        mode = try c.decodeIfPresent(String.self, forKey: .mode) ?? "auto"
        aspectRatio = try c.decodeIfPresent(String.self, forKey: .aspectRatio) ?? "16:9"
        canvasWidth = try c.decodeIfPresent(Int.self, forKey: .canvasWidth) ?? 1280
        canvasHeight = try c.decodeIfPresent(Int.self, forKey: .canvasHeight) ?? 720
        autoFitWidth = try c.decodeIfPresent(Bool.self, forKey: .autoFitWidth) ?? false
        fontSize = try c.decodeIfPresent(Int.self, forKey: .fontSize) ?? 18
        effectiveFontSize = try c.decodeIfPresent(Int.self, forKey: .effectiveFontSize) ?? fontSize
        fontFamily = try c.decodeIfPresent(String.self, forKey: .fontFamily) ?? "sf_mono"
        lineSpacing = try c.decodeIfPresent(String.self, forKey: .lineSpacing) ?? "normal"
        cornerInset = try c.decodeIfPresent(String.self, forKey: .cornerInset) ?? "normal"
        alignment = try c.decodeIfPresent(String.self, forKey: .alignment) ?? "left"
        showHeader = try c.decodeIfPresent(Bool.self, forKey: .showHeader) ?? true
        showClock = try c.decodeIfPresent(Bool.self, forKey: .showClock) ?? true
        statusEdgeGlow = try c.decodeIfPresent(Bool.self, forKey: .statusEdgeGlow) ?? false
        theme = try c.decodeIfPresent(String.self, forKey: .theme) ?? "midnight"
        renderSeq = try c.decodeIfPresent(Int.self, forKey: .renderSeq) ?? 0
        streamGeneration = try c.decodeIfPresent(Int.self, forKey: .streamGeneration) ?? 1
        pinnedBlockId = try c.decodeIfPresent(String.self, forKey: .pinnedBlockId)
        activeTarget = try? c.decodeIfPresent(RexBlockInfo.self, forKey: .activeTarget)
        sessions = try c.decodeIfPresent([RexSessionInfo].self, forKey: .sessions) ?? []
        streamPath = try c.decodeIfPresent(String.self, forKey: .streamPath) ?? "/hls/stream.m3u8"
        tailscaleIp = try c.decodeIfPresent(String.self, forKey: .tailscaleIp)
        hlsReady = try c.decodeIfPresent(Bool.self, forKey: .hlsReady) ?? false
        lastError = try c.decodeIfPresent(String.self, forKey: .lastError)
    }

    var allBlocks: [RexBlockInfo] {
        sessions.flatMap { $0.windows.flatMap { $0.blocks } }
    }
}

final class RexAPIClient {
    private let session: URLSession

    init() {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 4
        cfg.timeoutIntervalForResource = 6
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        self.session = URLSession(configuration: cfg)
    }

    static func normalizedBaseURL(_ raw: String) -> URL? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { return nil }
        if !s.hasPrefix("http://") && !s.hasPrefix("https://") {
            s = "http://" + s
        }
        while s.hasSuffix("/") {
            s.removeLast()
        }
        return URL(string: s)
    }

    func fetchState(baseURL: URL) async throws -> RexServerState {
        let url = baseURL.appendingPathComponent("api/state")
        let (data, response) = try await session.data(from: url)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return try JSONDecoder().decode(RexServerState.self, from: data)
    }

    func fetchPreviewImage(baseURL: URL, seq: Int) async -> UIImage? {
        var comps = URLComponents(url: baseURL.appendingPathComponent("api/preview.png"), resolvingAgainstBaseURL: false)
        comps?.queryItems = [URLQueryItem(name: "seq", value: "\(seq)")]
        guard let url = comps?.url else { return nil }
        do {
            let (data, response) = try await session.data(from: url)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else { return nil }
            return UIImage(data: data)
        } catch {
            return nil
        }
    }

    func updateConfig(
        baseURL: URL,
        mode: String? = nil,
        blockId: String? = nil,
        aspectRatio: String? = nil,
        autoFitWidth: Bool? = nil,
        fontSize: Int? = nil,
        fontFamily: String? = nil,
        lineSpacing: String? = nil,
        cornerInset: String? = nil,
        alignment: String? = nil,
        showHeader: Bool? = nil,
        showClock: Bool? = nil,
        statusEdgeGlow: Bool? = nil,
        theme: String? = nil
    ) async throws -> RexConfigReply {
        let url = baseURL.appendingPathComponent("api/target")
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        var payload: [String: Any] = [:]
        if let mode { payload["mode"] = mode }
        if let blockId { payload["block_id"] = blockId }
        if let aspectRatio { payload["aspect_ratio"] = aspectRatio }
        if let autoFitWidth { payload["auto_fit_width"] = autoFitWidth }
        if let fontSize { payload["font_size"] = fontSize }
        if let fontFamily { payload["font_family"] = fontFamily }
        if let lineSpacing { payload["line_spacing"] = lineSpacing }
        if let cornerInset { payload["corner_inset"] = cornerInset }
        if let alignment { payload["alignment"] = alignment }
        if let showHeader { payload["show_header"] = showHeader }
        if let showClock { payload["show_clock"] = showClock }
        if let statusEdgeGlow { payload["status_edge_glow"] = statusEdgeGlow }
        if let theme { payload["theme"] = theme }
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return try JSONDecoder().decode(RexConfigReply.self, from: data)
    }
}
