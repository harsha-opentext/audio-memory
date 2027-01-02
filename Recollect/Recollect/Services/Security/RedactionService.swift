import Foundation

/// Implements instant retroactive redaction ("Forget last 5m / 15m") across local buffer,
/// offline mirror, and durable Mac hub hard-delete queue.
@MainActor
public final class RedactionService {
    private let bufferStore: LocalBufferStore
    private let mirrorStore: OfflineMirrorStore
    private let syncClient: MacHubSyncClient

    public init(
        bufferStore: LocalBufferStore,
        mirrorStore: OfflineMirrorStore,
        syncClient: MacHubSyncClient
    ) {
        self.bufferStore = bufferStore
        self.mirrorStore = mirrorStore
        self.syncClient = syncClient
    }

    @discardableResult
    public func forgetLast(minutes: Int, activeEngine: AudioCaptureEngine) async -> String {
        let now = Date()
        let start = now.addingTimeInterval(-Double(minutes) * 60)

        // Immediately discard any active recording chunk overlapping this window
        await activeEngine.discardActiveChunkIfRecording()

        do {
            let syncedIds = try bufferStore.redactChunks(overlappingStart: start, end: now)
            if !syncedIds.isEmpty {
                let deletion = PendingRangeDeletion(
                    id: UUID().uuidString.lowercased(),
                    windowStart: start,
                    windowEnd: now,
                    chunkIds: syncedIds,
                    reason: "user_forget_last_\(minutes)m",
                    createdAt: now
                )
                try bufferStore.queueRangeDeletion(deletion)
                try mirrorStore.applyDelta(SyncDeltaResponse(
                    latestSeq: bufferStore.lastDeltaSeq(),
                    sessions: [], segments: [], memoryItems: [],
                    deletedChunkIds: syncedIds, deletedSessionIds: []
                ))
                await syncClient.flushPendingDeletions()
                return "Forgot last \(minutes)m locally and queued Mac hard-delete for \(syncedIds.count) synced chunk(s)."
            }
            return "Forgot last \(minutes)m locally. Zero synced chunks affected."
        } catch {
            return "Redaction error: \(error.localizedDescription)"
        }
    }
}
