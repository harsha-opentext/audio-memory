import ActivityKit
import Foundation

public struct RecollectSessionAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable, Sendable {
        public var isPaused: Bool
        public var pauseReason: String?
        public var chunkCount: Int
        public var pinCount: Int
        public var audioRouteLabel: String

        public init(
            isPaused: Bool,
            pauseReason: String? = nil,
            chunkCount: Int = 1,
            pinCount: Int = 0,
            audioRouteLabel: String = "iPhone Mic"
        ) {
            self.isPaused = isPaused
            self.pauseReason = pauseReason
            self.chunkCount = chunkCount
            self.pinCount = pinCount
            self.audioRouteLabel = audioRouteLabel
        }
    }

    public var sessionId: String
    public var captureMode: CaptureMode
    public var consentTag: ConsentTag
    public var startedAt: Date

    public init(
        sessionId: String,
        captureMode: CaptureMode,
        consentTag: ConsentTag,
        startedAt: Date
    ) {
        self.sessionId = sessionId
        self.captureMode = captureMode
        self.consentTag = consentTag
        self.startedAt = startedAt
    }
}
