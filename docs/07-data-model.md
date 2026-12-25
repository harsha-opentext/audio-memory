# 07 — Data Model, Deletion Cascade & Export Spec

Recollect stores all structured metadata, transcripts, search indexes, memory records, and job state in a single **SQLite database (WAL mode, `FOREIGN KEYS = ON`)** on Harsha's MacBook Air M2, paired with a **content-addressed blob directory** protected by FileVault 2 ([ADR-002](./adr/ADR-002-sqlite-and-filesystem-over-distributed-stack.md)).

---

## 1. Entity-Relationship Overview

```mermaid
erDiagram
    SESSIONS ||--o{ AUDIO_CHUNKS : contains
    AUDIO_CHUNKS ||--o{ MOMENT_PINS : has
    AUDIO_CHUNKS ||--o{ TRANSCRIPT_RUNS : transcribed_by
    TRANSCRIPT_RUNS ||--o{ TRANSCRIPT_SEGMENTS : produces
    TRANSCRIPT_SEGMENTS ||--o{ TRANSCRIPT_EDITS : corrected_by
    AUDIO_CHUNKS ||--o{ RETRIEVAL_WINDOWS : indexed_as
    EXTRACTION_RUNS ||--o{ MEMORY_ITEMS : produces
    MEMORY_ITEMS ||--|{ MEMORY_EVIDENCE_SPANS : grounded_in
    TRANSCRIPT_SEGMENTS ||--o{ MEMORY_EVIDENCE_SPANS : cited_by
    MEMORY_ITEMS ||--o{ MEMORY_ADJUDICATIONS : adjudicated_by
    ENTITIES ||--o{ MEMORY_ENTITY_LINKS : referenced_in
    MEMORY_ITEMS ||--o{ MEMORY_ENTITY_LINKS : links_to
```

---

## 2. Physical Table Specification

### Tier 0: Immutable Raw Evidence

| Table | Key Columns & Types | Notes / Invariants |
| :--- | :--- | :--- |
| **`sessions`** | `session_id` (TEXT PK, UUIDv7), `capture_mode` (TEXT: `voice_note`/`session`/`ambient`), `consent_tag` (TEXT: `solo`/`consented_group`/`ambient_untagged`), `privacy_tier` (TEXT: `local_only`/`cloud_allowed`), `started_at_utc` (TEXT ISO-8601), `ended_at_utc` (TEXT nullable), `timezone` (TEXT), `user_title` (TEXT nullable), `tags_json` (TEXT), `status` (TEXT) | Logical grouping of 1 or more rolling chunks. |
| **`audio_chunks`** | `chunk_id` (TEXT PK, UUIDv7), `session_id` (TEXT FK), `seq_num` (INT), `started_at_utc` (TEXT), `ended_at_utc` (TEXT), `duration_ms` (INT), `overlap_ms` (INT), `codec` (TEXT), `sample_rate` (INT), `byte_size` (INT), `sha256` (TEXT UNIQUE NOT NULL), `blob_rel_path` (TEXT), `audio_route` (TEXT), `end_reason` (TEXT), `speech_seconds` (REAL nullable), `ingest_state` (TEXT), `created_at_utc` (TEXT) | Immutable once verified. `blob_rel_path` points to `blobs/sha256/<aa>/<bb>/<sha256>.ogg` (or `.m4a`). |
| **`moment_pins`** | `pin_id` (TEXT PK), `chunk_id` (TEXT FK CASCADE), `offset_ms` (INT), `label` (TEXT nullable), `created_at_utc` (TEXT) | Bookmarks tapped by Harsha during capture. |

### Tier 1: Versioned Verbatim Transcripts & User Edits

| Table | Key Columns & Types | Notes / Invariants |
| :--- | :--- | :--- |
| **`transcript_runs`** | `run_id` (TEXT PK, UUIDv7), `chunk_id` (TEXT FK CASCADE), `worker_node` (TEXT: `mba_m2`/`mac_mini`/`iphone`), `engine` (TEXT), `model_name` (TEXT), `quantization` (TEXT), `vad_version` (TEXT), `vocab_hash` (TEXT), `is_active` (BOOL), `created_at_utc` (TEXT) | Partial unique index enforces at most one `is_active = 1` per `chunk_id`. |
| **`transcript_segments`** | `segment_id` (TEXT PK, UUIDv7), `run_id` (TEXT FK CASCADE), `chunk_id` (TEXT FK CASCADE), `seq_num` (INT), `start_ms` (INT), `end_ms` (INT), `raw_text` (TEXT), `speaker_label` (TEXT), `speaker_confidence` (REAL), `avg_logprob` (REAL), `no_speech_prob` (REAL), `quality_flag` (TEXT: `ok`/`low_confidence`/`overlap_trimmed`), `words_json` (TEXT nullable) | Immutable per ASR run. `words_json` stores word-level timestamps when available. |
| **`transcript_edits`** | `edit_id` (TEXT PK), `segment_id` (TEXT FK CASCADE), `chunk_id` (TEXT FK CASCADE), `start_ms` (INT), `end_ms` (INT), `original_text` (TEXT), `edited_text` (TEXT), `edited_at_utc` (TEXT) | Non-destructive overlay. Active display text = latest `edited_text` if present, else `raw_text`. Timestamp anchors allow remapping across new ASR runs. |
| **`custom_vocabulary`** | `term_id` (TEXT PK), `canonical_term` (TEXT UNIQUE), `phonetic_hints` (TEXT nullable), `category` (TEXT), `created_at_utc` (TEXT) | Fed into Whisper `initial_prompt` (top ~150 tokens). |

### Search & Retrieval Indexes

| Table | Key Columns & Types | Notes / Invariants |
| :--- | :--- | :--- |
| **`retrieval_windows`** | `window_id` (TEXT PK), `chunk_id` (TEXT FK CASCADE), `session_id` (TEXT FK CASCADE), `start_ms` (INT), `end_ms` (INT), `effective_text` (TEXT), `embedding_model` (TEXT), `updated_at_utc` (TEXT) | 45–60s overlapping windows built from effective (edit-applied) Tier 1 text. |
| **`fts_windows`** | SQLite `FTS5` virtual table indexing `effective_text`, `session_id`, `chunk_id` | Synchronized via application transaction whenever transcripts or edits update. |
| **`vec_windows`** | `sqlite-vec` virtual table (`window_id`, `embedding int8[384]` or `float[384]`) | Deleted atomically when `retrieval_windows` rows are purged. |

### Tier 2: Provisional Structured Memory & Adjudications

| Table | Key Columns & Types | Notes / Invariants |
| :--- | :--- | :--- |
| **`extraction_runs`** | `extraction_run_id` (TEXT PK), `session_id` (TEXT FK CASCADE), `worker_node` (TEXT), `model_name` (TEXT), `prompt_version` (TEXT), `schema_version` (TEXT), `created_at_utc` (TEXT) | Tracks exact model and prompt lineage for every extraction batch. |
| **`memory_items`** | `item_id` (TEXT PK, UUIDv7), `extraction_run_id` (TEXT FK), `item_type` (TEXT: `commitment`/`decision`/`fact_claim`/`open_question`/`episode_summary`), `epistemic_status` (TEXT: `extracted_unverified`/`user_confirmed`/`user_edited`/`disputed`/`retracted`/`superseded`), `title` (TEXT), `body_json` (TEXT), `occurred_at_utc` (TEXT), `due_at_utc` (TEXT nullable), `confidence` (REAL), `supersedes_item_id` (TEXT FK nullable), `created_at_utc` (TEXT) | Provisional until adjudicated. `body_json` holds typed fields per `item_type`. |
| **`memory_evidence_spans`** | `span_id` (TEXT PK), `item_id` (TEXT FK CASCADE), `chunk_id` (TEXT FK CASCADE), `segment_id` (TEXT FK CASCADE), `start_ms` (INT), `end_ms` (INT), `verbatim_quote` (TEXT NOT NULL) | **Mandatory provenance link.** App layer enforces ≥1 span per `memory_item` and verifies `verbatim_quote` exists in Tier 1 before insert. |
| **`memory_adjudications`** | `adjudication_id` (TEXT PK), `item_id` (TEXT FK CASCADE), `action` (TEXT: `confirm`/`edit`/`retract`/`complete`/`dismiss`), `previous_status` (TEXT), `new_status` (TEXT), `user_override_json` (TEXT nullable), `note` (TEXT nullable), `created_at_utc` (TEXT) | Append-only audit trail of Harsha's confirmations, edits, and retractions. |
| **`entities`** | `entity_id` (TEXT PK), `entity_type` (TEXT: `person`/`project`/`place`/`org`), `canonical_name` (TEXT), `aliases_json` (TEXT), `merged_into_entity_id` (TEXT nullable) | Supports non-destructive entity merging. |
| **`memory_entity_links`** | `item_id` (TEXT FK CASCADE), `entity_id` (TEXT FK CASCADE), `role` (TEXT) | Many-to-many join between memory items and canonical entities. |

### Operational, Sync & Audit Tables

| Table | Key Columns & Types | Notes / Invariants |
| :--- | :--- | :--- |
| **`jobs`** | `job_id` (TEXT PK), `job_type` (TEXT: `vad_asr`/`diarize`/`embed`/`extract`/`mirror_delta`), `target_id` (TEXT), `priority` (INT), `state` (TEXT: `queued`/`leased`/`done`/`failed`), `leased_by` (TEXT nullable), `lease_expires_utc` (TEXT nullable), `attempts` (INT), `last_error` (TEXT nullable) | Lightweight SQLite work queue consumed locally by `recollect-worker` on the MacBook Air M2. |
| **`sync_changelog`** | `seq` (INTEGER PK AUTOINCREMENT), `entity_table` (TEXT), `entity_id` (TEXT), `op` (TEXT: `upsert`/`delete`), `payload_json` (TEXT nullable), `created_at_utc` (TEXT) | Monotonic delta log powering incremental `GET /v1/sync/delta?since=<seq>` updates to the iPhone offline search mirror. |
| **`deletion_tombstones`** | `tombstone_id` (TEXT PK), `target_type` (TEXT: `chunk`/`session`/`time_range`), `target_id` (TEXT), `deleted_at_utc` (TEXT), `reason` (TEXT), `backup_purge_due_utc` (TEXT) | Records *only* IDs and timestamps (zero content/quotes) to prove deletion and track offsite backup expiration. |

---

## 3. macOS Local Storage Layout & Mobile Mirror Subset

### 3.1 Canonical Hub Directory (MacBook Air M2 — FileVault 2 Protected)
```text
~/Library/Application Support/Recollect/   # Excluded from Time Machine (tmutil addexclusion)
├── db/
│   ├── recollect.sqlite3                  # Primary WAL database
│   ├── recollect.sqlite3-wal
│   └── recollect.sqlite3-shm
├── blobs/
│   └── sha256/
│       └── a3/f9/<full-sha256>.ogg        # Immutable audio chunks
├── models/                                # Cached MLX Whisper, Silero VAD, E5 & MLX LLM weights
├── exports/                               # Temporary staging for user export bundles
└── config/
    └── policy.toml                        # Retention, privacy tiers, AC-power worker rules
```

### 3.2 iPhone Offline Read-Only Search Mirror
The iPhone maintains a compact read-only mirror SQLite database (`recollect_mirror.sqlite3`) populated incrementally via `sync_changelog`:
- **Included:** `sessions`, `moment_pins`, active `transcript_segments` (with `transcript_edits` applied, omitting `words_json` to save space), `fts_windows`, `memory_items`, `memory_evidence_spans`, and `entities`.
- **Excluded:** Raw Tier 0 audio blobs older than 48 hours (kept on Mac), archived non-active `transcript_runs`, `jobs`, and `words_json`.
- **Footprint:** ~150–400 MB/year—small enough for multi-year offline search on iPhone.

---

## 4. Cascading Hard Deletion Semantics

When Harsha deletes a chunk, session, or time range (e.g., *"Delete today 14:00–14:30"*):

1. **Single Atomic SQLite Transaction (on MacBook Air M2):**
   - Delete matching `audio_chunks` rows → `ON DELETE CASCADE` removes `moment_pins`, `transcript_runs`, `transcript_segments`, `transcript_edits`, `retrieval_windows`, and `memory_evidence_spans`.
   - Delete corresponding rows from `fts_windows` and `vec_windows`.
   - Any `memory_items` that now have **zero remaining `memory_evidence_spans`** are deleted (or if multi-span, flagged `needs_review` and regenerated without the deleted span).
   - Write a `delete` entry to `sync_changelog` and a minimal content-free row to `deletion_tombstones`.
2. **Filesystem & SQLite Free-Space Scrub:**
   - Unlink the `.ogg`/`.m4a` file from `blobs/sha256/...`.
   - Set SQLite `PRAGMA secure_delete = ON` so deleted B-tree pages and FTS5 tokens are zero-overwritten immediately rather than lingering in freelist pages.
3. **Device Propagation:**
   - Next iOS sync receives the `sync_changelog` tombstone and immediately purges the chunk's local audio cache, mirror segments, FTS5 entries, and derived memory rows (with `PRAGMA secure_delete = ON` on iOS as well).
4. **Backup Expiry Disclosure:**
   - Because Time Machine excludes Recollect, the only historical copies live in `restic`. UI clearly states: *"Deleted immediately from Mac and queued for iPhone wipe. Offsite encrypted backups expire in ≤14 days, or click 'Prune Backups Now' to run immediate `restic forget --prune`."*

---

## 5. Open-Format Export Specification

Harsha must never be locked into Recollect's app or SQLite schema. Running `recollect export --out <dir>` on the Mac (or triggering from the Web UI) produces a self-contained, human- and machine-readable archive:

```text
recollect-export-2026-12-25/
├── MANIFEST.json                   # Export version, timestamp, file list + SHA-256 checksums
├── audio/
│   └── 2026/12/25/<session_id>/<chunk_id>.ogg
├── transcripts/
│   ├── 2026/12/25/<session_id>.md  # Human-readable Markdown with timestamps & user edits marked
│   └── all_segments.jsonl          # Machine-readable raw ASR + edit overlays
├── memory/
│   ├── memory_items.jsonl          # All Tier 2 items with epistemic_status & evidence_spans
│   ├── entities.jsonl
│   └── adjudications.jsonl
└── snapshot/
    └── recollect.sqlite3           # Consistent point-in-time SQLite copy
```

- **Supports Partial Export:** Filter by date range, tag, or `exclude_audio` (for fast text-only backup/migration).
