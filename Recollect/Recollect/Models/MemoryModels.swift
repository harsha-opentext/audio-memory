import Foundation

public enum MemoryItemType: String, Codable, CaseIterable, Identifiable, Sendable {
    case commitment = "commitment"
    case decision = "decision"
    case factClaim = "fact_claim"
    case openQuestion = "open_question"
    case episodeSummary = "episode_summary"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .commitment: return "Commitment"
        case .decision: return "Decision"
        case .factClaim: return "Fact Claim"
        case .openQuestion: return "Open Question"
        case .episodeSummary: return "Summary"
        }
    }

    public var systemImage: String {
        switch self {
        case .commitment: return "checkmark.circle"
        case .decision: return "arrow.triangle.branch"
        case .factClaim: return "pin"
        case .openQuestion: return "questionmark.circle"
        case .episodeSummary: return "text.alignleft"
        }
    }
}

public enum EpistemicStatus: String, Codable, CaseIterable, Sendable {
    case extractedUnverified = "extracted_unverified"
    case userConfirmed = "user_confirmed"
    case userEdited = "user_edited"
    case disputed = "disputed"
    case retracted = "retracted"
    case superseded = "superseded"

    public var badgeLabel: String {
        switch self {
        case .extractedUnverified: return "Inferred"
        case .userConfirmed: return "Confirmed"
        case .userEdited: return "Edited"
        case .disputed: return "Disputed"
        case .retracted: return "Retracted"
        case .superseded: return "Superseded"
        }
    }

    public var isVerified: Bool {
        self == .userConfirmed || self == .userEdited
    }
}

public struct MirrorSession: Identifiable, Codable, Hashable, Sendable {
    public let sessionId: String
    public let captureMode: CaptureMode
    public let consentTag: ConsentTag
    public let startedAt: Date
    public let endedAt: Date?
    public let title: String
    public let tags: [String]
    public let summaryBullets: [String]
    public let chunkIds: [String]

    public var id: String { sessionId }
}

public struct MirrorTranscriptSegment: Identifiable, Codable, Hashable, Sendable {
    public let segmentId: String
    public let chunkId: String
    public let sessionId: String
    public let seqNum: Int
    public let startMs: Int
    public let endMs: Int
    public let rawText: String
    public var editedText: String?
    public let speakerLabel: String
    public let qualityFlag: String

    public var id: String { segmentId }
    public var effectiveText: String { editedText ?? rawText }
    public var isEdited: Bool { editedText != nil }

    /// Architectural rule: playback always jumps 2 seconds before `startMs` for natural lead-in.
    public var playbackLeadInMs: Int {
        max(0, startMs - 2_000)
    }
}

public struct EvidenceSpan: Identifiable, Codable, Hashable, Sendable {
    public let spanId: String
    public let itemId: String
    public let chunkId: String
    public let segmentId: String
    public let startMs: Int
    public let endMs: Int
    public let verbatimQuote: String
    public let recordedAt: Date?

    public var id: String { spanId }

    public var playbackLeadInMs: Int {
        max(0, startMs - 2_000)
    }
}

public struct MirrorMemoryItem: Identifiable, Codable, Hashable, Sendable {
    public let itemId: String
    public let sessionId: String
    public let itemType: MemoryItemType
    public var epistemicStatus: EpistemicStatus
    public var title: String
    public var detailText: String
    public let occurredAt: Date
    public var dueAt: Date?
    public let confidence: Double
    public var evidenceSpans: [EvidenceSpan]

    public var id: String { itemId }
}

public struct OfflineSearchHit: Identifiable, Hashable, Sendable {
    public let id: String
    public let sessionId: String
    public let chunkId: String
    public let segmentId: String?
    public let startMs: Int
    public let endMs: Int
    public let snippet: String
    public let speakerLabel: String
    public let recordedAt: Date
    public let sessionTitle: String
    public let sourceKind: SourceKind

    public enum SourceKind: String, Sendable {
        case transcript = "Transcript"
        case memory = "Memory"
    }

    public var playbackLeadInMs: Int {
        max(0, startMs - 2_000)
    }
}

public enum GroundedSectionKind: String, Codable, Sendable {
    case verified = "verified"
    case inferred = "inferred"
    case conflicting = "conflicting"

    public var title: String {
        switch self {
        case .verified: return "Verified / Confirmed"
        case .inferred: return "Inferred (Provisional)"
        case .conflicting: return "Conflicting / Unclear"
        }
    }
}

public struct GroundedCitation: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public let chunkId: String
    public let startMs: Int
    public let endMs: Int
    public let timestampLabel: String
    public let verbatimQuote: String

    public var playbackLeadInMs: Int {
        max(0, startMs - 2_000)
    }
}

public struct GroundedAnswerSection: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public let kind: GroundedSectionKind
    public let statement: String
    public let citations: [GroundedCitation]
}

public struct GroundedQAResponse: Codable, Hashable, Sendable {
    public let query: String
    public let abstained: Bool
    public let abstentionReason: String?
    public let sections: [GroundedAnswerSection]
    public let generatedByModel: String?
}
