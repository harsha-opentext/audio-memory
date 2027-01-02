import XCTest
@testable import Recollect

final class OfflineMirrorStoreTests: XCTestCase {
    func testSampleSeedFTS5SearchAndDeletionCascade() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let mirror = try OfflineMirrorStore(baseDirectory: tmp)
        try mirror.seedSampleArchive()

        let hits = try mirror.searchOffline(query: "Indiranagar")
        XCTAssertFalse(hits.isEmpty)
        XCTAssertEqual(hits.first?.playbackLeadInMs, max(0, (hits.first?.startMs ?? 0) - 2_000))

        // Verify tombstone deletion purges transcripts and dependent memory items
        try mirror.applyDelta(SyncDeltaResponse(
            latestSeq: 2,
            sessions: [], segments: [], memoryItems: [],
            deletedChunkIds: ["sample-chunk-002"],
            deletedSessionIds: []
        ))
        let postDeleteHits = try mirror.searchOffline(query: "Indiranagar")
        XCTAssertTrue(postDeleteHits.isEmpty)
    }
}
