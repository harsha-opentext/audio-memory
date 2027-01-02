import Foundation

public enum MacHubReachability: Equatable, Sendable {
    case unconfigured
    case checking
    case online(hostname: String, lastChecked: Date)
    case asleepOrOffline(lastError: String?)

    public var isOnline: Bool {
        if case .online = self { return true }
        return false
    }

    public var statusLabel: String {
        switch self {
        case .unconfigured: return "Mac Hub Not Set"
        case .checking: return "Checking Mac…"
        case .online(let host, _): return "\(host) Online"
        case .asleepOrOffline: return "Mac Asleep · Offline Mode"
        }
    }
}

public struct ChunkUploadMetadata: Codable, Sendable {
    public let chunkId: String
    public let sessionId: String
    public let seqNum: Int
    public let startedAtUtc: String
    public let endedAtUtc: String
    public let timezone: String
    public let durationMs: Int
    public let overlapMs: Int
    public let codec: String
    public let sampleRate: Int
    public let audioRoute: String
    public let endReason: String
    public let captureMode: String
    public let consentTag: String
    public let privacyTier: String
    public let speechSeconds: Double?
    public let momentPins: [MomentPinDTO]
}

public struct MomentPinDTO: Codable, Sendable {
    public let pinId: String
    public let offsetMs: Int
    public let label: String?
    public let createdAtUtc: String
}

public struct PendingRangeDeletion: Identifiable, Codable, Sendable {
    public let id: String
    public let windowStart: Date
    public let windowEnd: Date
    public let chunkIds: [String]
    public let reason: String
    public let createdAt: Date
}

public struct SyncDeltaResponse: Codable, Sendable {
    public let latestSeq: Int64
    public let sessions: [MirrorSession]
    public let segments: [MirrorTranscriptSegment]
    public let memoryItems: [MirrorMemoryItem]
    public let deletedChunkIds: [String]
    public let deletedSessionIds: [String]
}

public struct AdjudicationRequest: Codable, Sendable {
    public let action: String
    public let editedTitle: String?
    public let editedDetail: String?
    public let note: String?
}

public struct TranscriptEditRequest: Codable, Sendable {
    public let segmentId: String
    public let chunkId: String
    public let startMs: Int
    public let endMs: Int
    public let originalText: String
    public let editedText: String
}

public struct MacHealthResponse: Codable, Sendable {
    public let status: String
    public let hostname: String
    public let workerState: String?
    public let pendingJobs: Int?
}
