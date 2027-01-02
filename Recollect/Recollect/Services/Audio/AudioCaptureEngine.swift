import ActivityKit
import AVFoundation
import CryptoKit
import Foundation
import Observation

@MainActor
@Observable
public final class AudioCaptureEngine {
    public private(set) var isRecording: Bool = false
    public private(set) var isPausedBySystem: Bool = false
    public private(set) var activeSession: LocalSession?
    public private(set) var activeChunkSeq: Int = 0
    public private(set) var activePinCount: Int = 0
    public private(set) var elapsedSeconds: TimeInterval = 0
    public private(set) var waveformSamples: [Float] = Array(repeating: 0.1, count: 32)
    public private(set) var currentRouteLabel: String = "iPhone Mic"
    public private(set) var statusBanner: String?

    public var selectedMode: CaptureMode = .voiceNote
    public var selectedConsent: ConsentTag = .solo
    public var selectedTags: Set<String> = []
    public var useMeasurementMode: Bool = false

    private let bufferStore: LocalBufferStore
    private let onChunkQueued: @Sendable (LocalAudioChunk) async -> Void

    private var audioEngine: AVAudioEngine?
    private var currentFile: AVAudioFile?
    private var currentChunk: LocalAudioChunk?
    private var currentChunkStartTime: Date?
    private var currentChunkSpeechSeconds: Double = 0
    private var currentChunkHasPins: Bool = false

    private let overlapRing = AudioRingBuffer(sampleRate: 16_000, overlapSeconds: 2.0)
    private let vad = OnDeviceVAD()
    private let chunkDurationSeconds: TimeInterval = 300 // 5-minute rolling chunks
    private let sessionSafetyCapSeconds: TimeInterval = 4 * 3600 // 4-hour safety cap
    private let voiceNoteSilenceTimeoutSeconds: TimeInterval = 12

    private var timerTask: Task<Void, Never>?
    private var trailingSilenceSeconds: TimeInterval = 0
    private var liveActivity: Activity<RecollectSessionAttributes>?

    public init(
        bufferStore: LocalBufferStore,
        onChunkQueued: @escaping @Sendable (LocalAudioChunk) async -> Void
    ) {
        self.bufferStore = bufferStore
        self.onChunkQueued = onChunkQueued
        observeAudioSessionNotifications()
    }

    public func recoverInterruptedChunks() {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(
            at: bufferStore.audioDirectory,
            includingPropertiesForKeys: [.fileSizeKey]
        ) else { return }

        for url in files where url.pathExtension == "partial" {
            let finalURL = url.deletingPathExtension().appendingPathExtension("m4a")
            try? fm.moveItem(at: url, to: finalURL)
            if let sha = try? Self.sha256Hex(of: finalURL),
               let attrs = try? fm.attributesOfItem(atPath: finalURL.path),
               let size = attrs[.size] as? Int64, size > 1024 {
                let chunkId = finalURL.deletingPathExtension().lastPathComponent
                let session = LocalSession(captureMode: .session, consentTag: .solo, isFinalized: true)
                try? bufferStore.saveSession(session)
                let recovered = LocalAudioChunk(
                    chunkId: chunkId,
                    sessionId: session.sessionId,
                    seqNum: 1,
                    endedAt: Date(),
                    byteSize: size,
                    sha256: sha,
                    localRelPath: finalURL.lastPathComponent,
                    endReason: .crashRecovered,
                    captureMode: .session,
                    consentTag: .solo,
                    ingestState: .queuedForSync
                )
                try? bufferStore.saveChunk(recovered)
            }
        }
    }

    public func toggleRecording() async {
        if isRecording {
            await stopRecording(reason: .normalStop)
        } else {
            await startRecording(
                mode: selectedMode,
                consent: selectedMode == .voiceNote ? .solo : (selectedMode == .ambient ? .ambientUntagged : selectedConsent),
                tags: Array(selectedTags)
            )
        }
    }

    public func startRecording(
        mode: CaptureMode,
        consent: ConsentTag,
        tags: [String] = []
    ) async {
        guard !isRecording else { return }

        let granted = await requestMicrophonePermission()
        guard granted else {
            statusBanner = "Microphone permission is required to record."
            return
        }

        do {
            try configureAudioSession()
            let session = LocalSession(
                captureMode: mode,
                consentTag: consent,
                startedAt: Date(),
                tags: tags
            )
            try bufferStore.saveSession(session)
            self.activeSession = session
            self.selectedMode = mode
            self.activeChunkSeq = 0
            self.activePinCount = 0
            self.elapsedSeconds = 0
            self.trailingSilenceSeconds = 0
            self.isPausedBySystem = false
            self.overlapRing.reset()

            try openNextChunk(for: session, withOverlap: false)
            try startAudioEngine()

            self.isRecording = true
            self.statusBanner = consent == .consentedGroup
                ? "Confirm everyone present knows recording is active."
                : nil
            startLiveActivity(for: session)
            startTimerLoop()
        } catch {
            statusBanner = "Capture failed: \(error.localizedDescription)"
            cleanupEngine()
        }
    }

    public func stopRecording(reason: ChunkEndReason = .normalStop) async {
        guard isRecording else { return }
        timerTask?.cancel()
        timerTask = nil
        cleanupEngine()

        await sealCurrentChunk(endReason: reason)

        if var session = activeSession {
            session.endedAt = Date()
            session.isFinalized = true
            try? bufferStore.saveSession(session)
        }

        await endLiveActivity()
        isRecording = false
        isPausedBySystem = false
        activeSession = nil
        waveformSamples = Array(repeating: 0.08, count: 32)
    }

    public func dropMomentPin(label: String? = nil) {
        guard isRecording, let chunk = currentChunk, let start = currentChunkStartTime else { return }
        let offsetMs = max(0, Int(Date().timeIntervalSince(start) * 1000))
        let pin = MomentPin(chunkId: chunk.chunkId, offsetMs: offsetMs, label: label)
        try? bufferStore.addMomentPin(pin)
        activePinCount += 1
        currentChunkHasPins = true
        statusBanner = "Bookmarked moment at \(formatDuration(elapsedSeconds))."
        updateLiveActivity()
    }

    public func discardActiveChunkIfRecording() async {
        guard isRecording else { return }
        currentFile = nil
        if let chunk = currentChunk {
            let url = bufferStore.fileURL(for: chunk.localRelPath)
            try? FileManager.default.removeItem(at: url)
            currentChunk = nil
        }
        overlapRing.reset()
        if let session = activeSession {
            try? openNextChunk(for: session, withOverlap: false)
        }
    }

    // MARK: - AVAudioSession & Engine Internals

    private func requestMicrophonePermission() async -> Bool {
        if #available(iOS 17.0, *) {
            return await AVAudioApplication.requestRecordPermission()
        } else {
            return await withCheckedContinuation { cont in
                AVAudioSession.sharedInstance().requestRecordPermission { cont.resume(returning: $0) }
            }
        }
    }

    private func configureAudioSession() throws {
        let session = AVAudioSession.sharedInstance()
        let mode: AVAudioSession.Mode = useMeasurementMode ? .measurement : .spokenAudio
        try session.setCategory(
            .playAndRecord,
            mode: mode,
            options: [.allowBluetooth, .defaultToSpeaker, .mixWithOthers]
        )
        try session.setPreferredSampleRate(16_000)
        try session.setActive(true)
        currentRouteLabel = Self.resolveRouteName(from: session.currentRoute)
    }

    private func startAudioEngine() throws {
        let engine = AVAudioEngine()
        let inputNode = engine.inputNode
        let hwFormat = inputNode.outputFormat(forBus: 0)
        guard let targetFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: 16_000,
            channels: 1,
            interleaved: false
        ) else {
            throw NSError(domain: "RecollectAudio", code: 1, userInfo: [NSLocalizedDescriptionKey: "Cannot create 16 kHz mono format"])
        }
        let converter = AVAudioConverter(from: hwFormat, to: targetFormat)

        inputNode.installTap(onBus: 0, bufferSize: 2048, format: hwFormat) { [weak self] buffer, _ in
            guard let self else { return }
            let monoBuffer: AVAudioPCMBuffer
            if let converter {
                let ratio = targetFormat.sampleRate / hwFormat.sampleRate
                let frameCapacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 64
                guard let converted = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: frameCapacity) else { return }
                var error: NSError?
                var consumed = false
                converter.convert(to: converted, error: &error) { _, outStatus in
                    if consumed {
                        outStatus.pointee = .noDataNow
                        return nil
                    }
                    consumed = true
                    outStatus.pointee = .haveData
                    return buffer
                }
                monoBuffer = converted
            } else {
                monoBuffer = buffer
            }

            guard let channelData = monoBuffer.floatChannelData?[0] else { return }
            let count = Int(monoBuffer.frameLength)
            let ptr = UnsafeBufferPointer(start: channelData, count: count)
            let (rms, speechSec) = self.vad.analyze(samples: ptr, sampleRate: 16_000)
            self.overlapRing.append(ptr)

            Task { @MainActor [weak self] in
                self?.handleAudioBuffer(monoBuffer, rms: rms, speechSeconds: speechSec)
            }
        }

        engine.prepare()
        try engine.start()
        self.audioEngine = engine
    }

    private func handleAudioBuffer(_ buffer: AVAudioPCMBuffer, rms: Float, speechSeconds: Double) {
        guard isRecording, !isPausedBySystem else { return }
        try? currentFile?.write(from: buffer)
        currentChunkSpeechSeconds += speechSeconds

        // Normalize RMS for smooth Liquid Glass waveform bars
        let level = min(1.0, max(0.08, rms * 14.0))
        waveformSamples.removeFirst()
        waveformSamples.append(level)

        if speechSeconds > 0 {
            trailingSilenceSeconds = 0
        } else {
            trailingSilenceSeconds += Double(buffer.frameLength) / 16_000.0
        }
    }

    private func openNextChunk(for session: LocalSession, withOverlap: Bool) throws {
        activeChunkSeq += 1
        let chunkId = UUID().uuidString.lowercased()
        let partialName = "\(chunkId).partial"
        let partialURL = bufferStore.fileURL(for: partialName)

        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 16_000,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 32_000
        ]
        let file = try AVAudioFile(
            forWriting: partialURL,
            settings: settings,
            commonFormat: .pcmFormatFloat32,
            interleaved: false
        )
        try? FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: partialURL.path
        )

        var overlapMs = 0
        if withOverlap {
            let tail = overlapRing.snapshot()
            if !tail.isEmpty,
               let pcm = AVAudioPCMBuffer(
                    pcmFormat: file.processingFormat,
                    frameCapacity: AVAudioFrameCount(tail.count)
               ) {
                pcm.frameLength = AVAudioFrameCount(tail.count)
                tail.withUnsafeBufferPointer { src in
                    pcm.floatChannelData?[0].update(from: src.baseAddress!, count: tail.count)
                }
                try? file.write(from: pcm)
                overlapMs = Int((Double(tail.count) / 16_000.0) * 1000)
            }
        }

        let chunk = LocalAudioChunk(
            chunkId: chunkId,
            sessionId: session.sessionId,
            seqNum: activeChunkSeq,
            startedAt: Date(),
            overlapMs: overlapMs,
            codec: "aac_lc_32k",
            sampleRate: 16_000,
            localRelPath: partialName,
            audioRoute: currentRouteLabel,
            captureMode: session.captureMode,
            consentTag: session.consentTag,
            ingestState: .recording
        )
        try bufferStore.saveChunk(chunk)
        self.currentFile = file
        self.currentChunk = chunk
        self.currentChunkStartTime = chunk.startedAt
        self.currentChunkSpeechSeconds = 0
        self.currentChunkHasPins = false
        updateLiveActivity()
    }

    private func sealCurrentChunk(endReason: ChunkEndReason) async {
        currentFile = nil
        guard var chunk = currentChunk else { return }
        currentChunk = nil

        let partialURL = bufferStore.fileURL(for: chunk.localRelPath)
        let finalName = "\(chunk.chunkId).m4a"
        let finalURL = bufferStore.fileURL(for: finalName)
        let now = Date()
        chunk.endedAt = now
        chunk.durationMs = max(0, Int(now.timeIntervalSince(chunk.startedAt) * 1000))
        chunk.endReason = endReason
        chunk.speechSeconds = currentChunkSpeechSeconds

        // Ambient Mode on-device VAD silence discard (<3s speech & no pins)
        if chunk.captureMode == .ambient && currentChunkSpeechSeconds < 3.0 && !currentChunkHasPins {
            try? FileManager.default.removeItem(at: partialURL)
            chunk.ingestState = .discardedSilence
            chunk.localEvicted = true
            try? bufferStore.saveChunk(chunk)
            return
        }

        do {
            if FileManager.default.fileExists(atPath: partialURL.path) {
                try FileManager.default.moveItem(at: partialURL, to: finalURL)
            }
            let attrs = try FileManager.default.attributesOfItem(atPath: finalURL.path)
            chunk.byteSize = (attrs[.size] as? Int64) ?? 0
            chunk.sha256 = try Self.sha256Hex(of: finalURL)
            chunk.localRelPath = finalName
            chunk.ingestState = .queuedForSync
            try bufferStore.saveChunk(chunk)
            await onChunkQueued(chunk)
        } catch {
            statusBanner = "Chunk finalize error: \(error.localizedDescription)"
        }
    }

    private func startTimerLoop() {
        timerTask?.cancel()
        timerTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, self.isRecording, !self.isPausedBySystem else { continue }
                self.elapsedSeconds += 1

                // Roll over every 5 minutes (300s) with 2.0s overlap
                if let start = self.currentChunkStartTime,
                   Date().timeIntervalSince(start) >= self.chunkDurationSeconds,
                   let session = self.activeSession {
                    await self.sealCurrentChunk(endReason: .maxDurationRollover)
                    try? self.openNextChunk(for: session, withOverlap: true)
                }

                // Safety cap for long sessions (4 hours)
                if self.selectedMode == .session && self.elapsedSeconds >= self.sessionSafetyCapSeconds {
                    await self.stopRecording(reason: .safetyCapReached)
                    self.statusBanner = "4-hour session safety cap reached and saved."
                }
            }
        }
    }

    private func cleanupEngine() {
        audioEngine?.inputNode.removeTap(onBus: 0)
        audioEngine?.stop()
        audioEngine = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    // MARK: - Interruption & Route Change Handling

    private func observeAudioSessionNotifications() {
        NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let info = note.userInfo,
                  let typeVal = info[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: typeVal) else { return }
            let optionsVal = info[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            let options = AVAudioSession.InterruptionOptions(rawValue: optionsVal)
            Task { @MainActor [weak self] in
                await self?.handleInterruption(type: type, options: options)
            }
        }

        NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.handleRouteChange()
            }
        }
    }

    private func handleInterruption(type: AVAudioSession.InterruptionType, options: AVAudioSession.InterruptionOptions) async {
        guard isRecording, let session = activeSession else { return }
        switch type {
        case .began:
            isPausedBySystem = true
            audioEngine?.pause()
            await sealCurrentChunk(endReason: .osInterruptionCall)
            statusBanner = "Paused by iOS interruption (call or media)."
            updateLiveActivity(pauseReason: "iOS Interruption")
        case .ended:
            if options.contains(.shouldResume) {
                do {
                    try configureAudioSession()
                    try openNextChunk(for: session, withOverlap: false)
                    try audioEngine?.start()
                    isPausedBySystem = false
                    statusBanner = "Resumed recording automatically."
                    updateLiveActivity()
                } catch {
                    statusBanner = "Paused after interruption — tap to resume."
                }
            }
        @unknown default:
            break
        }
    }

    private func handleRouteChange() async {
        let newRoute = Self.resolveRouteName(from: AVAudioSession.sharedInstance().currentRoute)
        guard isRecording, newRoute != currentRouteLabel, let session = activeSession else {
            currentRouteLabel = newRoute
            return
        }
        currentRouteLabel = newRoute
        await sealCurrentChunk(endReason: .routeChange)
        try? openNextChunk(for: session, withOverlap: false)
        updateLiveActivity()
    }

    // MARK: - Live Activity

    private func startLiveActivity(for session: LocalSession) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let attrs = RecollectSessionAttributes(
            sessionId: session.sessionId,
            captureMode: session.captureMode,
            consentTag: session.consentTag,
            startedAt: session.startedAt
        )
        let state = RecollectSessionAttributes.ContentState(
            isPaused: false,
            chunkCount: activeChunkSeq,
            pinCount: activePinCount,
            audioRouteLabel: currentRouteLabel
        )
        liveActivity = try? Activity.request(
            attributes: attrs,
            content: .init(state: state, staleDate: nil)
        )
    }

    private func updateLiveActivity(pauseReason: String? = nil) {
        guard let liveActivity else { return }
        let state = RecollectSessionAttributes.ContentState(
            isPaused: isPausedBySystem,
            pauseReason: pauseReason,
            chunkCount: activeChunkSeq,
            pinCount: activePinCount,
            audioRouteLabel: currentRouteLabel
        )
        Task {
            await liveActivity.update(.init(state: state, staleDate: nil))
        }
    }

    private func endLiveActivity() async {
        guard let liveActivity else { return }
        await liveActivity.end(nil, dismissalPolicy: .immediate)
        self.liveActivity = nil
    }

    // MARK: - Utilities

    private static func resolveRouteName(from route: AVAudioSessionRouteDescription) -> String {
        guard let port = route.inputs.first else { return "built_in_mic" }
        switch port.portType {
        case .bluetoothHFP, .bluetoothLE: return "airpods_hfp"
        case .headsetMic: return "wired_mic"
        default: return "built_in_mic"
        }
    }

    public static func sha256Hex(of fileURL: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let data = handle.readData(ofLength: 65_536)
            if data.isEmpty { break }
            hasher.update(data: data)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    public func formatDuration(_ seconds: TimeInterval) -> String {
        let total = Int(seconds)
        let hrs = total / 3600
        let mins = (total % 3600) / 60
        let secs = total % 60
        return hrs > 0
            ? String(format: "%d:%02d:%02d", hrs, mins, secs)
            : String(format: "%02d:%02d", mins, secs)
    }
}
