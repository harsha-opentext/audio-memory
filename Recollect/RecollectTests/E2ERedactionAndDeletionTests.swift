import XCTest
@testable import Recollect

@MainActor
final class E2ERedactionAndDeletionTests: XCTestCase {
    private var tempDir: URL!
    private var defaults: UserDefaults!
    private var suiteName: String!
    private var bufferStore: LocalBufferStore!
    private var mirrorStore: OfflineMirrorStore!
    private var syncClient: MacHubSyncClient!
    private var redactionService: RedactionService!
    private var captureEngine: AudioCaptureEngine!

    override func setUp() async throws {
        MockMacHubServer.shared.reset()
        tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("recollect-redact-\(UUID().uuidString)")
        suiteName = "com.harsha.recollect.redact.\(UUID().uuidString)"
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
        redactionService = RedactionService(
            bufferStore: bufferStore,
            mirrorStore: mirrorStore,
            syncClient: syncClient
        )
        captureEngine = AudioCaptureEngine(bufferStore: bufferStore) { _ in }
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: tempDir)
    }

    /// Scenario 5: "Forget Last 5m" while Mac is asleep wipes local files immediately
    /// and delivers DELETE /v1/chunks/range once MacBook Air wakes up.
    func testForgetLastFiveMinutesQueuesRemoteDeleteAndFlushesOnMacWake() async throws {
        let now = Date()
        let session = LocalSession(sessionId: "sess-redact", captureMode: .session, consentTag: .consentedGroup)
        try bufferStore.saveSession(session)

        // Chunk 1: already synced 2 minutes ago (should trigger remote DELETE)
        let syncedURL = bufferStore.fileURL(for: "synced-recent.m4a")
        try Data("private-moment".utf8).write(to: syncedURL)
        let syncedChunk = LocalAudioChunk(
            chunkId: "synced-recent", sessionId: "sess-redact", seqNum: 1,
            startedAt: now.addingTimeInterval(-150), endedAt: now.addingTimeInterval(-90),
            byteSize: 14, sha256: "abc", localRelPath: "synced-recent.m4a",
            captureMode: .session, consentTag: .consentedGroup,
            ingestState: .synced, syncedAt: now.addingTimeInterval(-60)
        )
        try bufferStore.saveChunk(syncedChunk)

        // Chunk 2: unsynced 30 seconds ago (should vanish locally, zero remote DELETE needed)
        let unsyncedURL = bufferStore.fileURL(for: "unsynced-recent.m4a")
        try Data("unsynced-private".utf8).write(to: unsyncedURL)
        let unsyncedChunk = LocalAudioChunk(
            chunkId: "unsynced-recent", sessionId: "sess-redact", seqNum: 2,
            startedAt: now.addingTimeInterval(-40), endedAt: now.addingTimeInterval(-10),
            byteSize: 16, sha256: "def", localRelPath: "unsynced-recent.m4a",
            captureMode: .session, consentTag: .consentedGroup, ingestState: .queuedForSync
        )
        try bufferStore.saveChunk(unsyncedChunk)

        // MacBook is asleep during redaction
        MockMacHubServer.shared.isOnline = false
        let message = await redactionService.forgetLast(minutes: 5, activeEngine: captureEngine)
        XCTAssertTrue(message.contains("1 synced chunk"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: syncedURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: unsyncedURL.path))
        XCTAssertEqual(try bufferStore.pendingRangeDeletions().count, 1)

        // MacBook wakes up -> sync flushes durable DELETE /v1/chunks/range
        MockMacHubServer.shared.isOnline = true
        await syncClient.syncNow()

        XCTAssertEqual(try bufferStore.pendingRangeDeletions().count, 0)
        XCTAssertEqual(MockMacHubServer.shared.receivedRangeDeletions.count, 1)
        let deletedIds = MockMacHubServer.shared.receivedRangeDeletions.first?["chunk_ids"] as? [String]
        XCTAssertEqual(deletedIds, ["synced-recent"])
    }

    /// Scenario 6: Tombstone propagation from Mac purges local audio, FTS5 tokens, and orphaned Tier 2 memory items.
    func testMacTombstoneDeltaPurgesLocalAudioAndOrphanedMemory() async throws {
        try mirrorStore.seedSampleArchive()
        let session = LocalSession(sessionId: "sample-session-001", captureMode: .voiceNote, consentTag: .solo)
        try bufferStore.saveSession(session)
        let cachedURL = bufferStore.fileURL(for: "sample-chunk-001.m4a")
        try Data("cached-audio".utf8).write(to: cachedURL)
        try bufferStore.saveChunk(LocalAudioChunk(
            chunkId: "sample-chunk-001", sessionId: "sample-session-001", seqNum: 1,
            byteSize: 12, sha256: "123", localRelPath: "sample-chunk-001.m4a",
            captureMode: .voiceNote, consentTag: .solo, ingestState: .synced
        ))

        XCTAssertFalse(try mirrorStore.searchOffline(query: "Rohan").isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: cachedURL.path))

        // Mac emits deletion tombstone for sample-chunk-001
        MockMacHubServer.shared.nextDeltaResponse = SyncDeltaResponse(
            latestSeq: 99,
            sessions: [], segments: [], memoryItems: [],
            deletedChunkIds: ["sample-chunk-001"],
            deletedSessionIds: []
        )

        await syncClient.syncNow()

        XCTAssertTrue(try mirrorStore.searchOffline(query: "Rohan").isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: cachedURL.path))
        // Memory item mem-001 depended solely on sample-chunk-001 and must be cascade-deleted
        let remainingItems = try mirrorStore.fetchMemoryItems()
        XCTAssertFalse(remainingItems.contains(where: { $0.itemId == "mem-001" }))
    }

    /// Scenario 7: Hard-deleting a session cascades locally and calls DELETE /v1/sessions/{id} on Mac.
    func testHardDeleteSessionCascadesLocallyAndRemotely() async throws {
        try mirrorStore.seedSampleArchive()
        await syncClient.hardDeleteSession(sessionId: "sample-session-002")

        let sessions = try mirrorStore.fetchSessions()
        XCTAssertFalse(sessions.contains(where: { $0.sessionId == "sample-session-002" }))
        XCTAssertTrue(try mirrorStore.searchOffline(query: "Indiranagar").isEmpty)
        XCTAssertEqual(MockMacHubServer.shared.deletedSessionIds, ["sample-session-002"])
    }
}
