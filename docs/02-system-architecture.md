# 02 — System Architecture

## 1. End-to-End Topology

Recollect uses a **two-node, Mac-first, local-first architecture** over a private WireGuard mesh (Tailscale). Harsha owns every device in the topology: the **iPhone 16 Pro Max** captures and buffers audio (plus holds a lightweight offline search mirror), and **Harsha's MacBook Air M2 (16 GB)** serves as the sole canonical hub and Apple Silicon MLX batch worker.

```mermaid
flowchart TB
    subgraph Phone["iPhone 16 Pro Max (Capture & Mobile Client)"]
        CAP["Capture Engine<br/>AVAudioSession + Chunker"]
        LVAD["On-Device VAD Gate<br/>Drop Silence / Panic Redact"]
        LBUF["Encrypted Local Buffer<br/>SQLite Manifest + Audio Chunks (<=10 GB)"]
        SYNC["Store-and-Forward Sync<br/>URLSession (Wi-Fi / Tailscale)"]
        MIRROR["Offline Read-Only Search Mirror<br/>Transcripts + FTS5 + Tier 2 Memory"]
        UI_M["iOS UI / Live Activity<br/>Capture, Offline Search, Audio Scrub"]
    end

    subgraph Mesh["Private Tailscale WireGuard Mesh (Zero Public Ports)"]
        TS["Encrypted Peer-to-Peer Tunnel<br/>Tailscale Identity + Device Token<br/>(Direct LAN path when on home Wi-Fi)"]
    end

    subgraph Mac["MacBook Air M2 (16 GB Unified RAM — Canonical Hub & MLX Worker)"]
        API["recollect-server (launchd)<br/>Ingest, Sync, Query & Audio Range API"]
        BLOB["Content-Addressed Blob Store<br/>FileVault 2 Protected .ogg Chunks"]
        DB["SQLite (WAL Mode)<br/>Metadata, FTS5, sqlite-vec, Job Queue"]
        WRK["recollect-worker (launchd, AC Power)<br/>Silero VAD -> mlx-whisper -> MLX LLM"]
        WEB["Private Web UI & CLI<br/>Ask, Verify, Edit, Delete, Export"]
        BKP["Restic Encrypted Backup<br/>Scheduled Offsite Snapshot (B2/S3)"]
    end

    CAP --> LVAD --> LBUF --> SYNC
    SYNC <--> TS
    MIRROR <-->|"Compact Delta Sync"| SYNC
    UI_M <--> MIRROR
    UI_M <-->|"Live Q&A / Older Audio"| TS
    TS <--> API
    API <--> BLOB
    API <--> DB
    WRK <--> BLOB
    WRK <--> DB
    WEB <--> API
    BLOB --> BKP
    DB --> BKP
```

> **Optional Future Upgrade (100% Harsha-Owned):** If Harsha ever wants 24/7 remote audio streaming and always-on LLM Q&A without waking his laptop, the entire Mac hub (`~/Library/Application Support/Recollect/` + the two `launchd` agents) moves as-is to a dedicated **Harsha-owned Apple Silicon Mac mini** at home. Zero schema, sync, or client changes required.

---

## 2. Architectural Principles & Component Boundaries

### 2.1 Single-Node Modular Monolith on macOS (`launchd`)
Running Docker containers or microservices on a personal MacBook Air wastes battery, RAM, and developer time. Instead, the Mac runs **two native macOS `launchd` user agents** with zero container overhead:

1. **`com.harsha.recollect.server` (`recollect-server`, Always-Running When Mac Awake, ~150–250 MB RAM):**
   - Binds exclusively to `127.0.0.1` and the Tailscale interface (`tailscale serve` HTTPS)—zero public ports.
   - Handles chunked audio upload/ingest, idempotency verification, and SHA-256 checksumming.
   - Serves the Private Web UI and REST/JSON API for the iOS app.
   - Executes hybrid retrieval (SQLite FTS5 + `sqlite-vec`) and streams range-requested `.ogg` audio slices for instant timestamp playback.
   - Generates compact read-only search mirror deltas for the iPhone.
   - Enforces authentication, hard-delete cascades, and export generation.
2. **`com.harsha.recollect.worker` (`recollect-worker`, Event-Driven / Scheduled Batch Consumer):**
   - Polls the SQLite `jobs` table using atomic lease acquisition (`BEGIN IMMEDIATE`).
   - **Power & Thermal Discipline on Fanless MacBook Air M2:**
     - By default, runs heavy MLX jobs **only on AC power** (with a one-click CLI/UI override `recollect worker run-now --on-battery` when Harsha wants an urgent Voice Note transcribed immediately).
     - Acquires a scoped macOS `caffeinate -i -s` (prevent idle sleep while plugged in) assertion *only* while an active sync or batch job is running, releasing it immediately on completion so the Mac sleeps normally.
     - Runs at macOS `Background` QoS (`nice -n 15`) and strictly executes **one heavy MLX stage at a time** (never co-loading `mlx-whisper` and the 8B/14B LLM simultaneously) so Harsha's everyday apps (browser, IDE, calls) stay snappy on 16 GB unified RAM.
     - Paces long multi-hour backlogs in 5-minute chunk batches with brief thermal checks so the fanless M2 chassis stays cool and quiet.

### 2.2 Embracing Laptop Asymmetry (Why a MacBook Hub Works Cleanly)
A laptop is not a 24/7 data center server—it sleeps when the lid closes and travels in a backpack. Recollect designs around this reality instead of fighting it ([ADR-005](./adr/ADR-005-mac-first-hub-and-compute-placement.md)):

- **Capture never depends on the Mac:** The iPhone 16 Pro Max buffers up to 10 GB (~600+ hours of Opus) encrypted locally. Harsha can travel for weeks without opening his MacBook and lose zero recordings.
- **Sync is opportunistic and fast:** The moment both devices are awake on home Wi-Fi or Tailscale (e.g., evening at a desk or overnight plugged in), a full day's audio (16–55 MB) uploads in **5–20 seconds**, and M2 MLX processes the entire day in **5–15 minutes**.
- **Search works on iPhone even when the Mac is asleep:** After batch processing finishes, the Mac packages a compact read-only SQLite mirror (Tier 1 transcripts + FTS5 + Tier 2 structured memory, ~0.4–0.7 GB/year) that syncs down to the iPhone. Harsha can search years of transcripts and review commitments on his iPhone anywhere, completely offline.
- **When the Mac is awake:** iPhone transparently upgrades to live Mac connectivity for streaming older Tier 0 audio (>48h old) and running local 8B/14B LLM Q&A synthesis.

---

## 3. Dataflow & Job State Machine

Every audio chunk moves through a deterministic, idempotent state machine. Failures at any stage are isolated to that chunk and retried with exponential backoff without losing raw audio.

```mermaid
stateDiagram-v2
    [*] --> CapturedOnPhone
    CapturedOnPhone --> DiscardedSilence: Local VAD < threshold
    CapturedOnPhone --> RedactedOnPhone: User "Forget last N min"
    CapturedOnPhone --> QueuedForSync: Contains speech / Voice Note
    QueuedForSync --> UploadedVerified: SHA-256 match on Mac M2
    UploadedVerified --> VadSegmented: Silero VAD speech spans
    VadSegmented --> Transcribed: MLX large-v3-turbo (Tier 1)
    Transcribed --> IndexedLexical: FTS5 + Embeddings ready
    IndexedLexical --> MemoryExtracted: Local 8B/14B MLX claims (Tier 2)
    MemoryExtracted --> MirrorPublished: Read-only delta ready for iPhone
    MirrorPublished --> Ready: Queryable & Verified
    Ready --> DeletedTombstone: User hard-delete cascade
```

### Key Invariants
- **Idempotent Ingest:** Chunks are identified by client-generated UUIDv7 (`chunk_id`) + `sha256`. Retrying an interrupted upload never creates duplicate recordings or transcripts.
- **Searchable Before Extraction:** A recording becomes full-text searchable as soon as `IndexedLexical` finishes—even if structured memory extraction is deferred or fails.
- **No Silent Mutations:** Re-transcribing with a future Whisper/MLX model creates a new `transcript_run` row; previous runs remain archived (or pruneable) and all user edit overlays remap by timestamp span.

---

## 4. Storage & Backup Topology

- **Local macOS Storage (FileVault 2):** All Recollect data lives under `~/Library/Application Support/Recollect/` on Harsha's FileVault 2 encrypted APFS SSD (hardware-backed Secure Enclave encryption—automatically unlocked at macOS login, zero manual SSH unlock ceremony).
- **SQLite Hot Backups + Offsite `restic`:** A daily `launchd` job (running only on Wi-Fi + AC power) runs `sqlite3 .backup` (online, WAL-safe) to a local staging snapshot, then `restic` encrypts (client-side AES-256, passphrase stored in macOS Keychain) and deduplicates both the SQLite snapshot and `blobs/` to a Harsha-owned offsite object store (Backblaze B2 or S3-compatible bucket).
- **Time Machine Exclusion (Critical for Deletion Hygiene):** `~/Library/Application Support/Recollect/` is explicitly excluded from macOS Time Machine (`tmutil addexclusion`) so Time Machine snapshots do not silently resurrect hard-deleted sensitive audio. Disaster recovery is handled exclusively by deletion-aware `restic` backups.
- **Deletion-Aware Backup Policy:** `restic` retention is explicitly bounded (default: 14 daily + 4 weekly snapshots), and Harsha can trigger an immediate `restic forget --prune` from the UI or CLI after a sensitive hard-delete (see [08-privacy-security-consent.md](./08-privacy-security-consent.md)).

---

## 5. Failure Modes & Graceful Degradation

| Failure Scenario | System Behavior |
| :--- | :--- |
| **MacBook Air M2 asleep, lid closed, or traveling** | iPhone continues recording and buffering encrypted chunks locally (up to 10 GB = ~600+ hrs). Offline read-only search mirror on iPhone still answers lexical/memory queries and plays recent 48h audio. Sync resumes automatically when both devices reconnect over Tailscale/Wi-Fi. |
| **MacBook unplugged mid-batch (switches to battery)** | `recollect-worker` finishes the current 5-min chunk cleanly, releases `caffeinate`, and pauses remaining heavy MLX jobs until AC power returns (or user overrides). `recollect-server` stays running at <200 MB RAM. |
| **Memory pressure on 16 GB MacBook (heavy IDE/browser open)** | Worker runs strictly one MLX stage at a time (`Background` QoS). If macOS reports critical memory pressure or a worker exits unexpectedly, the SQLite lease expires after 15 min and retries cleanly on the next idle/AC window. |
| **LLM extraction produces malformed JSON** | Schema validator rejects output; chunk stays `IndexedLexical` (still fully searchable via FTS5/vector search) and flags extraction error in ops log. Zero corrupt claims written. |
| **iPhone battery low (<15%) or thermal throttling** | Ambient Mode auto-pauses; Quick Voice Notes remain available; background uploads defer until charging. |
