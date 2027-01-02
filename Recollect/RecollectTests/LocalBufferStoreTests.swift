import XCTest
@testable import Recollect

final class LocalBufferStoreTests: XCTestCase {
    func testChunkPersistenceRedactionAndEviction() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let store = try LocalBufferStore(baseDirectory: tmp)
        let session = LocalSession(captureMode: .voiceNote, consentTag: .solo)
        try store.saveSession(session)

        let chunkURL = store.fileURL(for: "c1.m4a")
        try Data("audio-bytes".utf8).write(to: chunkURL)

        let now = Date()
        let chunk = LocalAudioChunk(
            chunkId: "c1",
            sessionId: session.sessionId,
            seqNum: 1,
            startedAt: now.addingTimeInterval(-120),
            endedAt: now.addingTimeInterval(-60),
            durationMs: 60_000,
            byteSize: 11,
            sha256: "deadbeef",
            localRelPath: "c1.m4a",
            captureMode: .voiceNote,
            consentTag: .solo,
            ingestState: .queuedForSync
        )
        try store.saveChunk(chunk)
        XCTAssertEqual(store.pendingSyncCount(), 1)

        try store.markChunkSynced("c1", at: now.addingTimeInterval(-49 * 3600))
        XCTAssertEqual(store.pendingSyncCount(), 0)

        try store.evictExpiredSyncedAudio(now: now, retentionHours: 48)
        XCTAssertNil(store.localAudioURL(for: "c1"))
    }
}
