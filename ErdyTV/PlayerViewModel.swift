import Foundation
import Observation
import SwiftUI
import VLC

@MainActor
@Observable
final class PlayerViewModel: NSObject, VLCMediaPlayerDelegate {
    var player: VLCMediaPlayer = VLCMediaPlayer()
    var isPlaying = false
    var currentTime: Double = 0
    var duration: Double = 0
    var isLive = false
    var showControls = false
    var isBuffering = false
    var volume: Float = 1.0
    private(set) var fullscreenRequestCount = 0

    @ObservationIgnored private var hideControlsTask: Task<Void, Never>?
    @ObservationIgnored private var lastTimerResetInstant: ContinuousClock.Instant?
    @ObservationIgnored private let kVolumeKey = "player_volume"
    @ObservationIgnored private var expectedIsLive = false

    override init() {
        super.init()
        player.delegate = self

        if UserDefaults.standard.object(forKey: kVolumeKey) != nil {
            volume = UserDefaults.standard.float(forKey: kVolumeKey)
        }
    }

    func loadChannel(_ channel: Channel) {
        player.stop()

        expectedIsLive = channel.isLive

        let media = VLCMedia(url: channel.streamURL)

        let caching = UserDefaults.standard.integer(forKey: "networkCaching")
        let networkCaching = caching > 0 ? caching : 1500

        media.addOptions([
            "network-caching": networkCaching,
            "clock-jitter": 0,
            "clock-synchro": 0
        ])

        player.media = media
        player.play()

        player.audio?.volume = Int32(volume * 100)

        isLive = channel.isLive
        showControls = true
        resetHideControlsTimer()
    }

    func togglePlayPause() {
        if player.isPlaying {
            player.pause()
            isPlaying = false
        } else {
            player.play()
            isPlaying = true
        }
        resetHideControlsTimer()
    }

    func seek(to time: Double) {
        if isLive { return }
        let timeInInt = Int32(time * 1000)
        player.time = VLCTime(int: timeInInt)
        resetHideControlsTimer()
    }

    func skipForward() {
        if isLive { return }
        let current = player.time.intValue
        let newTime = current + 30_000
        player.time = VLCTime(int: newTime)
        resetHideControlsTimer()
    }

    func skipBackward() {
        if isLive { return }
        let current = player.time.intValue
        let newTime = max(0, current - 30_000)
        player.time = VLCTime(int: newTime)
        resetHideControlsTimer()
    }

    func userInteracted() {
        showControls = true
        resetHideControlsTimer()
    }

    /// Throttled variant for high-frequency pointer hover events (60–120 Hz).
    func userMovedPointer() {
        let now = ContinuousClock.now
        if showControls,
           let lastReset = lastTimerResetInstant,
           now - lastReset < .milliseconds(250) {
            return
        }
        showControls = true
        resetHideControlsTimer(at: now)
    }

    func requestFullscreen() {
        fullscreenRequestCount += 1
        userInteracted()
    }

    func setVolume(_ value: Float) {
        volume = value
        player.audio?.volume = Int32(value * 100)
        UserDefaults.standard.set(value, forKey: kVolumeKey)
        userInteracted()
    }

    private func resetHideControlsTimer(at instant: ContinuousClock.Instant = .now) {
        lastTimerResetInstant = instant
        hideControlsTask?.cancel()
        hideControlsTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled, let self else { return }
            withAnimation {
                self.showControls = false
            }
        }
    }

    // MARK: - VLCMediaPlayerDelegate

    nonisolated func mediaPlayerStateChanged(_ aNotification: Notification) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.isPlaying = self.player.isPlaying
            self.isBuffering = self.player.state == .opening || self.player.state == .buffering

            if self.player.state == .playing {
                let length = self.player.media?.length.intValue ?? 0
                if length <= 0 {
                    if self.expectedIsLive {
                        self.isLive = true
                        self.duration = 0
                    }
                } else {
                    self.isLive = false
                    self.duration = Double(length) / 1000.0
                }
            }
        }
    }

    nonisolated func mediaPlayerTimeChanged(_ aNotification: Notification) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.currentTime = Double(self.player.time.intValue) / 1000.0
            if self.isBuffering {
                self.isBuffering = false
            }
        }
    }
}
