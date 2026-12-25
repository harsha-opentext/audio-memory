# 02 — System Architecture

## 1. End-to-End Topology

Recollect uses a **hub-and-spoke, local-first architecture** over a private WireGuard mesh (Tailscale). Every node has a single clear responsibility, and the Linux VM serves as the sole canonical source of truth.

```mermaid
flowchart TB
    subgraph Phone["iPhone 16 Pro Max (Capture & Client)"]
        CAP["Capture Engine<br/>AVAudioSession + Opus Chunker"]
        LVAD["On-Device VAD Gate<br/>Drop Silence / Panic Redact"]
        LBUF["Encrypted Local Buffer<br/>SQLite Manifest + .ogg Chunks"]
        SYNC["Background Sync Agent<br/>URLSession (Wi-Fi / Charging)"]
        UI_M["iOS UI / Live Activity<br/>Timeline, Search, Audio Scrub"]
    end

    subgraph Mesh["Private Tailscale WireGuard Mesh (Zero Public Ports)"]
        TS["Encrypted Peer-to-Peer Tunnel<br/>Tailscale Identity + Device Token"]
    end

    subgraph VM["Linux VM (4 vCPU, 8 GB RAM — Canonical Hub)"]
        API["Ingest & Query API<br/>Single Process HTTP/HTTPS"]
        BLOB["Encrypted Blob Store (LUKS2)<br/>Content-Addressed .ogg Chunks"]
        DB["SQLite (WAL Mode)<br/>Metadata, FTS5, sqlite-vec, Job Queue"]
        WRK["Batch Worker (Nice 15)<br/>Silero VAD -> faster-whisper -> Extract"]
        WEB["Private Web UI<br/>Ask, Verify, Edit, Delete, Export"]
        BKP["Restic Encrypted Backup<br/>Nightly Offsite Snapshot"]
    end

    subgraph M2["MacBook Air M2 (16 GB RAM — Future Opportunistic Worker)"]
        M2W["High-Accuracy Worker<br/>mlx-whisper large-v3-turbo + Diarization + Local LLM"]
    end

    CAP --> LVAD --> LBUF --> SYNC
    SYNC <--> TS
    UI_M <--> TS
    TS <--> API
    API <--> BLOB
    API <--> DB
    WRK <--> BLOB
    WRK <--> DB
    WEB <--> API
    BLOB --> BKP
    DB --> BKP
    M2W <-.->|"Optional Job Lease over Tailscale"| TS
```

---

## 2. Architectural Principles & Component Boundaries

### 2.1 Single-Node Modular Monolith on the Linux VM
Running microservices on a 4 vCPU / 8 GB RAM VM wastes memory on container overhead and network serialization. Instead, the VM runs **two OS processes** managed by `systemd`:

1. **`recollect-server` (Always-On, Low Memory ~150–300 MB RAM):**
   - Handles chunked audio upload/ingest, idempotency verification, and SHA-256 checksumming.
   - Serves the Private Web UI and REST/JSON API for the iOS app.
   - Executes hybrid retrieval (SQLite FTS5 + `sqlite-vec`) and streams range-requested `.ogg` audio slices for instant timestamp playback.
   - Enforces authentication, hard-delete cascades, and export generation.
2. **`recollect-worker` (Batch Queue Consumer, `Nice=15`, `MemoryMax=5G`):**
   - Polls the SQLite `jobs` table using atomic lease acquisition (`BEGIN IMMEDIATE`).
   - Runs strictly **one heavy ML stage at a time** (never running Whisper and a local LLM simultaneously) so peak RAM stays safely below 5.5 GB on the 8 GB VM.
   - Writes versioned outputs back to SQLite and marks jobs complete.

### 2.2 Pluggable Compute Placement (VM Now, MacBook Air M2 Later)
Because the job queue lives in SQLite and is exposed via a small authenticated **Worker Lease API** on `recollect-server`, compute is decoupled from storage ([ADR-005](./adr/ADR-005-compute-placement-vm-now-m2-later.md)):

- **Today (VM-Only Mode):** `recollect-worker` runs on the Linux VM overnight (e.g., 00:00–06:00 local time, or immediately for short <3 min Voice Notes). It uses `faster-whisper` (`small` or `distil-large-v3` INT8) for ASR and a small quantized model or structured extraction pipeline for Tier 2 memory.
- **Future (M2 Opportunistic Acceleration):** When Harsha's MacBook Air M2 (16 GB RAM) is online and on AC power, an M2 worker agent leases `asr_high_accuracy`, `diarize`, or `extract_memory` jobs from the VM over Tailscale, downloads the `.ogg` chunk, runs Apple Silicon MLX (`whisper-large-v3-turbo` + `pyannote`/Sherpa diarization + 7B–8B local LLM), and uploads new versioned transcript/memory artifacts.
- **Zero Lock-In:** If the MacBook is asleep or away for weeks, the VM continues processing every recording autonomously at baseline quality. When the MacBook reconnects, it can optionally run an upgrade pass on high-value sessions (bookmarked recordings or meetings) without overwriting user corrections.

---

## 3. Dataflow & Job State Machine

Every audio chunk moves through a deterministic, idempotent state machine. Failures at any stage are isolated to that chunk and retried with exponential backoff without losing raw audio.

```mermaid
stateDiagram-v2
    [*] --> CapturedOnPhone
    CapturedOnPhone --> DiscardedSilence: Local VAD < threshold
    CapturedOnPhone --> RedactedOnPhone: User "Forget last N min"
    CapturedOnPhone --> QueuedForSync: Contains speech / Voice Note
    QueuedForSync --> UploadedVerified: SHA-256 match on VM
    UploadedVerified --> VadSegmented: Silero VAD speech spans
    VadSegmented --> Transcribed: ASR v1 stored (Tier 1)
    Transcribed --> IndexedLexical: FTS5 + Embeddings ready
    IndexedLexical --> MemoryExtracted: Provisional claims stored (Tier 2)
    MemoryExtracted --> Ready: Queryable & Verified
    Ready --> DeletedTombstone: User hard-delete cascade
```

### Key Invariants
- **Idempotent Ingest:** Chunks are identified by client-generated UUIDv7 (`chunk_id`) + `sha256`. Retrying an interrupted upload never creates duplicate recordings or transcripts.
- **Searchable Before Extraction:** A recording becomes full-text searchable as soon as `IndexedLexical` finishes—even if structured memory extraction is delayed, disabled, or fails.
- **No Silent Mutations:** Upgrading ASR from `small` (VM) to `large-v3-turbo` (M2) creates a new `transcript_version` row; the previous version remains archived (or pruneable) and all user edit overlays remap by timestamp span.

---

## 4. Storage & Backup Topology

- **Encrypted Volume (LUKS2):** All Recollect data (`/var/lib/recollect/`) resides on a LUKS2-encrypted block volume (or dedicated encrypted disk image/partition) on the Linux VM.
- **SQLite Hot Backups:** A nightly `systemd` timer runs `sqlite3 .backup` (online, WAL-safe) to a staging snapshot, then `restic` encrypts and deduplicates both the SQLite snapshot and `/var/lib/recollect/blobs/` to an offsite object store (e.g., Backblaze B2 or S3-compatible bucket) using client-side AES-256 encryption.
- **Deletion-Aware Backup Policy:** Because backups could otherwise resurrect deleted audio, `restic` retention is explicitly bounded (e.g., 14 daily snapshots) and Harsha can trigger an immediate `restic forget --prune` after a sensitive hard-delete (see [08-privacy-security-consent.md](./08-privacy-security-consent.md)).

---

## 5. Failure Modes & Graceful Degradation

| Failure Scenario | System Behavior |
| :--- | :--- |
| **Linux VM unreachable / offline** | iPhone continues recording and storing encrypted chunks locally (up to configurable cap, e.g., 10 GB = ~600+ hours of Opus). Sync resumes automatically when Tailscale reconnects. |
| **VM OOM or crash during Whisper** | `recollect-worker` lease expires after 30 min; `systemd` restarts worker; chunk resets to `UploadedVerified` and retries. `recollect-server` (separate process) stays online. |
| **LLM extraction produces malformed JSON** | Schema validator rejects output; chunk stays `IndexedLexical` (still fully searchable via FTS5/vector search) and flags extraction error in ops log. Zero corrupt claims written. |
| **iPhone battery low (<15%) or thermal throttling** | Ambient Mode auto-pauses; Quick Voice Notes remain available; background uploads defer until charging. |
