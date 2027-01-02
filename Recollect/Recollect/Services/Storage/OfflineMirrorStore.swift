import Foundation

/// Read-only offline search mirror synced incrementally from Harsha's MacBook Air M2.
/// Protected with `.complete` file protection and `PRAGMA secure_delete = ON`.
/// Powers <80 ms FTS5 lexical search and Tier 2 memory browsing even while the Mac is asleep.
public final class OfflineMirrorStore: @unchecked Sendable {
    public let db: SQLiteDatabase

    public init(baseDirectory: URL) throws {
        let dbPath = baseDirectory.appendingPathComponent("recollect_mirror.sqlite3").path
        self.db = try SQLiteDatabase(path: dbPath, fileProtection: .complete)
        try createSchema()
    }

    private func createSchema() throws {
        try db.execute("""
            CREATE TABLE IF NOT EXISTS mirror_sessions (
                session_id TEXT PRIMARY KEY,
                capture_mode TEXT NOT NULL,
                consent_tag TEXT NOT NULL,
                started_at_utc TEXT NOT NULL,
                ended_at_utc TEXT,
                title TEXT NOT NULL,
                tags_json TEXT NOT NULL,
                summary_bullets_json TEXT NOT NULL,
                chunk_ids_json TEXT NOT NULL
            );

            CREATE TABLE IF NOT EXISTS mirror_segments (
                segment_id TEXT PRIMARY KEY,
                chunk_id TEXT NOT NULL,
                session_id TEXT NOT NULL REFERENCES mirror_sessions(session_id) ON DELETE CASCADE,
                seq_num INTEGER NOT NULL,
                start_ms INTEGER NOT NULL,
                end_ms INTEGER NOT NULL,
                raw_text TEXT NOT NULL,
                edited_text TEXT,
                speaker_label TEXT NOT NULL,
                quality_flag TEXT NOT NULL
            );

            CREATE VIRTUAL TABLE IF NOT EXISTS fts_segments USING fts5(
                segment_id UNINDEXED,
                session_id UNINDEXED,
                chunk_id UNINDEXED,
                effective_text
            );

            CREATE TABLE IF NOT EXISTS mirror_memory_items (
                item_id TEXT PRIMARY KEY,
                session_id TEXT NOT NULL REFERENCES mirror_sessions(session_id) ON DELETE CASCADE,
                item_type TEXT NOT NULL,
                epistemic_status TEXT NOT NULL,
                title TEXT NOT NULL,
                detail_text TEXT NOT NULL,
                occurred_at_utc TEXT NOT NULL,
                due_at_utc TEXT,
                confidence REAL NOT NULL
            );

            CREATE TABLE IF NOT EXISTS mirror_evidence_spans (
                span_id TEXT PRIMARY KEY,
                item_id TEXT NOT NULL REFERENCES mirror_memory_items(item_id) ON DELETE CASCADE,
                chunk_id TEXT NOT NULL,
                segment_id TEXT NOT NULL,
                start_ms INTEGER NOT NULL,
                end_ms INTEGER NOT NULL,
                verbatim_quote TEXT NOT NULL,
                recorded_at_utc TEXT
            );
            """)
    }

    public func applyDelta(_ delta: SyncDeltaResponse) throws {
        try db.inTransaction {
            for sessionId in delta.deletedSessionIds {
                try db.runUnlocked("DELETE FROM fts_segments WHERE session_id = ?;", bindings: [.text(sessionId)])
                try db.runUnlocked("DELETE FROM mirror_sessions WHERE session_id = ?;", bindings: [.text(sessionId)])
            }
            for chunkId in delta.deletedChunkIds {
                try db.runUnlocked("DELETE FROM fts_segments WHERE chunk_id = ?;", bindings: [.text(chunkId)])
                try db.runUnlocked("DELETE FROM mirror_segments WHERE chunk_id = ?;", bindings: [.text(chunkId)])
                try db.runUnlocked("DELETE FROM mirror_evidence_spans WHERE chunk_id = ?;", bindings: [.text(chunkId)])
                // Enforce provenance invariant: remove memory items with zero remaining spans
                try db.runUnlocked("""
                    DELETE FROM mirror_memory_items
                    WHERE item_id NOT IN (SELECT DISTINCT item_id FROM mirror_evidence_spans);
                    """)
            }
            for session in delta.sessions {
                try upsertSessionUnlocked(session)
            }
            for segment in delta.segments {
                try upsertSegmentUnlocked(segment)
            }
            for item in delta.memoryItems {
                try upsertMemoryItemUnlocked(item)
            }
        }
    }

    public func fetchSessions() throws -> [MirrorSession] {
        try db.query("""
            SELECT session_id, capture_mode, consent_tag, started_at_utc, ended_at_utc,
                   title, tags_json, summary_bullets_json, chunk_ids_json
            FROM mirror_sessions ORDER BY started_at_utc DESC;
            """) { stmt in
                let tags = (try? JSONDecoder().decode([String].self, from: Data(SQLiteColumn.text(stmt, 6).utf8))) ?? []
                let bullets = (try? JSONDecoder().decode([String].self, from: Data(SQLiteColumn.text(stmt, 7).utf8))) ?? []
                let chunks = (try? JSONDecoder().decode([String].self, from: Data(SQLiteColumn.text(stmt, 8).utf8))) ?? []
                return MirrorSession(
                    sessionId: SQLiteColumn.text(stmt, 0),
                    captureMode: CaptureMode(rawValue: SQLiteColumn.text(stmt, 1)) ?? .voiceNote,
                    consentTag: ConsentTag(rawValue: SQLiteColumn.text(stmt, 2)) ?? .solo,
                    startedAt: ISO8601DateFormatter.parseRecollect(SQLiteColumn.text(stmt, 3)),
                    endedAt: SQLiteColumn.optionalText(stmt, 4).map(ISO8601DateFormatter.parseRecollect),
                    title: SQLiteColumn.text(stmt, 5),
                    tags: tags,
                    summaryBullets: bullets,
                    chunkIds: chunks
                )
            }
    }

    public func fetchSegments(for sessionId: String) throws -> [MirrorTranscriptSegment] {
        try db.query("""
            SELECT segment_id, chunk_id, session_id, seq_num, start_ms, end_ms,
                   raw_text, edited_text, speaker_label, quality_flag
            FROM mirror_segments WHERE session_id = ? ORDER BY seq_num ASC, start_ms ASC;
            """, bindings: [.text(sessionId)]) { stmt in
                MirrorTranscriptSegment(
                    segmentId: SQLiteColumn.text(stmt, 0),
                    chunkId: SQLiteColumn.text(stmt, 1),
                    sessionId: SQLiteColumn.text(stmt, 2),
                    seqNum: SQLiteColumn.int(stmt, 3),
                    startMs: SQLiteColumn.int(stmt, 4),
                    endMs: SQLiteColumn.int(stmt, 5),
                    rawText: SQLiteColumn.text(stmt, 6),
                    editedText: SQLiteColumn.optionalText(stmt, 7),
                    speakerLabel: SQLiteColumn.text(stmt, 8),
                    qualityFlag: SQLiteColumn.text(stmt, 9)
                )
            }
    }

    public func applyLocalTranscriptEdit(segmentId: String, editedText: String) throws {
        try db.inTransaction {
            try db.runUnlocked(
                "UPDATE mirror_segments SET edited_text = ? WHERE segment_id = ?;",
                bindings: [.text(editedText), .text(segmentId)]
            )
            try db.runUnlocked(
                "UPDATE fts_segments SET effective_text = ? WHERE segment_id = ?;",
                bindings: [.text(editedText), .text(segmentId)]
            )
        }
    }

    public func fetchMemoryItems(statusFilter: EpistemicStatus? = nil, sessionId: String? = nil) throws -> [MirrorMemoryItem] {
        var clauses: [String] = []
        var bindings: [SQLiteValue] = []
        if let statusFilter {
            clauses.append("epistemic_status = ?")
            bindings.append(.text(statusFilter.rawValue))
        }
        if let sessionId {
            clauses.append("session_id = ?")
            bindings.append(.text(sessionId))
        }
        let whereSQL = clauses.isEmpty ? "" : "WHERE " + clauses.joined(separator: " AND ")
        let rawItems = try db.query("""
            SELECT item_id, session_id, item_type, epistemic_status, title, detail_text,
                   occurred_at_utc, due_at_utc, confidence
            FROM mirror_memory_items \(whereSQL) ORDER BY occurred_at_utc DESC;
            """, bindings: bindings) { stmt in
                MirrorMemoryItem(
                    itemId: SQLiteColumn.text(stmt, 0),
                    sessionId: SQLiteColumn.text(stmt, 1),
                    itemType: MemoryItemType(rawValue: SQLiteColumn.text(stmt, 2)) ?? .factClaim,
                    epistemicStatus: EpistemicStatus(rawValue: SQLiteColumn.text(stmt, 3)) ?? .extractedUnverified,
                    title: SQLiteColumn.text(stmt, 4),
                    detailText: SQLiteColumn.text(stmt, 5),
                    occurredAt: ISO8601DateFormatter.parseRecollect(SQLiteColumn.text(stmt, 6)),
                    dueAt: SQLiteColumn.optionalText(stmt, 7).map(ISO8601DateFormatter.parseRecollect),
                    confidence: SQLiteColumn.double(stmt, 8),
                    evidenceSpans: []
                )
            }

        return try rawItems.map { item in
            var copy = item
            copy.evidenceSpans = try fetchSpans(for: item.itemId)
            return copy
        }
    }

    public func updateMemoryAdjudication(
        itemId: String,
        newStatus: EpistemicStatus,
        editedTitle: String? = nil,
        editedDetail: String? = nil
    ) throws {
        if let editedTitle, let editedDetail {
            try db.run("""
                UPDATE mirror_memory_items
                SET epistemic_status = ?, title = ?, detail_text = ?
                WHERE item_id = ?;
                """, bindings: [.text(newStatus.rawValue), .text(editedTitle), .text(editedDetail), .text(itemId)])
        } else {
            try db.run(
                "UPDATE mirror_memory_items SET epistemic_status = ? WHERE item_id = ?;",
                bindings: [.text(newStatus.rawValue), .text(itemId)]
            )
        }
    }

    public func deleteSession(sessionId: String) throws {
        try db.inTransaction {
            try db.runUnlocked("DELETE FROM fts_segments WHERE session_id = ?;", bindings: [.text(sessionId)])
            try db.runUnlocked("DELETE FROM mirror_sessions WHERE session_id = ?;", bindings: [.text(sessionId)])
        }
    }

    /// Fast (<80ms) offline FTS5 search across verbatim transcripts + memory items.
    public func searchOffline(query rawQuery: String, limit: Int = 30) throws -> [OfflineSearchHit] {
        let trimmed = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        // Sanitize for FTS5 prefix matching
        let tokens = trimmed
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
        guard !tokens.isEmpty else { return [] }
        let ftsExpr = tokens.map { "\($0)*" }.joined(separator: " ")

        let transcriptHits = try db.query("""
            SELECT s.segment_id, s.session_id, s.chunk_id, s.start_ms, s.end_ms,
                   COALESCE(s.edited_text, s.raw_text), s.speaker_label,
                   ms.started_at_utc, ms.title
            FROM fts_segments f
            JOIN mirror_segments s ON s.segment_id = f.segment_id
            JOIN mirror_sessions ms ON ms.session_id = s.session_id
            WHERE fts_segments MATCH ?
            ORDER BY bm25(fts_segments)
            LIMIT ?;
            """, bindings: [.text(ftsExpr), .int(limit)]) { stmt in
                OfflineSearchHit(
                    id: "seg-\(SQLiteColumn.text(stmt, 0))",
                    sessionId: SQLiteColumn.text(stmt, 1),
                    chunkId: SQLiteColumn.text(stmt, 2),
                    segmentId: SQLiteColumn.text(stmt, 0),
                    startMs: SQLiteColumn.int(stmt, 3),
                    endMs: SQLiteColumn.int(stmt, 4),
                    snippet: SQLiteColumn.text(stmt, 5),
                    speakerLabel: SQLiteColumn.text(stmt, 6),
                    recordedAt: ISO8601DateFormatter.parseRecollect(SQLiteColumn.text(stmt, 7)),
                    sessionTitle: SQLiteColumn.text(stmt, 8),
                    sourceKind: .transcript
                )
            }

        let likePattern = "%\(trimmed)%"
        let memoryHits = try db.query("""
            SELECT m.item_id, m.session_id, e.chunk_id, e.segment_id, e.start_ms, e.end_ms,
                   m.title || ' — ' || m.detail_text, m.occurred_at_utc, ms.title
            FROM mirror_memory_items m
            JOIN mirror_evidence_spans e ON e.item_id = m.item_id
            JOIN mirror_sessions ms ON ms.session_id = m.session_id
            WHERE m.epistemic_status != 'retracted'
              AND (m.title LIKE ? OR m.detail_text LIKE ?)
            GROUP BY m.item_id
            LIMIT 10;
            """, bindings: [.text(likePattern), .text(likePattern)]) { stmt in
                OfflineSearchHit(
                    id: "mem-\(SQLiteColumn.text(stmt, 0))",
                    sessionId: SQLiteColumn.text(stmt, 1),
                    chunkId: SQLiteColumn.text(stmt, 2),
                    segmentId: SQLiteColumn.text(stmt, 3),
                    startMs: SQLiteColumn.int(stmt, 4),
                    endMs: SQLiteColumn.int(stmt, 5),
                    snippet: SQLiteColumn.text(stmt, 6),
                    speakerLabel: "Memory",
                    recordedAt: ISO8601DateFormatter.parseRecollect(SQLiteColumn.text(stmt, 7)),
                    sessionTitle: SQLiteColumn.text(stmt, 8),
                    sourceKind: .memory
                )
            }

        return memoryHits + transcriptHits
    }

    private func fetchSpans(for itemId: String) throws -> [EvidenceSpan] {
        try db.query("""
            SELECT span_id, item_id, chunk_id, segment_id, start_ms, end_ms, verbatim_quote, recorded_at_utc
            FROM mirror_evidence_spans WHERE item_id = ? ORDER BY start_ms ASC;
            """, bindings: [.text(itemId)]) { stmt in
                EvidenceSpan(
                    spanId: SQLiteColumn.text(stmt, 0),
                    itemId: SQLiteColumn.text(stmt, 1),
                    chunkId: SQLiteColumn.text(stmt, 2),
                    segmentId: SQLiteColumn.text(stmt, 3),
                    startMs: SQLiteColumn.int(stmt, 4),
                    endMs: SQLiteColumn.int(stmt, 5),
                    verbatimQuote: SQLiteColumn.text(stmt, 6),
                    recordedAt: SQLiteColumn.optionalText(stmt, 7).map(ISO8601DateFormatter.parseRecollect)
                )
            }
    }

    private func upsertSessionUnlocked(_ s: MirrorSession) throws {
        let tags = String(data: try JSONEncoder().encode(s.tags), encoding: .utf8) ?? "[]"
        let bullets = String(data: try JSONEncoder().encode(s.summaryBullets), encoding: .utf8) ?? "[]"
        let chunks = String(data: try JSONEncoder().encode(s.chunkIds), encoding: .utf8) ?? "[]"
        try db.runUnlocked("""
            INSERT OR REPLACE INTO mirror_sessions
            (session_id, capture_mode, consent_tag, started_at_utc, ended_at_utc, title, tags_json, summary_bullets_json, chunk_ids_json)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?);
            """, bindings: [
                .text(s.sessionId), .text(s.captureMode.rawValue), .text(s.consentTag.rawValue),
                .date(s.startedAt), .optionalDate(s.endedAt), .text(s.title),
                .text(tags), .text(bullets), .text(chunks)
            ])
    }

    private func upsertSegmentUnlocked(_ seg: MirrorTranscriptSegment) throws {
        try db.runUnlocked("""
            INSERT OR REPLACE INTO mirror_segments
            (segment_id, chunk_id, session_id, seq_num, start_ms, end_ms, raw_text, edited_text, speaker_label, quality_flag)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
            """, bindings: [
                .text(seg.segmentId), .text(seg.chunkId), .text(seg.sessionId),
                .int(seg.seqNum), .int(seg.startMs), .int(seg.endMs),
                .text(seg.rawText), .optionalText(seg.editedText),
                .text(seg.speakerLabel), .text(seg.qualityFlag)
            ])
        try db.runUnlocked("DELETE FROM fts_segments WHERE segment_id = ?;", bindings: [.text(seg.segmentId)])
        try db.runUnlocked("""
            INSERT INTO fts_segments (segment_id, session_id, chunk_id, effective_text)
            VALUES (?, ?, ?, ?);
            """, bindings: [.text(seg.segmentId), .text(seg.sessionId), .text(seg.chunkId), .text(seg.effectiveText)])
    }

    private func upsertMemoryItemUnlocked(_ item: MirrorMemoryItem) throws {
        guard !item.evidenceSpans.isEmpty else { return } // Enforce ADR-003 provenance invariant
        try db.runUnlocked("""
            INSERT OR REPLACE INTO mirror_memory_items
            (item_id, session_id, item_type, epistemic_status, title, detail_text, occurred_at_utc, due_at_utc, confidence)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?);
            """, bindings: [
                .text(item.itemId), .text(item.sessionId), .text(item.itemType.rawValue),
                .text(item.epistemicStatus.rawValue), .text(item.title), .text(item.detailText),
                .date(item.occurredAt), .optionalDate(item.dueAt), .double(item.confidence)
            ])
        for span in item.evidenceSpans {
            try db.runUnlocked("""
                INSERT OR REPLACE INTO mirror_evidence_spans
                (span_id, item_id, chunk_id, segment_id, start_ms, end_ms, verbatim_quote, recorded_at_utc)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?);
                """, bindings: [
                    .text(span.spanId), .text(span.itemId), .text(span.chunkId),
                    .text(span.segmentId), .int(span.startMs), .int(span.endMs),
                    .text(span.verbatimQuote), .optionalDate(span.recordedAt)
                ])
        }
    }

    /// Loads realistic sample sessions and provisional memories so Harsha can explore
    /// the Liquid Glass UI immediately before pairing his MacBook Air M2.
    public func seedSampleArchive() throws {
        let now = Date()
        let s1 = MirrorSession(
            sessionId: "sample-session-001",
            captureMode: .voiceNote,
            consentTag: .solo,
            startedAt: now.addingTimeInterval(-3600 * 5),
            endedAt: now.addingTimeInterval(-3600 * 5 + 95),
            title: "Post-sync recap with Rohan",
            tags: ["work", "migration"],
            summaryBullets: [
                "Pushing the API migration window to Tuesday morning after load-test review.",
                "Need to share the revised schema notes with Priya before Thursday."
            ],
            chunkIds: ["sample-chunk-001"]
        )
        let s2 = MirrorSession(
            sessionId: "sample-session-002",
            captureMode: .session,
            consentTag: .solo,
            startedAt: now.addingTimeInterval(-3600 * 26),
            endedAt: now.addingTimeInterval(-3600 * 26 + 420),
            title: "Evening walk — Indiranagar lease & run notes",
            tags: ["personal", "walk"],
            summaryBullets: [
                "Decided to keep Recollect strictly on MacBook Air M2 with SQLite and Tailscale.",
                "Check whether the Indiranagar apartment lease renewal notice is 30 or 60 days."
            ],
            chunkIds: ["sample-chunk-002"]
        )

        let segments: [MirrorTranscriptSegment] = [
            MirrorTranscriptSegment(
                segmentId: "seg-001", chunkId: "sample-chunk-001", sessionId: s1.sessionId,
                seqNum: 1, startMs: 4_000, endMs: 18_500,
                rawText: "Just spoke with Rohan—we are pushing the API migration to Tuesday morning so we have room to verify the benchmarks.",
                editedText: nil, speakerLabel: "harsha", qualityFlag: "ok"
            ),
            MirrorTranscriptSegment(
                segmentId: "seg-002", chunkId: "sample-chunk-001", sessionId: s1.sessionId,
                seqNum: 2, startMs: 19_000, endMs: 34_000,
                rawText: "Also remind me to send the updated architecture deck to Priya by Thursday afternoon.",
                editedText: nil, speakerLabel: "harsha", qualityFlag: "ok"
            ),
            MirrorTranscriptSegment(
                segmentId: "seg-003", chunkId: "sample-chunk-002", sessionId: s2.sessionId,
                seqNum: 1, startMs: 12_000, endMs: 28_000,
                rawText: "Right knee felt slightly tight after the 8 km run near 12th Main Indiranagar, probably need to stretch before Sunday.",
                editedText: nil, speakerLabel: "harsha", qualityFlag: "ok"
            ),
            MirrorTranscriptSegment(
                segmentId: "seg-004", chunkId: "sample-chunk-002", sessionId: s2.sessionId,
                seqNum: 2, startMs: 30_000, endMs: 49_000,
                rawText: "We should check whether the apartment lease renewal notice period is 30 days or 60 days before next week.",
                editedText: nil, speakerLabel: "harsha", qualityFlag: "ok"
            ),
            MirrorTranscriptSegment(
                segmentId: "seg-005", chunkId: "sample-chunk-002", sessionId: s2.sessionId,
                seqNum: 3, startMs: 52_000, endMs: 74_000,
                rawText: "Architecture call: keeping Recollect 100% on my MacBook Air M2 with SQLite and Tailscale—no external VM.",
                editedText: nil, speakerLabel: "harsha", qualityFlag: "ok"
            )
        ]

        let items: [MirrorMemoryItem] = [
            MirrorMemoryItem(
                itemId: "mem-001", sessionId: s1.sessionId, itemType: .commitment,
                epistemicStatus: .extractedUnverified,
                title: "Send updated architecture deck to Priya",
                detailText: "Share the revised architecture deck with Priya by Thursday afternoon.",
                occurredAt: s1.startedAt, dueAt: now.addingTimeInterval(3600 * 48), confidence: 0.91,
                evidenceSpans: [
                    EvidenceSpan(
                        spanId: "span-001", itemId: "mem-001", chunkId: "sample-chunk-001",
                        segmentId: "seg-002", startMs: 19_000, endMs: 34_000,
                        verbatimQuote: "remind me to send the updated architecture deck to Priya by Thursday afternoon",
                        recordedAt: s1.startedAt
                    )
                ]
            ),
            MirrorMemoryItem(
                itemId: "mem-002", sessionId: s2.sessionId, itemType: .openQuestion,
                epistemicStatus: .extractedUnverified,
                title: "Verify Indiranagar lease renewal notice period",
                detailText: "Confirm whether notice period is 30 or 60 days.",
                occurredAt: s2.startedAt, dueAt: nil, confidence: 0.88,
                evidenceSpans: [
                    EvidenceSpan(
                        spanId: "span-002", itemId: "mem-002", chunkId: "sample-chunk-002",
                        segmentId: "seg-004", startMs: 30_000, endMs: 49_000,
                        verbatimQuote: "check whether the apartment lease renewal notice period is 30 days or 60 days",
                        recordedAt: s2.startedAt
                    )
                ]
            ),
            MirrorMemoryItem(
                itemId: "mem-003", sessionId: s2.sessionId, itemType: .decision,
                epistemicStatus: .userConfirmed,
                title: "Run Recollect hub strictly on MacBook Air M2",
                detailText: "Use local SQLite + Tailscale on MacBook Air M2 with zero external VM dependency.",
                occurredAt: s2.startedAt, dueAt: nil, confidence: 0.96,
                evidenceSpans: [
                    EvidenceSpan(
                        spanId: "span-003", itemId: "mem-003", chunkId: "sample-chunk-002",
                        segmentId: "seg-005", startMs: 52_000, endMs: 74_000,
                        verbatimQuote: "keeping Recollect 100% on my MacBook Air M2 with SQLite and Tailscale—no external VM",
                        recordedAt: s2.startedAt
                    )
                ]
            ),
            MirrorMemoryItem(
                itemId: "mem-004", sessionId: s2.sessionId, itemType: .factClaim,
                epistemicStatus: .extractedUnverified,
                title: "Right knee felt tight after 8 km run",
                detailText: "Noted tightness after running near 12th Main Indiranagar.",
                occurredAt: s2.startedAt, dueAt: nil, confidence: 0.84,
                evidenceSpans: [
                    EvidenceSpan(
                        spanId: "span-004", itemId: "mem-004", chunkId: "sample-chunk-002",
                        segmentId: "seg-003", startMs: 12_000, endMs: 28_000,
                        verbatimQuote: "Right knee felt slightly tight after the 8 km run near 12th Main Indiranagar",
                        recordedAt: s2.startedAt
                    )
                ]
            )
        ]

        try applyDelta(SyncDeltaResponse(
            latestSeq: 0,
            sessions: [s1, s2],
            segments: segments,
            memoryItems: items,
            deletedChunkIds: [],
            deletedSessionIds: []
        ))
    }
}
