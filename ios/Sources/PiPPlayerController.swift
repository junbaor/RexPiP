/**
 * [INPUT]: depends on AVFoundation, AVKit, UIKit, SwiftUI, and HLS stream URL from RexPiP server
 * [OUTPUT]: exports PiPPlayerController and PiPVideoContainerView hosting AVPlayerLayer + AVPictureInPictureController
 * [POS]: Core native Picture-in-Picture media engine in ios/Sources/
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */

import AVFoundation
import AVKit
import SwiftUI
import UIKit

@MainActor
final class PiPPlayerController: NSObject, ObservableObject {
    @Published var isPiPSupported: Bool = AVPictureInPictureController.isPictureInPictureSupported()
    @Published var isPiPPossible: Bool = false
    @Published var isPiPActive: Bool = false
    @Published var isPlaying: Bool = false
    @Published var autoPiPOnBackground: Bool = true {
        didSet {
            pipController?.canStartPictureInPictureAutomaticallyFromInline = autoPiPOnBackground
        }
    }
    @Published var playbackStatusText: String = "未连接"
    @Published var lastPlaybackError: String?

    let player: AVPlayer = {
        let p = AVPlayer()
        p.automaticallyWaitsToMinimizeStalling = true
        p.preventsDisplaySleepDuringVideoPlayback = true
        p.isMuted = false
        return p
    }()

    private weak var playerLayer: AVPlayerLayer?
    private var pipController: AVPictureInPictureController?
    private var pipPossibleObs: NSKeyValueObservation?
    private var timeControlObs: NSKeyValueObservation?
    private var itemStatusObs: NSKeyValueObservation?
    private var currentStreamURL: URL?

    override init() {
        super.init()
        configureAudioSession()
        observePlayerState()
    }

    func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        do {
            // Do NOT pass .mixWithOthers: iOS requires primary .playback audio session for reliable PiP
            try session.setCategory(.playback, mode: .moviePlayback, options: [])
            try session.setActive(true)
        } catch {
            lastPlaybackError = "音频会话初始化失败: \(error.localizedDescription)"
        }
    }

    func attach(playerLayer: AVPlayerLayer) {
        if self.playerLayer === playerLayer, pipController != nil {
            return
        }
        self.playerLayer = playerLayer
        playerLayer.player = player
        playerLayer.videoGravity = .resizeAspect

        guard AVPictureInPictureController.isPictureInPictureSupported() else {
            isPiPSupported = false
            return
        }
        isPiPSupported = true

        let controller = AVPictureInPictureController(playerLayer: playerLayer)
        controller?.delegate = self
        controller?.canStartPictureInPictureAutomaticallyFromInline = autoPiPOnBackground
        controller?.requiresLinearPlayback = true
        self.pipController = controller

        pipPossibleObs?.invalidate()
        pipPossibleObs = controller?.observe(\.isPictureInPicturePossible, options: [.initial, .new]) { [weak self] ctrl, _ in
            Task { @MainActor [weak self] in
                self?.isPiPPossible = ctrl.isPictureInPicturePossible
            }
        }
    }

    func connect(baseURL: URL, streamPath: String = "/hls/stream.m3u8") {
        configureAudioSession()
        let cleanPath = streamPath.hasPrefix("/") ? String(streamPath.dropFirst()) : streamPath
        var components = URLComponents(url: baseURL.appendingPathComponent(cleanPath), resolvingAgainstBaseURL: false)
        components?.queryItems = [URLQueryItem(name: "t", value: "\(Int(Date().timeIntervalSince1970))")]
        guard let url = components?.url else { return }

        currentStreamURL = url
        lastPlaybackError = nil
        playbackStatusText = "正在缓冲流…"

        let asset = AVURLAsset(url: url)
        let item = AVPlayerItem(asset: asset)
        item.preferredForwardBufferDuration = 0.6
        item.canUseNetworkResourcesForLiveStreamingWhilePaused = true
        item.automaticallyPreservesTimeOffsetFromLive = true
        item.configuredTimeOffsetFromLive = CMTime(seconds: 0.9, preferredTimescale: 600)

        itemStatusObs?.invalidate()
        itemStatusObs = item.observe(\.status, options: [.initial, .new]) { [weak self] observedItem, _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                switch observedItem.status {
                case .readyToPlay:
                    self.lastPlaybackError = nil
                    self.playbackStatusText = self.isPiPActive ? "画中画悬浮中" : "直播中"
                case .failed:
                    let msg = observedItem.error?.localizedDescription ?? "流加载失败"
                    self.lastPlaybackError = msg
                    self.playbackStatusText = "连接失败"
                case .unknown:
                    self.playbackStatusText = "连接中…"
                @unknown default:
                    break
                }
            }
        }

        player.replaceCurrentItem(with: item)
        player.play()
    }

    func reconnectLiveEdge(baseURL: URL, streamPath: String = "/hls/stream.m3u8") {
        connect(baseURL: baseURL, streamPath: streamPath)
    }

    func togglePiP() {
        configureAudioSession()
        guard let pip = pipController else {
            lastPlaybackError = "画中画控制器尚未就绪"
            return
        }
        if pip.isPictureInPictureActive {
            pip.stopPictureInPicture()
        } else {
            if player.timeControlStatus != .playing {
                player.play()
            }
            if pip.isPictureInPicturePossible {
                pip.startPictureInPicture()
            } else {
                lastPlaybackError = "视频流尚未就绪，请等待画面出现后再点悬浮"
            }
        }
    }

    private func observePlayerState() {
        timeControlObs = player.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] p, _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isPlaying = (p.timeControlStatus == .playing)
                switch p.timeControlStatus {
                case .playing:
                    self.playbackStatusText = self.isPiPActive ? "画中画悬浮中" : "直播中"
                case .waitingToPlayAtSpecifiedRate:
                    self.playbackStatusText = "缓冲中…"
                case .paused:
                    self.playbackStatusText = "已暂停"
                @unknown default:
                    break
                }
            }
        }
    }
}

extension PiPPlayerController: AVPictureInPictureControllerDelegate {
    nonisolated func pictureInPictureControllerWillStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        Task { @MainActor in
            self.isPiPActive = true
            self.playbackStatusText = "画中画悬浮中"
        }
    }

    nonisolated func pictureInPictureControllerDidStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        Task { @MainActor in
            self.isPiPActive = true
            self.playbackStatusText = "画中画悬浮中"
        }
    }

    nonisolated func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, failedToStartPictureInPictureWithError error: Error) {
        Task { @MainActor in
            self.isPiPActive = false
            self.lastPlaybackError = "启动画中画失败: \(error.localizedDescription)"
        }
    }

    nonisolated func pictureInPictureControllerDidStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        Task { @MainActor in
            self.isPiPActive = false
            self.playbackStatusText = self.isPlaying ? "直播中" : "已暂停"
        }
    }

    nonisolated func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
    ) {
        Task { @MainActor in
            completionHandler(true)
        }
    }
}

// MARK: - SwiftUI Bridge Hosting AVPlayerLayer

final class PlayerLayerHostView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }

    var playerLayer: AVPlayerLayer {
        layer as! AVPlayerLayer
    }

    var onAttach: ((AVPlayerLayer) -> Void)?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            onAttach?(playerLayer)
        }
    }
}

struct PiPVideoContainerView: UIViewRepresentable {
    @ObservedObject var controller: PiPPlayerController

    func makeUIView(context: Context) -> PlayerLayerHostView {
        let view = PlayerLayerHostView()
        view.backgroundColor = UIColor(red: 0.04, green: 0.06, blue: 0.09, alpha: 1.0)
        view.onAttach = { [weak controller] layer in
            controller?.attach(playerLayer: layer)
        }
        return view
    }

    func updateUIView(_ uiView: PlayerLayerHostView, context: Context) {
        if uiView.window != nil {
            controller.attach(playerLayer: uiView.playerLayer)
        }
    }
}
