import XCTest
@testable import Recollect

@MainActor
final class E2EEpistemicAndQueryTests: XCTestCase {
    private var tempDir: URL!
    private var defaults: UserDefaults!
    private var suiteName: String!
    private var bufferStore: LocalBufferStore!
    private var mirrorStore: OfflineMirrorStore!
    private var syncClient: MacHubSyncClient!

    override func setUp() async throws {
        MockMacHubServer.shared.reset()
        tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("recollect-epistemic-\(UUID().uuidString)")
        suiteName = "com.harsha.recollect.epistemic.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
        bufferStore = try LocalBufferStore(baseDirectory: tempDir)
        mirrorStore = try OfflineMirrorStore(baseDirectory: tempDir)
        try mirrorStore.seedSampleArchive()
        syncClient = MacHubSyncClient(
            bufferStore: bufferStore,
            mirrorStore: mirrorStore,
            urlSession: MockMacHubServer.shared.makeURLSession(),
            userDefaults: defaults,
            useKeychain: false
        )
        syncClient.hubBaseURLString = "https://harsha-mba.tailnet.ts.net"
        syncClient.deviceToken = MockMacHubServer.shared.expectedBearerToken
        _ = await syncClient.checkReachability()
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: tempDir)
    }

    /// Scenario 8: Tier 1 transcript edit preserves immutable rawText, updates FTS5, and syncs to Mac.
    func testTranscriptEditOverlayPreservesRawTextAndReindexesFTS5() async throws {
        let original = try XCTUnwrap(try mirrorStore.fetchSegments(for: "sample-session-001").first)
        XCTAssertNil(original.editedText)

        let corrected = "Just spoke with Rohan Kulkarni—we are pushing the API migration to Wednesday."
        try mirrorStore.applyLocalTranscriptEdit(segmentId: original.segmentId, editedText: corrected)
        await syncClient.sendTranscriptEdit(TranscriptEditRequest(
            segmentId: original.segmentId,
            chunkId: original.chunkId,
            startMs: original.startMs,
            endMs: original.endMs,
            originalText: original.rawText,
            editedText: corrected
        ))

        let reloaded = try XCTUnwrap(try mirrorStore.fetchSegments(for: "sample-session-001").first)
        XCTAssertEqual(reloaded.rawText, original.rawText) // Immutable Tier 1 preserved
        XCTAssertEqual(reloaded.effectiveText, corrected)
        XCTAssertTrue(reloaded.isEdited)

        // FTS5 index immediately matches newly corrected surname
        let hits = try mirrorStore.searchOffline(query: "Kulkarni")
        XCTAssertEqual(hits.count, 1)
        XCTAssertEqual(MockMacHubServer.shared.receivedTranscriptEdits.count, 1)
    }

    /// Scenario 9: Tier 2 confirmation promotes status; retraction filters item out of offline search.
    func testAdjudicationConfirmAndRetractFilter() async throws {
        // Confirm mem-001
        try mirrorStore.updateMemoryAdjudication(itemId: "mem-001", newStatus: .userConfirmed)
        await syncClient.sendAdjudication(
            itemId: "mem-001",
            payload: AdjudicationRequest(action: "confirm", editedTitle: nil, editedDetail: nil, note: nil)
        )
        let confirmed = try mirrorStore.fetchMemoryItems(statusFilter: .userConfirmed)
        XCTAssertTrue(confirmed.contains(where: { $0.itemId == "mem-001" }))

        // Retract mem-004 (knee tightness claim) and verify memory hits exclude it
        try mirrorStore.updateMemoryAdjudication(itemId: "mem-004", newStatus: .retracted)
        let hits = try mirrorStore.searchOffline(query: "Right knee")
        XCTAssertFalse(hits.contains(where: { $0.sourceKind == .memory && $0.id == "mem-mem-004" }))
        XCTAssertEqual(MockMacHubServer.shared.receivedAdjudications.count, 1)
    }

    /// Scenario 10: Grounded Q&A preserves 3-label epistemic separation and abstention contract.
    func testGroundedQAThreeLabelContractAndAbstention() async throws {
        MockMacHubServer.shared.nextQAResponse = GroundedQAResponse(
            query: "What did I decide about the API migration?",
            abstained: false,
            abstentionReason: nil,
            sections: [
                GroundedAnswerSection(
                    id: "sec-1",
                    kind: .verified,
                    statement: "You confirmed running Recollect strictly on MacBook Air M2.",
                    citations: [
                        GroundedCitation(
                            id: "c-1", chunkId: "sample-chunk-002", startMs: 52_000, endMs: 74_000,
                            timestampLabel: "2026-12-25 18:10",
                            verbatimQuote: "keeping Recollect 100% on my MacBook Air M2"
                        )
                    ]
                ),
                GroundedAnswerSection(
                    id: "sec-2",
                    kind: .conflicting,
                    statement: "You mentioned Tuesday in one note and Wednesday in an edited note.",
                    citations: []
                )
            ],
            generatedByModel: "qwen2.5-7b-4bit-mlx"
        )

        let resp = try await syncClient.askGroundedQuestion("What did I decide about the API migration?")
        XCTAssertFalse(resp.abstained)
        XCTAssertEqual(resp.sections.count, 2)
        XCTAssertEqual(resp.sections[0].kind, .verified)
        XCTAssertEqual(resp.sections[0].citations.first?.playbackLeadInMs, 50_000)
        XCTAssertEqual(resp.sections[1].kind, .conflicting)

        // Abstention when archive has no matching evidence
        MockMacHubServer.shared.nextQAResponse = nil
        let abstained = try await syncClient.askGroundedQuestion("What is my passport number?")
        XCTAssertTrue(abstained.abstained)
        XCTAssertTrue(abstained.sections.isEmpty)
    }
}
