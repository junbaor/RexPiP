/**
 * [INPUT]: depends on SwiftUI, UIKit haptics, PiPPlayerController, and RexAPIClient
 * [OUTPUT]: exports ContentView — Apple HIG pinned-preview interface with instant WYSIWYG snapshot feedback, centered PiP button, terminal source list (auto-focus first), and visual theme/typography personalization
 * [POS]: Primary UI screen in ios/Sources/ following Apple Cupertino HIG craft
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */

import SwiftUI
import UIKit

private enum WorkspaceTab: String, CaseIterable, Identifiable {
    case terminals = "监控终端"
    case appearance = "画面外观"
    var id: String { rawValue }
}

private enum RexPiPDefaults {
    static var defaultServerURL: String {
        if let configured = Bundle.main.object(forInfoDictionaryKey: "RexPiPDefaultServerURL") as? String {
            let trimmed = configured.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, !trimmed.hasPrefix("$(") {
                return trimmed
            }
        }
        return "http://127.0.0.1:8787"
    }
}

struct ContentView: View {
    @AppStorage("rexpip_server_url") private var serverURLText: String = RexPiPDefaults.defaultServerURL
    @StateObject private var playerController = PiPPlayerController()

    @State private var selectedTab: WorkspaceTab = .terminals
    @State private var serverState: RexServerState?
    @State private var apiError: String?
    @State private var showServerSheet: Bool = false
    @State private var draftServerURL: String = ""

    // Instant preview overlay for <80ms feedback while adjusting settings
    @State private var instantPreviewImage: UIImage?
    @State private var clearPreviewTask: Task<Void, Never>?
    @State private var fontDebounceTask: Task<Void, Never>?
    @State private var lastStreamGeneration: Int = 1

    // Optimistic target selection state for 0ms checkmark response
    @State private var selectedMode: String = "auto"
    @State private var selectedPinnedBlockId: String?
    @State private var selectionEpoch: Int = 0

    // Display settings state
    @State private var aspectRatio: RexAspectRatio = .wide16x9
    @State private var autoFitWidth: Bool = false
    @State private var fontSize: Double = 18
    @State private var isDraggingFontSize: Bool = false
    @State private var fontFamily: RexFontFamily = .sfMono
    @State private var lineSpacing: RexLineSpacing = .normal
    @State private var cornerInset: RexCornerInset = .normal
    @State private var alignment: RexAlignment = .left
    @State private var canvasTheme: RexCanvasTheme = .midnight
    @State private var showHeader: Bool = true
    @State private var showClock: Bool = true
    @State private var statusEdgeGlow: Bool = false
    @State private var hasSyncedInitialConfig: Bool = false

    private let api = RexAPIClient()
    private let pollTimer = Timer.publish(every: 3.0, on: .main, in: .common).autoconnect()

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                pinnedTopStage
                Divider()
                scrollableWorkspace
            }
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
            .navigationTitle("RexPiP")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        reconnectStream()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .accessibilityLabel("重新连接实时流")

                    Button {
                        draftServerURL = serverURLText
                        showServerSheet = true
                    } label: {
                        Image(systemName: "gearshape")
                    }
                    .accessibilityLabel("服务器设置")
                }
            }
            .sheet(isPresented: $showServerSheet) {
                serverSettingsSheet
            }
            .onAppear {
                connectAndSync()
            }
            .onReceive(pollTimer) { _ in
                Task { await refreshState() }
            }
        }
    }

    // MARK: - Pinned Top Stage (Always Anchored!)

    private var pinnedTopStage: some View {
        VStack(spacing: 12) {
            // 1. Anchored Live Video Stage
            ZStack {
                PiPVideoContainerView(controller: playerController)

                // Instant WYSIWYG snapshot during appearance tuning (<80ms feedback)
                if let img = instantPreviewImage, !playerController.isPiPActive {
                    Image(uiImage: img)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .transition(.opacity)
                }

                if playerController.isPiPActive {
                    VStack(spacing: 6) {
                        Image(systemName: "pip.fill")
                            .font(.title2)
                            .foregroundStyle(.secondary)
                        Text("正在画中画中播放")
                            .font(.subheadline.weight(.semibold))
                        Text("可切换至其他 App 持续查看终端")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.ultraThinMaterial)
                } else if !playerController.isPlaying && instantPreviewImage == nil {
                    VStack(spacing: 8) {
                        ProgressView()
                        Text(playerController.lastPlaybackError ?? apiError ?? "正在连接推流服务…")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 16)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.ultraThinMaterial)
                }
            }
            .aspectRatio(aspectRatio.ratio, contentMode: .fit)
            .frame(maxWidth: .infinity)
            .frame(maxHeight: 214)
            .background(Color.black)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.5)
            )
            .shadow(color: Color.black.opacity(0.14), radius: 10, x: 0, y: 4)
            .animation(.easeInOut(duration: 0.2), value: aspectRatio)
            .animation(.easeOut(duration: 0.14), value: instantPreviewImage != nil)

            // 2. Centered Prominent Apple Action Button (Outside List + Explicit HStack -> Always Centered, Crisp White Icon & Label)
            Button {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                playerController.togglePiP()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: playerController.isPiPActive ? "pip.exit" : "pip.enter")
                        .font(.body.weight(.semibold))
                        .symbolRenderingMode(.monochrome)
                    Text(playerController.isPiPActive ? "退出画中画" : "开启画中画")
                        .font(.headline)
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .tint(playerController.isPiPActive ? .orange : .accentColor)
            .disabled(!playerController.isPiPSupported)

            // 3. Subtle Telemetry Strip
            HStack(spacing: 6) {
                Circle()
                    .fill(connectionDotColor)
                    .frame(width: 7, height: 7)
                if let err = playerController.lastPlaybackError ?? apiError {
                    Text(err)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .lineLimit(1)
                } else {
                    Text(telemetryLine)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .lineLimit(1)
                }
                Spacer()
            }
            .padding(.horizontal, 2)

            // 4. Apple Native Segmented Tab Switcher
            Picker("功能分区", selection: $selectedTab) {
                ForEach(WorkspaceTab.allCases) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 12)
        .background(Color(.systemGroupedBackground))
    }

    // MARK: - Bottom Scrollable Workspace

    @ViewBuilder
    private var scrollableWorkspace: some View {
        List {
            switch selectedTab {
            case .terminals:
                terminalSelectionSection
                pipBehaviorSection
            case .appearance:
                themeSwatchSection
                typographySection
                frameAndCornerSection
                statusIndicatorSection
            }
        }
        .listStyle(.insetGrouped)
        .contentMargins(.top, 10, for: .scrollContent)
        .refreshable {
            await refreshState()
        }
    }

    // MARK: - Tab 1: Terminals

    private var terminalSelectionSection: some View {
        Section {
            let isAuto = selectedMode == "auto"

            // Row 1: Always Auto-Track Focus
            Button {
                UISelectionFeedbackGenerator().selectionChanged()
                selectionEpoch += 1
                selectedMode = "auto"
                selectedPinnedBlockId = nil
                pushConfig(mode: "auto", triggerInstantPreview: true)
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "scope")
                        .font(.body.weight(.medium))
                        .foregroundStyle(isAuto ? Color.accentColor : .secondary)
                        .frame(width: 24)

                    VStack(alignment: .leading, spacing: 2) {
                        Text("自动追踪焦点")
                            .font(.body)
                            .foregroundStyle(.primary)
                        if isAuto, let target = serverState?.activeTarget {
                            Text("当前：\(target.displayTitle)")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        } else {
                            Text("始终同步 Rex 中当前聚焦的终端")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 8)

                    if isAuto {
                        Image(systemName: "checkmark")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(Color.accentColor)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            // Rows 2..N: Specific Rex terminals
            let blocks = serverState?.allBlocks ?? []
            if blocks.isEmpty {
                HStack(spacing: 12) {
                    Image(systemName: "terminal")
                        .foregroundStyle(.tertiary)
                        .frame(width: 24)
                    Text("暂未发现活跃终端")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            } else {
                ForEach(blocks) { block in
                    let isPinned = !isAuto && selectedPinnedBlockId == block.blockId
                    Button {
                        UISelectionFeedbackGenerator().selectionChanged()
                        selectionEpoch += 1
                        selectedMode = "pin"
                        selectedPinnedBlockId = block.blockId
                        pushConfig(mode: "pin", blockId: block.blockId, triggerInstantPreview: true)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "terminal")
                                .font(.body)
                                .foregroundStyle(isPinned ? Color.accentColor : .secondary)
                                .frame(width: 24)

                            VStack(alignment: .leading, spacing: 3) {
                                Text(block.displayTitle)
                                    .font(.body)
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)

                                HStack(spacing: 5) {
                                    Circle()
                                        .fill(statusColor(block.status))
                                        .frame(width: 6, height: 6)
                                    Text(block.statusLabel)
                                        .font(.caption)
                                        .foregroundStyle(statusColor(block.status))
                                    if let cols = block.columns {
                                        Text("·")
                                            .font(.caption)
                                            .foregroundStyle(.tertiary)
                                        Text("\(cols) 列")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .monospacedDigit()
                                    }
                                    Text("·")
                                        .font(.caption)
                                        .foregroundStyle(.tertiary)
                                    Text(block.sessionLabel)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }

                            Spacer(minLength: 8)

                            if isPinned {
                                Image(systemName: "checkmark")
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        } header: {
            Text("终端源")
        } footer: {
            Text("下拉可刷新列表；点击特定终端即可固定监控，画面实时切过去。")
        }
    }

    private var pipBehaviorSection: some View {
        Section {
            Toggle(isOn: $playerController.autoPiPOnBackground) {
                Label("切回桌面自动画中画", systemImage: "rectangle.inset.bottomright.filled")
            }
        } header: {
            Text("悬浮行为")
        }
    }

    // MARK: - Tab 2: Appearance & Personalization (Apple Designer Style)

    private var themeSwatchSection: some View {
        Section {
            ThemeSwatchStrip(selectedTheme: $canvasTheme) { theme in
                pushConfig(theme: theme.rawValue)
            }
            .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
        } header: {
            Text("画布主题")
        }
    }

    private var typographySection: some View {
        Section {
            Toggle(isOn: $autoFitWidth) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("自动适配列宽")
                    Text(autoFitSubtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .onChange(of: autoFitWidth) { _, newValue in
                guard hasSyncedInitialConfig, newValue != serverState?.autoFitWidth else { return }
                UISelectionFeedbackGenerator().selectionChanged()
                pushConfig(autoFitWidth: newValue)
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("字号大小")
                    Spacer()
                    Text("\(displayedFontSize) pt")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }

                HStack(spacing: 12) {
                    Image(systemName: "textformat.size.smaller")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)

                    Slider(value: $fontSize, in: 11...28, step: 1) {
                        Text("字号大小")
                    } onEditingChanged: { editing in
                        isDraggingFontSize = editing
                        if !editing {
                            fontDebounceTask?.cancel()
                            UISelectionFeedbackGenerator().selectionChanged()
                            pushConfig(fontSize: Int(fontSize))
                        }
                    }
                    .disabled(autoFitWidth)
                    .onChange(of: fontSize) { _, newVal in
                        guard hasSyncedInitialConfig, isDraggingFontSize, !autoFitWidth else { return }
                        fontDebounceTask?.cancel()
                        fontDebounceTask = Task {
                            try? await Task.sleep(for: .milliseconds(110))
                            guard !Task.isCancelled else { return }
                            pushConfig(fontSize: Int(newVal))
                        }
                    }

                    Image(systemName: "textformat.size.larger")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
            }
            .padding(.vertical, 2)
            .opacity(autoFitWidth ? 0.45 : 1.0)

            Picker("等宽字体", selection: $fontFamily) {
                ForEach(RexFontFamily.allCases) { item in
                    Text(item.title).tag(item)
                }
            }
            .onChange(of: fontFamily) { _, newValue in
                guard hasSyncedInitialConfig, newValue.rawValue != serverState?.fontFamily else { return }
                UISelectionFeedbackGenerator().selectionChanged()
                pushConfig(fontFamily: newValue.rawValue)
            }

            Picker("行距", selection: $lineSpacing) {
                ForEach(RexLineSpacing.allCases) { item in
                    Text(item.title).tag(item)
                }
            }
            .onChange(of: lineSpacing) { _, newValue in
                guard hasSyncedInitialConfig, newValue.rawValue != serverState?.lineSpacing else { return }
                UISelectionFeedbackGenerator().selectionChanged()
                pushConfig(lineSpacing: newValue.rawValue)
            }

            Picker("内容对齐", selection: $alignment) {
                ForEach(RexAlignment.allCases) { item in
                    Text(item.title).tag(item)
                }
            }
            .onChange(of: alignment) { _, newValue in
                guard hasSyncedInitialConfig, newValue.rawValue != serverState?.alignment else { return }
                UISelectionFeedbackGenerator().selectionChanged()
                pushConfig(alignment: newValue.rawValue)
            }
        } header: {
            Text("字体与排版")
        }
    }

    private var frameAndCornerSection: some View {
        Section {
            Picker("画面比例", selection: $aspectRatio) {
                ForEach(RexAspectRatio.allCases) { item in
                    Text(item.title).tag(item)
                }
            }
            .onChange(of: aspectRatio) { _, newValue in
                guard hasSyncedInitialConfig, newValue.rawValue != serverState?.aspectRatio else { return }
                UISelectionFeedbackGenerator().selectionChanged()
                pushConfig(aspectRatio: newValue.rawValue)
            }

            Picker("圆角避让", selection: $cornerInset) {
                ForEach(RexCornerInset.allCases) { item in
                    Text(item.title).tag(item)
                }
            }
            .onChange(of: cornerInset) { _, newValue in
                guard hasSyncedInitialConfig, newValue.rawValue != serverState?.cornerInset else { return }
                UISelectionFeedbackGenerator().selectionChanged()
                pushConfig(cornerInset: newValue.rawValue)
            }
        } header: {
            Text("画幅与圆角")
        } footer: {
            Text("Mac 分屏较窄时推荐切换为「4:3 高屏」或开启「居中对齐」，可消除右侧留白并增加纵向行数。")
        }
    }

    private var statusIndicatorSection: some View {
        Section {
            Toggle("显示顶部状态栏", isOn: $showHeader)
                .onChange(of: showHeader) { _, newValue in
                    guard hasSyncedInitialConfig, newValue != serverState?.showHeader else { return }
                    pushConfig(showHeader: newValue)
                }

            if showHeader {
                Toggle("显示实时时钟", isOn: $showClock)
                    .onChange(of: showClock) { _, newValue in
                        guard hasSyncedInitialConfig, newValue != serverState?.showClock else { return }
                        pushConfig(showClock: newValue)
                    }
            }

            Toggle(isOn: $statusEdgeGlow) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("顶部状态微光条")
                    Text("隐藏状态栏时仍可通过顶边色条感知运行与等待状态")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .onChange(of: statusEdgeGlow) { _, newValue in
                guard hasSyncedInitialConfig, newValue != serverState?.statusEdgeGlow else { return }
                pushConfig(statusEdgeGlow: newValue)
            }
        } header: {
            Text("状态指示")
        }
    }

    // MARK: - Server Sheet

    private var serverSettingsSheet: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("http://<mac-tailscale-ip>:8787", text: $draftServerURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .font(.system(.body, design: .monospaced))
                } header: {
                    Text("Mac 推流服务地址")
                } footer: {
                    Text("填写运行 rex_pip_server.py 的 Mac 地址（推荐使用 Tailscale IP 或局域网 IP）。")
                }
            }
            .navigationTitle("服务器设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { showServerSheet = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        serverURLText = draftServerURL.trimmingCharacters(in: .whitespacesAndNewlines)
                        showServerSheet = false
                        connectAndSync()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
        .presentationDetents([.medium])
    }

    // MARK: - Computed Helpers

    private var displayedFontSize: Int {
        if autoFitWidth {
            return serverState?.effectiveFontSize ?? Int(fontSize)
        }
        return Int(fontSize)
    }

    private var autoFitSubtitle: String {
        if let cols = serverState?.activeTarget?.columns {
            return "根据当前终端 \(cols) 列自动计算铺满字号"
        }
        return "按终端实际列宽自动匹配不折行字号"
    }

    private var telemetryLine: String {
        var parts = [playerController.playbackStatusText]
        if let cols = serverState?.activeTarget?.columns {
            parts.append("\(cols) 列")
        }
        if let st = serverState {
            parts.append("\(st.canvasWidth)×\(st.canvasHeight)")
            parts.append("\(st.effectiveFontSize) pt")
        }
        return parts.joined(separator: " · ")
    }

    private var connectionDotColor: Color {
        if playerController.lastPlaybackError != nil || apiError != nil {
            return .red
        }
        if playerController.isPiPActive {
            return .green
        }
        return playerController.isPlaying ? .accentColor : .orange
    }

    private func statusColor(_ status: String?) -> Color {
        switch (status ?? "live").lowercased() {
        case "working", "running", "busy": return .blue
        case "waiting", "blocked", "attention", "needs_input": return .orange
        case "done", "finished", "success": return .green
        case "failed", "error": return .red
        default: return .green
        }
    }

    // MARK: - Network Actions

    private func connectAndSync() {
        guard let baseURL = RexAPIClient.normalizedBaseURL(serverURLText) else {
            apiError = "服务器地址格式无效"
            return
        }
        playerController.connect(baseURL: baseURL)
        Task { await refreshState() }
    }

    private func reconnectStream() {
        guard let baseURL = RexAPIClient.normalizedBaseURL(serverURLText) else { return }
        instantPreviewImage = nil
        playerController.reconnectLiveEdge(baseURL: baseURL)
        Task { await refreshState() }
    }

    private func refreshState() async {
        guard let baseURL = RexAPIClient.normalizedBaseURL(serverURLText) else { return }
        let capturedEpoch = await MainActor.run { self.selectionEpoch }
        do {
            let st = try await api.fetchState(baseURL: baseURL)
            await MainActor.run {
                let genChanged = self.hasSyncedInitialConfig && st.streamGeneration != self.lastStreamGeneration
                self.lastStreamGeneration = st.streamGeneration
                self.serverState = st
                self.apiError = nil
                if capturedEpoch == self.selectionEpoch {
                    self.selectedMode = st.mode
                    self.selectedPinnedBlockId = st.pinnedBlockId
                }

                if let ar = RexAspectRatio(rawValue: st.aspectRatio) {
                    self.aspectRatio = ar
                }
                self.autoFitWidth = st.autoFitWidth
                if !self.isDraggingFontSize {
                    self.fontSize = Double(st.fontSize)
                }
                if let ff = RexFontFamily(rawValue: st.fontFamily) {
                    self.fontFamily = ff
                }
                if let ls = RexLineSpacing(rawValue: st.lineSpacing) {
                    self.lineSpacing = ls
                }
                if let ci = RexCornerInset(rawValue: st.cornerInset) {
                    self.cornerInset = ci
                }
                if let al = RexAlignment(rawValue: st.alignment) {
                    self.alignment = al
                }
                if let th = RexCanvasTheme(rawValue: st.theme) {
                    self.canvasTheme = th
                }
                self.showHeader = st.showHeader
                self.showClock = st.showClock
                self.statusEdgeGlow = st.statusEdgeGlow
                self.hasSyncedInitialConfig = true

                if genChanged {
                    self.scheduleStreamReconnect(baseURL: baseURL)
                }
            }
        } catch {
            await MainActor.run {
                self.apiError = "无法连接服务：\(error.localizedDescription)"
            }
        }
    }

    private func scheduleStreamReconnect(baseURL: URL) {
        Task {
            try? await Task.sleep(for: .milliseconds(900))
            await MainActor.run {
                self.playerController.reconnectLiveEdge(baseURL: baseURL)
            }
        }
    }

    private func pushConfig(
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
        theme: String? = nil,
        triggerInstantPreview: Bool = true
    ) {
        guard let baseURL = RexAPIClient.normalizedBaseURL(serverURLText) else { return }
        Task {
            do {
                let reply = try await api.updateConfig(
                    baseURL: baseURL,
                    mode: mode,
                    blockId: blockId,
                    aspectRatio: aspectRatio,
                    autoFitWidth: autoFitWidth,
                    fontSize: fontSize,
                    fontFamily: fontFamily,
                    lineSpacing: lineSpacing,
                    cornerInset: cornerInset,
                    alignment: alignment,
                    showHeader: showHeader,
                    showClock: showClock,
                    statusEdgeGlow: statusEdgeGlow,
                    theme: theme
                )

                // Fetch instant rendered PNG (<80ms feedback in pinned stage) while HLS catches up
                if triggerInstantPreview, let seq = reply.renderSeq {
                    if let img = await api.fetchPreviewImage(baseURL: baseURL, seq: seq) {
                        await MainActor.run {
                            self.instantPreviewImage = img
                            self.clearPreviewTask?.cancel()
                            self.clearPreviewTask = Task {
                                try? await Task.sleep(for: .milliseconds(1600))
                                guard !Task.isCancelled else { return }
                                await MainActor.run {
                                    withAnimation(.easeOut(duration: 0.2)) {
                                        self.instantPreviewImage = nil
                                    }
                                }
                            }
                        }
                    }
                }

                if let newGen = reply.streamGeneration, newGen != lastStreamGeneration {
                    await MainActor.run {
                        self.lastStreamGeneration = newGen
                        self.scheduleStreamReconnect(baseURL: baseURL)
                    }
                }

                await refreshState()
            } catch {
                await MainActor.run {
                    self.apiError = "配置同步失败：\(error.localizedDescription)"
                }
            }
        }
    }
}
