import XCTest
@testable import Recollect

final class E2ECapturePipelineTests: XCTestCase {
    /// Scenario 11: On-device VAD distinguishes pocket silence from speech-band energy.
    func testOnDeviceVADRejectsSilenceAndDetectsSpeechBand() {
        let vad = OnDeviceVAD()
        let sampleRate = 16_000.0
        let count = 16_000 // 1.0 second

        // Pure low-amplitude noise floor (pocket silence)
        let silence = [Float](repeating: 0.001, count: count)
        let silenceResult = silence.withUnsafeBufferPointer { vad.analyze(samples: $0, sampleRate: sampleRate) }
        XCTAssertEqual(silenceResult.speechSeconds, 0.0, accuracy: 0.001)

        // Synthetic 400 Hz speech-band sine wave at moderate amplitude
        let speech = (0..<count).map { i -> Float in
            0.12 * sinf(Float(2.0 * Double.pi * 400.0 * Double(i) / sampleRate))
        }
        let speechResult = speech.withUnsafeBufferPointer { vad.analyze(samples: $0, sampleRate: sampleRate) }
        XCTAssertGreaterThan(speechResult.speechSeconds, 0.9)
    }

    /// Scenario 12: Crash recovery promotes `.partial` files into queued `.m4a` chunks with SHA-256.
    @MainActor
    func testCrashRecoveryFinalizesPartialChunksOnLaunch() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("recollect-crash-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }

        let store = try LocalBufferStore(baseDirectory: tmp)
        let partialURL = store.fileURL(for: "crashed-chunk-99.partial")
        try Data(repeating: 0xAB, count: 4096).write(to: partialURL)

        let engine = AudioCaptureEngine(bufferStore: store) { _ in }
        engine.recoverInterruptedChunks()

        let queued = try store.queuedChunks()
        XCTAssertEqual(queued.count, 1)
        XCTAssertEqual(queued.first?.chunkId, "crashed-chunk-99")
        XCTAssertEqual(queued.first?.endReason, .crashRecovered)
        XCTAssertFalse(queued.first?.sha256.isEmpty ?? true)
        XCTAssertNotNil(store.localAudioURL(for: "crashed-chunk-99"))
    }

    /// Scenario 13: Storage cap LRU eviction removes oldest synced audio first and never evicts unsynced audio.
    func testStorageCapEvictsOldestSyncedFirstNeverUnsynced() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("recollect-cap-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }

        let store = try LocalBufferStore(baseDirectory: tmp, maxBufferBytes: 1500)
        let session = LocalSession(sessionId: "s-cap", captureMode: .ambient, consentTag: .ambientUntagged)
        try store.saveSession(session)

        let now = Date()
        for (idx, state) in [(1, ChunkIngestState.synced), (2, ChunkIngestState.synced), (3, ChunkIngestState.queuedForSync)] {
            let name = "cap-\(idx).m4a"
            try Data(repeating: 0x01, count: 1000).write(to: store.fileURL(for: name))
            try store.saveChunk(LocalAudioChunk(
                chunkId: "cap-\(idx)", sessionId: "s-cap", seqNum: idx,
                startedAt: now.addingTimeInterval(Double(-300 * (4 - idx))),
                byteSize: 1000, sha256: "sha-\(idx)", localRelPath: name,
                captureMode: .ambient, consentTag: .ambientUntagged,
                ingestState: state,
                syncedAt: state == .synced ? now.addingTimeInterval(Double(-60 * (4 - idx))) : nil
            ))
        }

        // All chunks are <48h old, but total is 3000B > 1500B cap -> oldest synced chunks must be evicted
        try store.evictExpiredSyncedAudio(now: now, retentionHours: 48)
        XCTAssertNil(store.localAudioURL(for: "cap-1"))
        XCTAssertNil(store.localAudioURL(for: "cap-2"))
        // Unsynced chunk must NEVER be evicted
        XCTAssertNotNil(store.localAudioURL(for: "cap-3"))
    }
}
