import Foundation

public enum CaptureMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case voiceNote = "voice_note"
    case session = "session"
    case ambient = "ambient"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .voiceNote: return "Voice Note"
        case .session: return "Session"
        case .ambient: return "Ambient"
        }
    }

    public var shortLabel: String {
        switch self {
        case .voiceNote: return "Note"
        case .session: return "Session"
        case .ambient: return "Ambient"
        }
    }

    public var systemImage: String {
        switch self {
        case .voiceNote: return "waveform.circle.fill"
        case .session: return "record.circle"
        case .ambient: return "dot.radiowaves.left.and.right"
        }
    }
}

public enum ConsentTag: String, Codable, CaseIterable, Identifiable, Sendable {
    case solo = "solo"
    case consentedGroup = "consented_group"
    case ambientUntagged = "ambient_untagged"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .solo: return "Solo"
        case .consentedGroup: return "With Others (Consented)"
        case .ambientUntagged: return "Ambient"
        }
    }

    public var systemImage: String {
        switch self {
        case .solo: return "person.fill"
        case .consentedGroup: return "person.2.fill"
        case .ambientUntagged: return "waveform"
        }
    }
}

public enum PrivacyTier: String, Codable, Sendable {
    case localOnly = "local_only"
    case cloudAllowed = "cloud_allowed"
}

public enum ChunkIngestState: String, Codable, Sendable {
    case recording = "recording"
    case queuedForSync = "queued_for_sync"
    case uploading = "uploading"
    case synced = "synced"
    case discardedSilence = "discarded_silence"
    case redacted = "redacted"
}

public enum ChunkEndReason: String, Codable, Sendable {
    case normalStop = "normal_stop"
    case maxDurationRollover = "max_duration_rollover"
    case silenceAutoStop = "silence_auto_stop"
    case osInterruptionCall = "os_interruption_call"
    case osInterruptionMedia = "os_interruption_media"
    case routeChange = "route_change"
    case crashRecovered = "crash_recovered"
    case safetyCapReached = "safety_cap_reached"
}

public struct LocalSession: Identifiable, Codable, Hashable, Sendable {
    public let sessionId: String
    public var captureMode: CaptureMode
    public var consentTag: ConsentTag
    public var privacyTier: PrivacyTier
    public var startedAt: Date
    public var endedAt: Date?
    public var timezone: String
    public var userTitle: String?
    public var tags: [String]
    public var isFinalized: Bool

    public var id: String { sessionId }

    public init(
        sessionId: String = UUID().uuidString.lowercased(),
        captureMode: CaptureMode,
        consentTag: ConsentTag,
        privacyTier: PrivacyTier = .localOnly,
        startedAt: Date = Date(),
        endedAt: Date? = nil,
        timezone: String = TimeZone.current.identifier,
        userTitle: String? = nil,
        tags: [String] = [],
        isFinalized: Bool = false
    ) {
        self.sessionId = sessionId
        self.captureMode = captureMode
        self.consentTag = consentTag
        self.privacyTier = privacyTier
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.timezone = timezone
        self.userTitle = userTitle
        self.tags = tags
        self.isFinalized = isFinalized
    }
}

public struct MomentPin: Identifiable, Codable, Hashable, Sendable {
    public let pinId: String
    public let chunkId: String
    public let offsetMs: Int
    public var label: String?
    public let createdAt: Date

    public var id: String { pinId }

    public init(
        pinId: String = UUID().uuidString.lowercased(),
        chunkId: String,
        offsetMs: Int,
        label: String? = nil,
        createdAt: Date = Date()
    ) {
        self.pinId = pinId
        self.chunkId = chunkId
        self.offsetMs = offsetMs
        self.label = label
        self.createdAt = createdAt
    }
}

public struct LocalAudioChunk: Identifiable, Codable, Hashable, Sendable {
    public let chunkId: String
    public let sessionId: String
    public let seqNum: Int
    public let startedAt: Date
    public var endedAt: Date?
    public var durationMs: Int
    public var overlapMs: Int
    public var codec: String
    public var sampleRate: Int
    public var byteSize: Int64
    public var sha256: String
    public var localRelPath: String
    public var audioRoute: String
    public var endReason: ChunkEndReason
    public var speechSeconds: Double?
    public var captureMode: CaptureMode
    public var consentTag: ConsentTag
    public var ingestState: ChunkIngestState
    public var syncedAt: Date?
    public var localEvicted: Bool

    public var id: String { chunkId }

    public init(
        chunkId: String = UUID().uuidString.lowercased(),
        sessionId: String,
        seqNum: Int,
        startedAt: Date = Date(),
        endedAt: Date? = nil,
        durationMs: Int = 0,
        overlapMs: Int = 0,
        codec: String = "aac_lc_32k",
        sampleRate: Int = 16_000,
        byteSize: Int64 = 0,
        sha256: String = "",
        localRelPath: String,
        audioRoute: String = "built_in_mic",
        endReason: ChunkEndReason = .normalStop,
        speechSeconds: Double? = nil,
        captureMode: CaptureMode,
        consentTag: ConsentTag,
        ingestState: ChunkIngestState = .recording,
        syncedAt: Date? = nil,
        localEvicted: Bool = false
    ) {
        self.chunkId = chunkId
        self.sessionId = sessionId
        self.seqNum = seqNum
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.durationMs = durationMs
        self.overlapMs = overlapMs
        self.codec = codec
        self.sampleRate = sampleRate
        self.byteSize = byteSize
        self.sha256 = sha256
        self.localRelPath = localRelPath
        self.audioRoute = audioRoute
        self.endReason = endReason
        self.speechSeconds = speechSeconds
        self.captureMode = captureMode
        self.consentTag = consentTag
        self.ingestState = ingestState
        self.syncedAt = syncedAt
        self.localEvicted = localEvicted
    }
}
