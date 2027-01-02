import Foundation
@testable import Recollect

/// In-process simulated MacBook Air M2 Hub over `URLProtocol`.
/// Enables deterministic, millisecond-fast end-to-end testing of every Tailscale API contract:
/// health probes (online vs asleep), idempotent chunk uploads (201/200/409), range redactions,
/// incremental mirror deltas, 3-label Q&A synthesis, transcript edits, and adjudications.
public final class MockMacHubServer: @unchecked Sendable {
    public static let shared = MockMacHubServer()

    private let lock = NSLock()
    public var isOnline: Bool = true
    public var hostname: String = "harsha-mba"
    public var expectedBearerToken: String = "test-256bit-token"

    public private(set) var uploadedChunks: [String: (sha256: String, bytes: Data, metadata: ChunkUploadMetadata?)] = [:]
    public private(set) var receivedRangeDeletions: [[String: Any]] = []
    public private(set) var receivedTranscriptEdits: [TranscriptEditRequest] = []
    public private(set) var receivedAdjudications: [(itemId: String, payload: AdjudicationRequest)] = []
    public private(set) var deletedSessionIds: [String] = []
    public private(set) var requestLog: [(method: String, path: String)] = []

    public var nextDeltaResponse: SyncDeltaResponse?
    public var nextQAResponse: GroundedQAResponse?

    public func reset() {
        lock.lock()
        defer { lock.unlock() }
        isOnline = true
        hostname = "harsha-mba"
        expectedBearerToken = "test-256bit-token"
        uploadedChunks.removeAll()
        receivedRangeDeletions.removeAll()
        receivedTranscriptEdits.removeAll()
        receivedAdjudications.removeAll()
        deletedSessionIds.removeAll()
        requestLog.removeAll()
        nextDeltaResponse = nil
        nextQAResponse = nil
    }

    public func makeURLSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockMacHubURLProtocol.self]
        return URLSession(configuration: config)
    }

    fileprivate func handle(request: URLRequest, bodyData: Data?) -> Result<(HTTPURLResponse, Data), Error> {
        lock.lock()
        defer { lock.unlock() }

        guard let url = request.url else {
            return .failure(URLError(.badURL))
        }
        let method = request.httpMethod ?? "GET"
        let path = url.path
        requestLog.append((method, path))

        if !isOnline {
            return .failure(URLError(.timedOut))
        }

        // Enforce per-device Bearer token authentication
        let authHeader = request.value(forHTTPHeaderField: "Authorization")
        if !expectedBearerToken.isEmpty && authHeader != "Bearer \(expectedBearerToken)" {
            return .success((httpResponse(url: url, status: 401), Data("{\"error\":\"unauthorized\"}".utf8)))
        }

        // GET /v1/health
        if method == "GET" && path == "/v1/health" {
            let health = MacHealthResponse(status: "ok", hostname: hostname, workerState: "idle", pendingJobs: 0)
            let data = (try? JSONEncoder().encode(health)) ?? Data()
            return .success((httpResponse(url: url, status: 200), data))
        }

        // PUT /v1/chunks/{chunkId}
        if method == "PUT" && path.hasPrefix("/v1/chunks/") {
            let chunkId = String(path.dropFirst("/v1/chunks/".count))
            let sha = request.value(forHTTPHeaderField: "X-Content-SHA256") ?? ""
            var decodedMeta: ChunkUploadMetadata?
            if let b64 = request.value(forHTTPHeaderField: "X-Chunk-Metadata"),
               let metaBytes = Data(base64Encoded: b64) {
                decodedMeta = try? JSONDecoder().decode(ChunkUploadMetadata.self, from: metaBytes)
            }
            if let existing = uploadedChunks[chunkId] {
                if existing.sha256 == sha {
                    return .success((httpResponse(url: url, status: 200), Data("{\"status\":\"already_stored\"}".utf8)))
                } else {
                    return .success((httpResponse(url: url, status: 409), Data("{\"error\":\"sha256_conflict\"}".utf8)))
                }
            }
            uploadedChunks[chunkId] = (sha256: sha, bytes: bodyData ?? Data(), metadata: decodedMeta)
            return .success((httpResponse(url: url, status: 201), Data("{\"status\":\"created\"}".utf8)))
        }

        // DELETE /v1/chunks/range
        if method == "DELETE" && path == "/v1/chunks/range" {
            if let bodyData,
               let obj = (try? JSONSerialization.jsonObject(with: bodyData)) as? [String: Any] {
                receivedRangeDeletions.append(obj)
            }
            return .success((httpResponse(url: url, status: 200), Data("{\"deleted\":true}".utf8)))
        }

        // GET /v1/sync/delta
        if method == "GET" && path == "/v1/sync/delta" {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            let payload = nextDeltaResponse ?? SyncDeltaResponse(
                latestSeq: 0, sessions: [], segments: [], memoryItems: [],
                deletedChunkIds: [], deletedSessionIds: []
            )
            let data = (try? encoder.encode(payload)) ?? Data()
            return .success((httpResponse(url: url, status: 200), data))
        }

        // POST /v1/query/ask
        if method == "POST" && path == "/v1/query/ask" {
            let payload = nextQAResponse ?? GroundedQAResponse(
                query: "", abstained: true,
                abstentionReason: "No matching recording found in your archive.",
                sections: [], generatedByModel: "qwen2.5-7b-4bit-mlx"
            )
            let data = (try? JSONEncoder().encode(payload)) ?? Data()
            return .success((httpResponse(url: url, status: 200), data))
        }

        // POST /v1/transcripts/edits
        if method == "POST" && path == "/v1/transcripts/edits" {
            if let bodyData, let edit = try? JSONDecoder().decode(TranscriptEditRequest.self, from: bodyData) {
                receivedTranscriptEdits.append(edit)
            }
            return .success((httpResponse(url: url, status: 200), Data("{\"ok\":true}".utf8)))
        }

        // POST /v1/memory/{id}/adjudicate
        if method == "POST" && path.hasPrefix("/v1/memory/") && path.hasSuffix("/adjudicate") {
            let itemId = path
                .replacingOccurrences(of: "/v1/memory/", with: "")
                .replacingOccurrences(of: "/adjudicate", with: "")
            if let bodyData, let req = try? JSONDecoder().decode(AdjudicationRequest.self, from: bodyData) {
                receivedAdjudications.append((itemId: itemId, payload: req))
            }
            return .success((httpResponse(url: url, status: 200), Data("{\"ok\":true}".utf8)))
        }

        // DELETE /v1/sessions/{id}
        if method == "DELETE" && path.hasPrefix("/v1/sessions/") {
            let sid = String(path.dropFirst("/v1/sessions/".count))
            deletedSessionIds.append(sid)
            return .success((httpResponse(url: url, status: 200), Data("{\"deleted\":true}".utf8)))
        }

        return .success((httpResponse(url: url, status: 404), Data()))
    }

    private func httpResponse(url: URL, status: Int) -> HTTPURLResponse {
        HTTPURLResponse(
            url: url,
            statusCode: status,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"]
        )!
    }
}

public final class MockMacHubURLProtocol: URLProtocol {
    public override class func canInit(with request: URLRequest) -> Bool { true }
    public override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    public override func startLoading() {
        let body = readBody(from: request)
        switch MockMacHubServer.shared.handle(request: request, bodyData: body) {
        case .success(let (response, data)):
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        case .failure(let error):
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    public override func stopLoading() {}

    private func readBody(from request: URLRequest) -> Data? {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 16_384)
        while stream.hasBytesAvailable {
            let read = stream.read(&buffer, maxLength: buffer.count)
            if read <= 0 { break }
            data.append(buffer, count: read)
        }
        return data
    }
}
