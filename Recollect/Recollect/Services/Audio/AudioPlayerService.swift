import AVFoundation
import Foundation
import Observation

/// Plays cited audio segments from either the local 48-hour encrypted cache (0 ms latency, works offline)
/// or HTTP 206 Partial Content streams from Harsha's MacBook Air M2 over Tailscale,
/// always applying the 2-second lead-in rule.
@MainActor
@Observable
public final class AudioPlayerService {
    public private(set) var activeChunkId: String?
    public private(set) var isPlaying: Bool = false
    public private(set) var currentTimeSeconds: Double = 0
    public private(set) var durationSeconds: Double = 0
    public private(set) var statusNote: String?

    private let bufferStore: LocalBufferStore
    private let syncClient: MacHubSyncClient
    private var player: AVPlayer?
    private var timeObserver: Any?

    public init(bufferStore: LocalBufferStore, syncClient: MacHubSyncClient) {
        self.bufferStore = bufferStore
        self.syncClient = syncClient
    }

    public func play(chunkId: String, startMs: Int) {
        let leadInSeconds = Double(max(0, startMs - 2_000)) / 1000.0

        let assetURL: URL?
        var headers: [String: String] = [:]

        if let localURL = bufferStore.localAudioURL(for: chunkId) {
            assetURL = localURL
            statusNote = "Playing from local 48h cache"
        } else if let remote = syncClient.audioStreamRequest(chunkId: chunkId) {
            assetURL = remote.url
            headers = remote.headers
            statusNote = "Streaming from MacBook Air M2"
        } else {
            statusNote = "Audio unavailable offline — wake your MacBook Air to stream clips older than 48h."
            return
        }

        guard let url = assetURL else { return }
        stop()

        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
            statusNote = error.localizedDescription
        }

        let asset = AVURLAsset(url: url, options: headers.isEmpty ? nil : ["AVURLAssetHTTPHeaderFieldsKey": headers])
        let item = AVPlayerItem(asset: asset)
        let newPlayer = AVPlayer(playerItem: item)
        self.player = newPlayer
        self.activeChunkId = chunkId

        let seekTime = CMTime(seconds: leadInSeconds, preferredTimescale: 1000)
        newPlayer.seek(to: seekTime, toleranceBefore: .zero, toleranceAfter: .zero)
        newPlayer.play()
        self.isPlaying = true

        timeObserver = newPlayer.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.25, preferredTimescale: 600),
            queue: .main
        ) { [weak self] time in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.currentTimeSeconds = CMTimeGetSeconds(time)
                if let dur = self.player?.currentItem?.duration, dur.isNumeric {
                    self.durationSeconds = CMTimeGetSeconds(dur)
                }
            }
        }
    }

    public func scrub(bySeconds delta: Double) {
        guard let player else { return }
        let target = max(0, currentTimeSeconds + delta)
        player.seek(to: CMTime(seconds: target, preferredTimescale: 1000))
    }

    public func togglePlayPause() {
        guard let player else { return }
        if isPlaying {
            player.pause()
            isPlaying = false
        } else {
            player.play()
            isPlaying = true
        }
    }

    public func stop() {
        if let observer = timeObserver {
            player?.removeTimeObserver(observer)
            timeObserver = nil
        }
        player?.pause()
        player = nil
        isPlaying = false
        activeChunkId = nil
        currentTimeSeconds = 0
        durationSeconds = 0
    }
}
