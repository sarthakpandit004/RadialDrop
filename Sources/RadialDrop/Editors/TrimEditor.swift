import AVKit

/// Reuses AVPlayerView's built-in trimming bar (the same one QuickTime Player uses).
final class TrimEditor: NSViewController {
    private let url: URL
    private let close: () -> Void
    private let player: AVPlayer
    private let playerView = AVPlayerView()
    private var statusObservation: NSKeyValueObservation?
    private var didStartTrimming = false

    init(url: URL, close: @escaping () -> Void) {
        self.url = url
        self.close = close
        self.player = AVPlayer(url: url)
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func loadView() {
        let isVideo = FileKind.of(url) == .video
        playerView.frame = NSRect(x: 0, y: 0, width: 720, height: isVideo ? 450 : 140)
        playerView.controlsStyle = .inline
        playerView.player = player
        view = playerView
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        // Trimming can only begin once the player has loaded the file, so watch its status (KVO).
        guard statusObservation == nil, let item = player.currentItem else { return }
        statusObservation = item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
            DispatchQueue.main.async {
                switch item.status {
                case .readyToPlay: self?.startTrimming()
                case .failed: self?.fail("Can't play \(self?.url.lastPathComponent ?? "this file")")
                default: break
                }
            }
        }
    }

    override func viewWillDisappear() {
        super.viewWillDisappear()
        player.pause()
    }

    private func startTrimming() {
        guard !didStartTrimming else { return }
        didStartTrimming = true
        statusObservation = nil

        guard playerView.canBeginTrimming else { return fail("This file can't be trimmed") }

        playerView.beginTrimming { [weak self] result in
            guard let self else { return }
            let item = self.player.currentItem
            self.close()
            guard result == .okButton, let item else { return }

            // The trim handles are stored as the item's playback start/end points.
            let start = item.reversePlaybackEndTime.isValid ? item.reversePlaybackEndTime : .zero
            let end = item.forwardPlaybackEndTime.isValid ? item.forwardPlaybackEndTime : item.duration
            let url = self.url
            ActionRunner.runInBackground("Trimming") {
                [try await MediaTools.trim(url, to: CMTimeRange(start: start, end: end))]
            }
        }
    }

    private func fail(_ message: String) {
        close()
        HUD.shared.finish("✕ \(message)")
    }
}
