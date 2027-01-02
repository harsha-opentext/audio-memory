import Foundation
import Observation

/// Store-and-forward private Tailscale sync client talking exclusively to Harsha's MacBook Air M2.
/// Performs a 2-second `/v1/health` probe before bulk transfer so laptop sleep costs zero battery.
@MainActor
@Observable
public final class MacHubSyncClient {
    public var hubBaseURLString: String {
        didSet { userDefaults.set(hubBaseURLString, forKey: "recollect.macHubURL") }
    }
    public var allowVoiceNoteFastPath: Bool {
        didSet { userDefaults.set(allowVoiceNoteFastPath, forKey: "recollect.voiceNoteFastPath") }
    }
    public var wifiOnlyUploads: Bool {
        didSet { userDefaults.set(wifiOnlyUploads, forKey: "recollect.wifiOnly") }
    }

    public private(set) var reachability: MacHubReachability = .unconfigured
    public private(set) var isSyncing: Bool = false
    public private(set) var pendingUploadCount: Int = 0
    public private(set) var lastSyncedAt: Date?
    public private(set) var lastSyncSummary: String?

    private let bufferStore: LocalBufferStore
    private let mirrorStore: OfflineMirrorStore
    private let urlSession: URLSession
    private let userDefaults: UserDefaults
    private var ephemeralToken: String?
    private let useKeychain: Bool
    private let tokenKey = "mac_hub_bearer_token"

    public init(
        bufferStore: LocalBufferStore,
        mirrorStore: OfflineMirrorStore,
        urlSession: URLSession = .shared,
        userDefaults: UserDefaults = .standard,
        useKeychain: Bool = true
    ) {
        self.bufferStore = bufferStore
        self.mirrorStore = mirrorStore
        self.urlSession = urlSession
        self.userDefaults = userDefaults
        self.useKeychain = useKeychain
        self.hubBaseURLString = userDefaults.string(forKey: "recollect.macHubURL") ?? ""
        self.allowVoiceNoteFastPath = userDefaults.object(forKey: "recollect.voiceNoteFastPath") as? Bool ?? true
        self.wifiOnlyUploads = userDefaults.object(forKey: "recollect.wifiOnly") as? Bool ?? true
        self.pendingUploadCount = bufferStore.pendingSyncCount()
        if !hubBaseURLString.isEmpty {
            self.reachability = .asleepOrOffline(lastError: nil)
        }
    }

    public var deviceToken: String {
        get {
            if !useKeychain { return ephemeralToken ?? "" }
            return KeychainStore.load(forKey: tokenKey) ?? ""
        }
        set {
            if !useKeychain {
                ephemeralToken = newValue.isEmpty ? nil : newValue
                return
            }
            if newValue.isEmpty { KeychainStore.delete(forKey: tokenKey) }
            else { KeychainStore.save(newValue, forKey: tokenKey) }
        }
    }

    public var baseURL: URL? {
        let trimmed = hubBaseURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return URL(string: trimmed)
    }

    public func refreshQueueStats() {
        pendingUploadCount = bufferStore.pendingSyncCount()
    }

    public func audioStreamRequest(chunkId: String) -> (url: URL, headers: [String: String])? {
        guard let base = baseURL, reachability.isOnline else { return nil }
        let url = base.appendingPathComponent("v1/chunks/\(chunkId)/audio")
        var headers: [String: String] = [:]
        if !deviceToken.isEmpty {
            headers["Authorization"] = "Bearer \(deviceToken)"
        }
        return (url, headers)
    }

    @discardableResult
    public func checkReachability() async -> Bool {
        guard let base = baseURL else {
            reachability = .unconfigured
            return false
        }
        reachability = .checking
        var req = URLRequest(url: base.appendingPathComponent("v1/health"))
        req.timeoutInterval = 2.5
        applyAuth(&req)

        do {
            let (data, resp) = try await urlSession.data(for: req)
            guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                reachability = .asleepOrOffline(lastError: "Hub unreachable")
                return false
            }
            let health = try? JSONDecoder().decode(MacHealthResponse.self, from: data)
            let host = health?.hostname ?? base.host ?? "MacBook Air M2"
            reachability = .online(hostname: host, lastChecked: Date())
            return true
        } catch {
            reachability = .asleepOrOffline(lastError: error.localizedDescription)
            return false
        }
    }

    /// Opportunistic full sync cycle: probe Mac -> flush pending deletes -> upload queued chunks -> pull offline mirror delta -> evict >48h synced audio.
    public func syncNow() async {
        guard !isSyncing else { return }
        isSyncing = true
        defer {
            isSyncing = false
            refreshQueueStats()
        }

        guard await checkReachability() else {
            lastSyncSummary = "MacBook Air M2 is asleep or unreachable. Recordings remain safely buffered."
            return
        }

        await flushPendingDeletions()
        let uploaded = await uploadQueuedChunks()
        let pulled = await pullMirrorDelta()
        try? bufferStore.evictExpiredSyncedAudio()

        lastSyncedAt = Date()
        lastSyncSummary = "Uploaded \(uploaded) chunk(s) · Synced \(pulled) mirror update(s)."
    }

    public func attemptFastPathUpload(for chunk: LocalAudioChunk) async {
        guard allowVoiceNoteFastPath, chunk.captureMode == .voiceNote, chunk.byteSize < 5_000_000 else {
            refreshQueueStats()
            return
        }
        if await checkReachability() {
            _ = await uploadSingleChunk(chunk)
            refreshQueueStats()
        }
    }

    public func flushPendingDeletions() async {
        guard let base = baseURL, let pending = try? bufferStore.pendingRangeDeletions(), !pending.isEmpty else { return }
        for item in pending {
            var req = URLRequest(url: base.appendingPathComponent("v1/chunks/range"))
            req.httpMethod = "DELETE"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            applyAuth(&req)
            let body: [String: Any] = [
                "window_start_utc": ISO8601DateFormatter.recollect.string(from: item.windowStart),
                "window_end_utc": ISO8601DateFormatter.recollect.string(from: item.windowEnd),
                "chunk_ids": item.chunkIds,
                "reason": item.reason
            ]
            req.httpBody = try? JSONSerialization.data(withJSONObject: body)
            if let (_, resp) = try? await urlSession.data(for: req),
               let http = resp as? HTTPURLResponse,
               (200..<300).contains(http.statusCode) {
                try? bufferStore.clearPendingRangeDeletion(id: item.id)
            }
        }
    }

    private func uploadQueuedChunks() async -> Int {
        guard let queued = try? bufferStore.queuedChunks(), !queued.isEmpty else { return 0 }
        var count = 0
        for chunk in queued {
            if await uploadSingleChunk(chunk) {
                count += 1
            }
        }
        return count
    }

    private func uploadSingleChunk(_ chunk: LocalAudioChunk) async -> Bool {
        guard let base = baseURL else { return false }
        let fileURL = bufferStore.fileURL(for: chunk.localRelPath)
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return false }

        let pins = (try? bufferStore.momentPins(for: chunk.chunkId)) ?? []
        let meta = ChunkUploadMetadata(
            chunkId: chunk.chunkId,
            sessionId: chunk.sessionId,
            seqNum: chunk.seqNum,
            startedAtUtc: ISO8601DateFormatter.recollect.string(from: chunk.startedAt),
            endedAtUtc: ISO8601DateFormatter.recollect.string(from: chunk.endedAt ?? Date()),
            timezone: TimeZone.current.identifier,
            durationMs: chunk.durationMs,
            overlapMs: chunk.overlapMs,
            codec: chunk.codec,
            sampleRate: chunk.sampleRate,
            audioRoute: chunk.audioRoute,
            endReason: chunk.endReason.rawValue,
            captureMode: chunk.captureMode.rawValue,
            consentTag: chunk.consentTag.rawValue,
            privacyTier: PrivacyTier.localOnly.rawValue,
            speechSeconds: chunk.speechSeconds,
            momentPins: pins.map {
                MomentPinDTO(
                    pinId: $0.pinId,
                    offsetMs: $0.offsetMs,
                    label: $0.label,
                    createdAtUtc: ISO8601DateFormatter.recollect.string(from: $0.createdAt)
                )
            }
        )

        var req = URLRequest(url: base.appendingPathComponent("v1/chunks/\(chunk.chunkId)"))
        req.httpMethod = "PUT"
        req.setValue("audio/mp4", forHTTPHeaderField: "Content-Type")
        req.setValue(chunk.sha256, forHTTPHeaderField: "X-Content-SHA256")
        if let metaData = try? JSONEncoder().encode(meta) {
            req.setValue(metaData.base64EncodedString(), forHTTPHeaderField: "X-Chunk-Metadata")
        }
        applyAuth(&req)

        do {
            let (_, resp) = try await urlSession.upload(for: req, fromFile: fileURL)
            guard let http = resp as? HTTPURLResponse else { return false }
            if http.statusCode == 200 || http.statusCode == 201 {
                try? bufferStore.markChunkSynced(chunk.chunkId)
                return true
            }
            return false
        } catch {
            return false
        }
    }

    private func pullMirrorDelta() async -> Int {
        guard let base = baseURL else { return 0 }
        let since = bufferStore.lastDeltaSeq()
        var comps = URLComponents(url: base.appendingPathComponent("v1/sync/delta"), resolvingAgainstBaseURL: false)
        comps?.queryItems = [URLQueryItem(name: "since", value: String(since))]
        guard let url = comps?.url else { return 0 }

        var req = URLRequest(url: url)
        applyAuth(&req)

        do {
            let (data, resp) = try await urlSession.data(for: req)
            guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return 0 }
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let delta = try decoder.decode(SyncDeltaResponse.self, from: data)
            try mirrorStore.applyDelta(delta)
            for deletedChunk in delta.deletedChunkIds {
                try? bufferStore.purgeLocalChunkAudio(chunkId: deletedChunk)
            }
            if delta.latestSeq > since {
                try? bufferStore.setLastDeltaSeq(delta.latestSeq)
            }
            return delta.sessions.count + delta.segments.count + delta.memoryItems.count
        } catch {
            return 0
        }
    }

    // MARK: - Live Mac Actions (Q&A, Edits, Adjudications, Hard Delete)

    public func askGroundedQuestion(_ query: String) async throws -> GroundedQAResponse {
        guard let base = baseURL else { throw URLError(.badURL) }
        var req = URLRequest(url: base.appendingPathComponent("v1/query/ask"))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.timeoutInterval = 25
        applyAuth(&req)
        req.httpBody = try JSONSerialization.data(withJSONObject: ["query": query])

        let (data, resp) = try await urlSession.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return try JSONDecoder().decode(GroundedQAResponse.self, from: data)
    }

    public func sendTranscriptEdit(_ edit: TranscriptEditRequest) async {
        guard let base = baseURL, reachability.isOnline else { return }
        var req = URLRequest(url: base.appendingPathComponent("v1/transcripts/edits"))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        applyAuth(&req)
        req.httpBody = try? JSONEncoder().encode(edit)
        _ = try? await urlSession.data(for: req)
    }

    public func sendAdjudication(itemId: String, payload: AdjudicationRequest) async {
        guard let base = baseURL, reachability.isOnline else { return }
        var req = URLRequest(url: base.appendingPathComponent("v1/memory/\(itemId)/adjudicate"))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        applyAuth(&req)
        req.httpBody = try? JSONEncoder().encode(payload)
        _ = try? await urlSession.data(for: req)
    }

    public func hardDeleteSession(sessionId: String) async {
        try? mirrorStore.deleteSession(sessionId: sessionId)
        guard let base = baseURL else { return }
        var req = URLRequest(url: base.appendingPathComponent("v1/sessions/\(sessionId)"))
        req.httpMethod = "DELETE"
        applyAuth(&req)
        _ = try? await urlSession.data(for: req)
    }

    private func applyAuth(_ request: inout URLRequest) {
        if !deviceToken.isEmpty {
            request.setValue("Bearer \(deviceToken)", forHTTPHeaderField: "Authorization")
        }
    }
}
