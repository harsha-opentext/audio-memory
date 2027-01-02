import Foundation

/// Stores active & queued local audio chunks, sessions, bookmarks, and pending redactions.
/// Protected with `.completeUntilFirstUserAuthentication` so background recording works while locked.
public final class LocalBufferStore: @unchecked Sendable {
    public let db: SQLiteDatabase
    public let audioDirectory: URL
    public let maxBufferBytes: Int64

    public init(baseDirectory: URL, maxBufferBytes: Int64 = 10 * 1024 * 1024 * 1024) throws {
        self.audioDirectory = baseDirectory.appendingPathComponent("audio_buffer", isDirectory: true)
        self.maxBufferBytes = maxBufferBytes
        try FileManager.default.createDirectory(at: audioDirectory, withIntermediateDirectories: true)
        try? FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: audioDirectory.path
        )

        let dbPath = baseDirectory.appendingPathComponent("local_buffer.sqlite3").path
        self.db = try SQLiteDatabase(path: dbPath, fileProtection: .completeUntilFirstUserAuthentication)
        try createSchema()
    }

    private func createSchema() throws {
        try db.execute("""
            CREATE TABLE IF NOT EXISTS local_sessions (
                session_id TEXT PRIMARY KEY,
                capture_mode TEXT NOT NULL,
                consent_tag TEXT NOT NULL,
                privacy_tier TEXT NOT NULL,
                started_at_utc TEXT NOT NULL,
                ended_at_utc TEXT,
                timezone TEXT NOT NULL,
                user_title TEXT,
                tags_json TEXT NOT NULL,
                is_finalized INTEGER NOT NULL DEFAULT 0
            );

            CREATE TABLE IF NOT EXISTS local_chunks (
                chunk_id TEXT PRIMARY KEY,
                session_id TEXT NOT NULL REFERENCES local_sessions(session_id) ON DELETE CASCADE,
                seq_num INTEGER NOT NULL,
                started_at_utc TEXT NOT NULL,
                ended_at_utc TEXT,
                duration_ms INTEGER NOT NULL DEFAULT 0,
                overlap_ms INTEGER NOT NULL DEFAULT 0,
                codec TEXT NOT NULL,
                sample_rate INTEGER NOT NULL,
                byte_size INTEGER NOT NULL DEFAULT 0,
                sha256 TEXT NOT NULL DEFAULT '',
                local_rel_path TEXT NOT NULL,
                audio_route TEXT NOT NULL,
                end_reason TEXT NOT NULL,
                speech_seconds REAL,
                capture_mode TEXT NOT NULL,
                consent_tag TEXT NOT NULL,
                ingest_state TEXT NOT NULL,
                synced_at_utc TEXT,
                local_evicted INTEGER NOT NULL DEFAULT 0
            );

            CREATE TABLE IF NOT EXISTS local_moment_pins (
                pin_id TEXT PRIMARY KEY,
                chunk_id TEXT NOT NULL REFERENCES local_chunks(chunk_id) ON DELETE CASCADE,
                offset_ms INTEGER NOT NULL,
                label TEXT,
                created_at_utc TEXT NOT NULL
            );

            CREATE TABLE IF NOT EXISTS pending_range_deletions (
                id TEXT PRIMARY KEY,
                window_start_utc TEXT NOT NULL,
                window_end_utc TEXT NOT NULL,
                chunk_ids_json TEXT NOT NULL,
                reason TEXT NOT NULL,
                created_at_utc TEXT NOT NULL
            );

            CREATE TABLE IF NOT EXISTS sync_kv (
                key TEXT PRIMARY KEY,
                value TEXT NOT NULL
            );
            """)
    }

    public func fileURL(for relPath: String) -> URL {
        audioDirectory.appendingPathComponent(relPath)
    }

    public func saveSession(_ session: LocalSession) throws {
        let tagsData = try JSONEncoder().encode(session.tags)
        let tagsJSON = String(data: tagsData, encoding: .utf8) ?? "[]"
        try db.run("""
            INSERT OR REPLACE INTO local_sessions
            (session_id, capture_mode, consent_tag, privacy_tier, started_at_utc, ended_at_utc, timezone, user_title, tags_json, is_finalized)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
            """, bindings: [
                .text(session.sessionId),
                .text(session.captureMode.rawValue),
                .text(session.consentTag.rawValue),
                .text(session.privacyTier.rawValue),
                .date(session.startedAt),
                .optionalDate(session.endedAt),
                .text(session.timezone),
                .optionalText(session.userTitle),
                .text(tagsJSON),
                .bool(session.isFinalized)
            ])
    }

    public func saveChunk(_ chunk: LocalAudioChunk) throws {
        try db.run("""
            INSERT OR REPLACE INTO local_chunks
            (chunk_id, session_id, seq_num, started_at_utc, ended_at_utc, duration_ms, overlap_ms, codec,
             sample_rate, byte_size, sha256, local_rel_path, audio_route, end_reason, speech_seconds,
             capture_mode, consent_tag, ingest_state, synced_at_utc, local_evicted)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
            """, bindings: [
                .text(chunk.chunkId),
                .text(chunk.sessionId),
                .int(chunk.seqNum),
                .date(chunk.startedAt),
                .optionalDate(chunk.endedAt),
                .int(chunk.durationMs),
                .int(chunk.overlapMs),
                .text(chunk.codec),
                .int(chunk.sampleRate),
                .integer(chunk.byteSize),
                .text(chunk.sha256),
                .text(chunk.localRelPath),
                .text(chunk.audioRoute),
                .text(chunk.endReason.rawValue),
                .optionalDouble(chunk.speechSeconds),
                .text(chunk.captureMode.rawValue),
                .text(chunk.consentTag.rawValue),
                .text(chunk.ingestState.rawValue),
                .optionalDate(chunk.syncedAt),
                .bool(chunk.localEvicted)
            ])
    }

    public func addMomentPin(_ pin: MomentPin) throws {
        try db.run("""
            INSERT OR REPLACE INTO local_moment_pins (pin_id, chunk_id, offset_ms, label, created_at_utc)
            VALUES (?, ?, ?, ?, ?);
            """, bindings: [
                .text(pin.pinId),
                .text(pin.chunkId),
                .int(pin.offsetMs),
                .optionalText(pin.label),
                .date(pin.createdAt)
            ])
    }

    public func momentPins(for chunkId: String) throws -> [MomentPin] {
        try db.query("""
            SELECT pin_id, chunk_id, offset_ms, label, created_at_utc
            FROM local_moment_pins WHERE chunk_id = ? ORDER BY offset_ms ASC;
            """, bindings: [.text(chunkId)]) { stmt in
                MomentPin(
                    pinId: SQLiteColumn.text(stmt, 0),
                    chunkId: SQLiteColumn.text(stmt, 1),
                    offsetMs: SQLiteColumn.int(stmt, 2),
                    label: SQLiteColumn.optionalText(stmt, 3),
                    createdAt: ISO8601DateFormatter.parseRecollect(SQLiteColumn.text(stmt, 4))
                )
            }
    }

    public func queuedChunks() throws -> [LocalAudioChunk] {
        try fetchChunks(whereClause: "ingest_state = 'queued_for_sync' ORDER BY started_at_utc ASC")
    }

    public func recentChunks(limit: Int = 50) throws -> [LocalAudioChunk] {
        try fetchChunks(whereClause: "ingest_state != 'discarded_silence' AND ingest_state != 'redacted' ORDER BY started_at_utc DESC LIMIT \(limit)")
    }

    public func localAudioURL(for chunkId: String) -> URL? {
        guard let rows = try? db.query(
            "SELECT local_rel_path, local_evicted FROM local_chunks WHERE chunk_id = ? LIMIT 1;",
            bindings: [.text(chunkId)],
            map: { (SQLiteColumn.text($0, 0), SQLiteColumn.int($0, 1) == 1) }
        ), let first = rows.first, !first.1 else {
            return nil
        }
        let url = fileURL(for: first.0)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    public func markChunkSynced(_ chunkId: String, at date: Date = Date()) throws {
        try db.run(
            "UPDATE local_chunks SET ingest_state = 'synced', synced_at_utc = ? WHERE chunk_id = ?;",
            bindings: [.date(date), .text(chunkId)]
        )
    }

    public func pendingSyncCount() -> Int {
        (try? db.query("SELECT COUNT(*) FROM local_chunks WHERE ingest_state = 'queued_for_sync';") {
            SQLiteColumn.int($0, 0)
        }.first) ?? 0
    }

    public func localAudioDiskUsageBytes() -> Int64 {
        (try? db.query("SELECT COALESCE(SUM(byte_size), 0) FROM local_chunks WHERE local_evicted = 0 AND ingest_state IN ('recording', 'queued_for_sync', 'synced');") {
            SQLiteColumn.int64($0, 0)
        }.first) ?? 0
    }

    public func queueRangeDeletion(_ deletion: PendingRangeDeletion) throws {
        let idsJSON = String(data: try JSONEncoder().encode(deletion.chunkIds), encoding: .utf8) ?? "[]"
        try db.run("""
            INSERT OR REPLACE INTO pending_range_deletions
            (id, window_start_utc, window_end_utc, chunk_ids_json, reason, created_at_utc)
            VALUES (?, ?, ?, ?, ?, ?);
            """, bindings: [
                .text(deletion.id),
                .date(deletion.windowStart),
                .date(deletion.windowEnd),
                .text(idsJSON),
                .text(deletion.reason),
                .date(deletion.createdAt)
            ])
    }

    public func pendingRangeDeletions() throws -> [PendingRangeDeletion] {
        try db.query("""
            SELECT id, window_start_utc, window_end_utc, chunk_ids_json, reason, created_at_utc
            FROM pending_range_deletions ORDER BY created_at_utc ASC;
            """) { stmt in
                let rawIds = SQLiteColumn.text(stmt, 3)
                let ids = (try? JSONDecoder().decode([String].self, from: Data(rawIds.utf8))) ?? []
                return PendingRangeDeletion(
                    id: SQLiteColumn.text(stmt, 0),
                    windowStart: ISO8601DateFormatter.parseRecollect(SQLiteColumn.text(stmt, 1)),
                    windowEnd: ISO8601DateFormatter.parseRecollect(SQLiteColumn.text(stmt, 2)),
                    chunkIds: ids,
                    reason: SQLiteColumn.text(stmt, 4),
                    createdAt: ISO8601DateFormatter.parseRecollect(SQLiteColumn.text(stmt, 5))
                )
            }
    }

    public func clearPendingRangeDeletion(id: String) throws {
        try db.run("DELETE FROM pending_range_deletions WHERE id = ?;", bindings: [.text(id)])
    }

    /// Deletes local audio files and DB rows for chunks overlapping `[start, end]`,
    /// returning IDs of chunks that had already synced to the Mac (so a remote DELETE can be queued).
    @discardableResult
    public func redactChunks(overlappingStart start: Date, end: Date) throws -> [String] {
        let all = try fetchChunks(whereClause: "ingest_state != 'redacted'")
        let overlapping = all.filter { chunk in
            let chunkEnd = chunk.endedAt ?? Date()
            return chunkEnd >= start && chunk.startedAt <= end
        }
        var alreadySyncedIds: [String] = []
        for chunk in overlapping {
            if chunk.ingestState == .synced {
                alreadySyncedIds.append(chunk.chunkId)
            }
            let url = fileURL(for: chunk.localRelPath)
            try? FileManager.default.removeItem(at: url)
            try db.run("DELETE FROM local_chunks WHERE chunk_id = ?;", bindings: [.text(chunk.chunkId)])
        }
        return alreadySyncedIds
    }

    public func purgeLocalChunkAudio(chunkId: String) throws {
        if let url = localAudioURL(for: chunkId) {
            try? FileManager.default.removeItem(at: url)
        }
        try db.run("DELETE FROM local_chunks WHERE chunk_id = ?;", bindings: [.text(chunkId)])
    }

    /// Evicts synced local audio files older than 48 hours (or older synced files if over the 10 GB cap).
    public func evictExpiredSyncedAudio(now: Date = Date(), retentionHours: Double = 48) throws {
        let cutoff = now.addingTimeInterval(-retentionHours * 3600)
        let synced = try fetchChunks(whereClause: "ingest_state = 'synced' AND local_evicted = 0 ORDER BY synced_at_utc ASC")
        var currentBytes = localAudioDiskUsageBytes()

        for chunk in synced {
            let isExpired = (chunk.syncedAt ?? chunk.startedAt) < cutoff
            let overCap = currentBytes > maxBufferBytes
            if isExpired || overCap {
                let url = fileURL(for: chunk.localRelPath)
                try? FileManager.default.removeItem(at: url)
                try db.run("UPDATE local_chunks SET local_evicted = 1 WHERE chunk_id = ?;", bindings: [.text(chunk.chunkId)])
                currentBytes -= chunk.byteSize
            }
        }
    }

    public func lastDeltaSeq() -> Int64 {
        guard let str = (try? db.query("SELECT value FROM sync_kv WHERE key = 'last_delta_seq';") {
            SQLiteColumn.text($0, 0)
        }.first) else { return 0 }
        return Int64(str) ?? 0
    }

    public func setLastDeltaSeq(_ seq: Int64) throws {
        try db.run(
            "INSERT OR REPLACE INTO sync_kv (key, value) VALUES ('last_delta_seq', ?);",
            bindings: [.text(String(seq))]
        )
    }

    private func fetchChunks(whereClause: String) throws -> [LocalAudioChunk] {
        try db.query("""
            SELECT chunk_id, session_id, seq_num, started_at_utc, ended_at_utc, duration_ms, overlap_ms,
                   codec, sample_rate, byte_size, sha256, local_rel_path, audio_route, end_reason,
                   speech_seconds, capture_mode, consent_tag, ingest_state, synced_at_utc, local_evicted
            FROM local_chunks WHERE \(whereClause);
            """) { stmt in
                LocalAudioChunk(
                    chunkId: SQLiteColumn.text(stmt, 0),
                    sessionId: SQLiteColumn.text(stmt, 1),
                    seqNum: SQLiteColumn.int(stmt, 2),
                    startedAt: ISO8601DateFormatter.parseRecollect(SQLiteColumn.text(stmt, 3)),
                    endedAt: SQLiteColumn.optionalText(stmt, 4).map(ISO8601DateFormatter.parseRecollect),
                    durationMs: SQLiteColumn.int(stmt, 5),
                    overlapMs: SQLiteColumn.int(stmt, 6),
                    codec: SQLiteColumn.text(stmt, 7),
                    sampleRate: SQLiteColumn.int(stmt, 8),
                    byteSize: SQLiteColumn.int64(stmt, 9),
                    sha256: SQLiteColumn.text(stmt, 10),
                    localRelPath: SQLiteColumn.text(stmt, 11),
                    audioRoute: SQLiteColumn.text(stmt, 12),
                    endReason: ChunkEndReason(rawValue: SQLiteColumn.text(stmt, 13)) ?? .normalStop,
                    speechSeconds: SQLiteColumn.optionalDouble(stmt, 14),
                    captureMode: CaptureMode(rawValue: SQLiteColumn.text(stmt, 15)) ?? .voiceNote,
                    consentTag: ConsentTag(rawValue: SQLiteColumn.text(stmt, 16)) ?? .solo,
                    ingestState: ChunkIngestState(rawValue: SQLiteColumn.text(stmt, 17)) ?? .queuedForSync,
                    syncedAt: SQLiteColumn.optionalText(stmt, 18).map(ISO8601DateFormatter.parseRecollect),
                    localEvicted: SQLiteColumn.int(stmt, 19) == 1
                )
            }
    }
}
