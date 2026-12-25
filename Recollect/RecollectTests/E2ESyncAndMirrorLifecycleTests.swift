import XCTest
@testable import Recollect

@MainActor
final class E2ESyncAndMirrorLifecycleTests: XCTestCase {
    private var tempDir: URL!
    private var defaults: UserDefaults!
    private var suiteName: String!
    private var bufferStore: LocalBufferStore!
    private var mirrorStore: OfflineMirrorStore!
    private var syncClient: MacHubSyncClient!

    override func setUp() async throws {
        MockMacHubServer.shared.reset()
        tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("recollect-e2e-\(UUID().uuidString)")
        suiteName = "com.harsha.recollect.tests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
        bufferStore = try LocalBufferStore(baseDirectory: tempDir)
        mirrorStore = try OfflineMirrorStore(baseDirectory: tempDir)
        syncClient = MacHubSyncClient(
            bufferStore: bufferStore,
            mirrorStore: mirrorStore,
            urlSession: MockMacHubServer.shared.makeURLSession(),
            userDefaults: defaults,
            useKeychain: false
        )
        syncClient.hubBaseURLString = "https://harsha-mba.tailnet.ts.net"
        syncClient.deviceToken = MockMacHubServer.shared.expectedBearerToken
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: tempDir)
    }

    /// Scenario 1: Capture -> Local Buffer -> Tailscale Upload -> Mac Delta Mirror -> Mac Asleep -> Offline FTS5 Search.
    func testCaptureSyncMirrorAndOfflineSearchWhenMacSleeps() async throws {
        let session = LocalSession(sessionId: "sess-1", captureMode: .voiceNote, consentTag: .solo)
        try bufferStore.saveSession(session)

        let audioBytes = Data("fake-aac-audio-payload".utf8)
        let chunkURL = bufferStore.fileURL(for: "chunk-1.m4a")
        try audioBytes.write(to: chunkURL)
        let sha = try AudioCaptureEngine.sha256Hex(of: chunkURL)

        let chunk = LocalAudioChunk(
            chunkId: "chunk-1",
            sessionId: session.sessionId,
            seqNum: 1,
            startedAt: Date().addingTimeInterval(-90),
            endedAt: Date().addingTimeInterval(-30),
            durationMs: 60_000,
            byteSize: Int64(audioBytes.count),
            sha256: sha,
            localRelPath: "chunk-1.m4a",
            captureMode: .voiceNote,
            consentTag: .solo,
            ingestState: .queuedForSync
        )
        try bufferStore.saveChunk(chunk)
        try bufferStore.addMomentPin(MomentPin(chunkId: "chunk-1", offsetMs: 14_000, label: "API deadline"))
        syncClient.refreshQueueStats()
        XCTAssertEqual(syncClient.pendingUploadCount, 1)

        // Mac returns processed Tier 1 + Tier 2 delta
        let now = Date()
        MockMacHubServer.shared.nextDeltaResponse = SyncDeltaResponse(
            latestSeq: 42,
            sessions: [
                MirrorSession(
                    sessionId: "sess-1", captureMode: .voiceNote, consentTag: .solo,
                    startedAt: now, endedAt: now, title: "API migration note",
                    tags: ["work"], summaryBullets: ["Move migration to Tuesday"], chunkIds: ["chunk-1"]
                )
            ],
            segments: [
                MirrorTranscriptSegment(
                    segmentId: "seg-1", chunkId: "chunk-1", sessionId: "sess-1",
                    seqNum: 1, startMs: 12_000, endMs: 22_000,
                    rawText: "We agreed to move the Bengaluru payment API migration to Tuesday.",
                    editedText: nil, speakerLabel: "harsha", qualityFlag: "ok"
                )
            ],
            memoryItems: [
                MirrorMemoryItem(
                    itemId: "mem-1", sessionId: "sess-1", itemType: .decision,
                    epistemicStatus: .extractedUnverified,
                    title: "Move payment API migration to Tuesday",
                    detailText: "Agreed to push migration to Tuesday.",
                    occurredAt: now, dueAt: nil, confidence: 0.92,
                    evidenceSpans: [
                        EvidenceSpan(
                            spanId: "sp-1", itemId: "mem-1", chunkId: "chunk-1",
                            segmentId: "seg-1", startMs: 12_000, endMs: 22_000,
                            verbatimQuote: "move the Bengaluru payment API migration to Tuesday",
                            recordedAt: now
                        )
                    ]
                )
            ],
            deletedChunkIds: [],
            deletedSessionIds: []
        )

        await syncClient.syncNow()

        // Verify upload contract + moment pins forwarded + queue drained
        XCTAssertEqual(syncClient.pendingUploadCount, 0)
        let uploaded = try XCTUnwrap(MockMacHubServer.shared.uploadedChunks["chunk-1"])
        XCTAssertEqual(uploaded.sha256, sha)
        XCTAssertEqual(uploaded.metadata?.momentPins.count, 1)
        XCTAssertEqual(uploaded.metadata?.momentPins.first?.offsetMs, 14_000)
        XCTAssertEqual(bufferStore.lastDeltaSeq(), 42)

        // MacBook Air goes to sleep — offline mirror must still answer FTS5 queries with 2s lead-in
        MockMacHubServer.shared.isOnline = false
        let reachable = await syncClient.checkReachability()
        XCTAssertFalse(reachable)

        let hits = try mirrorStore.searchOffline(query: "Bengaluru migration")
        XCTAssertFalse(hits.isEmpty)
        XCTAssertEqual(hits.first?.playbackLeadInMs, 10_000) // 12_000 - 2_000 lead-in
        // Local 48h audio cache must still exist for offline playback
        XCTAssertNotNil(bufferStore.localAudioURL(for: "chunk-1"))
    }

    /// Scenario 2: Laptop asleep during sync -> chunk stays queued -> wakes up -> flushes cleanly.
    func testStoreAndForwardWhenMacBookIsAsleep() async throws {
        MockMacHubServer.shared.isOnline = false

        let session = LocalSession(sessionId: "sess-sleep", captureMode: .session, consentTag: .consentedGroup)
        try bufferStore.saveSession(session)
        let url = bufferStore.fileURL(for: "sleep-chunk.m4a")
        try Data("buffered-while-traveling".utf8).write(to: url)
        let chunk = LocalAudioChunk(
            chunkId: "sleep-chunk", sessionId: "sess-sleep", seqNum: 1,
            byteSize: 24, sha256: try AudioCaptureEngine.sha256Hex(of: url),
            localRelPath: "sleep-chunk.m4a", captureMode: .session,
            consentTag: .consentedGroup, ingestState: .queuedForSync
        )
        try bufferStore.saveChunk(chunk)

        await syncClient.syncNow()
        XCTAssertEqual(syncClient.pendingUploadCount, 1)
        XCTAssertFalse(syncClient.reachability.isOnline)

        // Mac wakes up on home Wi-Fi
        MockMacHubServer.shared.isOnline = true
        await syncClient.syncNow()
        XCTAssertEqual(syncClient.pendingUploadCount, 0)
        XCTAssertTrue(syncClient.reachability.isOnline)
        XCTAssertNotNil(MockMacHubServer.shared.uploadedChunks["sleep-chunk"])
    }

    /// Scenario 3: Idempotent 200 OK retry vs 409 SHA-256 conflict rejection.
    func testIdempotentRetryAndConflictProtection() async throws {
        let session = LocalSession(sessionId: "sess-idem", captureMode: .voiceNote, consentTag: .solo)
        try bufferStore.saveSession(session)
        let url = bufferStore.fileURL(for: "idem.m4a")
        try Data("same-bytes".utf8).write(to: url)
        let sha = try AudioCaptureEngine.sha256Hex(of: url)

        let chunk = LocalAudioChunk(
            chunkId: "idem-chunk", sessionId: "sess-idem", seqNum: 1,
            byteSize: 10, sha256: sha, localRelPath: "idem.m4a",
            captureMode: .voiceNote, consentTag: .solo, ingestState: .queuedForSync
        )
        try bufferStore.saveChunk(chunk)

        // First upload -> 201 Created
        await syncClient.syncNow()
        XCTAssertEqual(syncClient.pendingUploadCount, 0)

        // Re-queue same chunk with identical hash -> 200 OK idempotent
        try bufferStore.saveChunk(chunk)
        await syncClient.syncNow()
        XCTAssertEqual(syncClient.pendingUploadCount, 0)

        // Re-queue same chunk_id with DIFFERENT hash -> 409 Conflict, must NOT mark synced
        var tampered = chunk
        tampered.sha256 = "0000000000000000"
        try bufferStore.saveChunk(tampered)
        await syncClient.syncNow()
        XCTAssertEqual(syncClient.pendingUploadCount, 1)
    }

    /// Scenario 4: Voice Note fast path uploads immediately (<5 MB) while Sessions wait for bulk sync.
    func testVoiceNoteFastPathOnlyUploadsSmallVoiceNotes() async throws {
        let s1 = LocalSession(sessionId: "s-fast", captureMode: .voiceNote, consentTag: .solo)
        try bufferStore.saveSession(s1)
        let vnURL = bufferStore.fileURL(for: "vn.m4a")
        try Data("short-note".utf8).write(to: vnURL)
        let vnChunk = LocalAudioChunk(
            chunkId: "vn-1", sessionId: "s-fast", seqNum: 1,
            byteSize: 10, sha256: try AudioCaptureEngine.sha256Hex(of: vnURL),
            localRelPath: "vn.m4a", captureMode: .voiceNote,
            consentTag: .solo, ingestState: .queuedForSync
        )
        try bufferStore.saveChunk(vnChunk)

        await syncClient.attemptFastPathUpload(for: vnChunk)
        XCTAssertNotNil(MockMacHubServer.shared.uploadedChunks["vn-1"])

        // Explicit session chunk should NOT use fast path
        let sessChunk = LocalAudioChunk(
            chunkId: "sess-chunk-1", sessionId: "s-fast", seqNum: 2,
            byteSize: 10, sha256: vnChunk.sha256,
            localRelPath: "vn.m4a", captureMode: .session,
            consentTag: .solo, ingestState: .queuedForSync
        )
        try bufferStore.saveChunk(sessChunk)
        await syncClient.attemptFastPathUpload(for: sessChunk)
        XCTAssertNil(MockMacHubServer.shared.uploadedChunks["sess-chunk-1"])
    }
}
