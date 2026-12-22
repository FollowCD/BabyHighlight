import SwiftUI
import AVKit
import Photos

@MainActor
final class LoopingPlayerController: ObservableObject {
    @Published var player: AVPlayer?
    var activeSegment: HighlightSegment?
    var playFullOriginal: Bool = false

    private var timeObserverToken: Any?
    private var loadedAssetID: String?

    func load(asset: PHAsset, initialSegment: HighlightSegment?, fullMode: Bool) async {
        self.activeSegment = initialSegment
        self.playFullOriginal = fullMode

        if loadedAssetID == asset.localIdentifier, let player {
            seekToCurrentStart()
            player.play()
            return
        }

        teardown()
        loadedAssetID = asset.localIdentifier

        guard let urlAsset = await PhotoLibraryScanner.requestLocalURLAsset(for: asset) else {
            return
        }
        let item = AVPlayerItem(asset: urlAsset)
        let newPlayer = AVPlayer(playerItem: item)
        self.player = newPlayer

        let interval = CMTime(seconds: 0.12, preferredTimescale: 600)
        timeObserverToken = newPlayer.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] currentTime in
            Task { @MainActor [weak self] in
                guard let self, !self.playFullOriginal, let seg = self.activeSegment else { return }
                let sec = currentTime.seconds
                if sec >= seg.endTime || sec < (seg.startTime - 0.35) {
                    let startCM = CMTime(seconds: max(0, seg.startTime), preferredTimescale: 600)
                    self.player?.seek(to: startCM, toleranceBefore: .zero, toleranceAfter: .zero)
                    self.player?.play()
                }
            }
        }

        seekToCurrentStart()
        newPlayer.play()
    }

    func seekToCurrentStart() {
        guard let player else { return }
        let startSec = playFullOriginal ? 0.0 : (activeSegment?.startTime ?? 0.0)
        let cmStart = CMTime(seconds: max(0, startSec), preferredTimescale: 600)
        player.seek(to: cmStart, toleranceBefore: .zero, toleranceAfter: .zero)
        player.play()
    }

    func teardown() {
        if let token = timeObserverToken, let player {
            player.removeTimeObserver(token)
        }
        timeObserverToken = nil
        player?.pause()
        player = nil
        loadedAssetID = nil
    }
}

/// 自动在指定高光区间 [startTime, endTime] 内无缝循环预览的播放器，支持实时响应微调把手与按住对比原片
struct LoopingSegmentPlayerView: View {
    let asset: PHAsset
    let segment: HighlightSegment?
    let playFullOriginal: Bool

    @StateObject private var controller = LoopingPlayerController()

    var body: some View {
        ZStack {
            Color.black
            if let player = controller.player {
                VideoPlayer(player: player)
            } else {
                ProgressView()
                    .tint(.white)
            }
        }
        .task(id: asset.localIdentifier) {
            await controller.load(asset: asset, initialSegment: segment, fullMode: playFullOriginal)
        }
        .onChange(of: segment) { _, newSegment in
            controller.activeSegment = newSegment
            controller.seekToCurrentStart()
        }
        .onChange(of: playFullOriginal) { _, isFull in
            controller.playFullOriginal = isFull
            if !isFull {
                controller.seekToCurrentStart()
            }
        }
        .onDisappear {
            controller.teardown()
        }
    }
}
