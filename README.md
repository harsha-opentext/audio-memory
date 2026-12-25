# Recollect — Personal Audio-Memory System Architecture

**Owner:** Harsha (single-user personal system)  
**Status:** Architecture RFC (v1.1 — Mac-First Revision, Pre-Implementation)  
**Scope:** Architecture and system design only. No application code in this commit.

Recollect is a private, local-first personal audio-memory system owned and operated solely by Harsha. Harsha's iPhone 16 Pro Max captures spoken moments through the day, buffers them encrypted locally, and syncs them over a zero-public-port private Tailscale mesh to Harsha's **MacBook Air M2 (16 GB)**—which serves as the canonical home, storage hub, and Apple Silicon MLX batch worker. Audio is transcribed and structured in batch (no live transcription required) into a provenance-backed, queryable memory layer where **raw audio and verbatim transcripts remain the sole source of truth**.

> **Revision Note (v1.1):** The v1.0 draft mistakenly treated an external Linux VM (Scarlett's Muse VM) as Harsha's own always-on server. Because an intimate personal audio archive must remain 100% under Harsha's sole hardware and legal ownership, v1.1 removes the Muse VM entirely from the architecture and makes Harsha's MacBook Air M2 (16 GB) the canonical hub and compute engine from Day 1, paired with an offline-capable iPhone search mirror to handle laptop sleep cleanly.

---

## Core Architectural Thesis

Most "AI lifelogging" designs fail for three reasons: they assume iOS allows effortless 24/7 background recording, they let LLM summaries silently overwrite reality, and they over-engineer a multi-service cloud stack for one person.

Recollect takes the opposite stance:

1. **Intentional capture first; bounded ambient capture earned through validation.** Quick voice notes and explicit session recordings deliver 80% of the value with a fraction of the battery, acoustic, and consent cost. Always-on rolling-buffer recording is designed into the architecture as an opt-in mode, gated behind Phase 0 hardware and acoustic experiments on the iPhone 16 Pro Max.
2. **Strict epistemic separation.** The system enforces a hard wall between **Tier 0 (Immutable Audio Evidence)**, **Tier 1 (Versioned Verbatim Transcripts + Non-Destructive User Edits)**, and **Tier 2 (Provisional, Regenerable AI-Derived Memory)**. Every extracted claim, task, or summary must cite exact `(chunk_id, start_ms, end_ms)` spans and never silently becomes fact.
3. **Single-owner, Mac-first hub + Apple Silicon MLX.** Harsha's MacBook Air M2 (16 GB unified memory) runs the entire canonical hub using **SQLite (WAL + FTS5 + `sqlite-vec`)** and a content-addressed FileVault-protected filesystem—zero cloud servers, zero third-party VMs, and zero Kafka/Redis/Postgres overhead. Apple Silicon MLX delivers fast, high-accuracy batch transcription (`whisper-large-v3-turbo`), diarization, and local 8B/14B extraction from Day 1. Because a laptop sleeps, the iPhone buffers audio store-and-forward locally and maintains a lightweight offline read-only search mirror. If 24/7 remote uptime is ever desired later, the exact same data directory migrates trivially to a Harsha-owned Apple Silicon Mac mini.
4. **Privacy, consent, correction, deletion, and export are architectural primitives.** Zero public inbound ports (Tailscale-only), FileVault 2 + iOS hardware encryption, explicit consent guardrails, instant "Forget last N minutes" redaction, full cascading hard deletion (including documented backup-expiry semantics), and one-command open-format export.

---

## Hardware Topology

| Node | Specs | Availability | Architectural Role |
| :--- | :--- | :--- | :--- |
| **iPhone 16 Pro Max** | A18 Pro, ~4,685 mAh battery, 256 GB–1 TB storage | Always with Harsha | Capture, local VAD pre-filtering, encrypted rolling buffer (up to 10 GB), store-and-forward sync, offline read-only search mirror, mobile query/playback client |
| **MacBook Air M2** | Apple Silicon M2, 16 GB unified RAM, fanless, FileVault 2 SSD | Harsha's primary computer (intermittent / docked overnight) | Canonical hub & batch worker: ingest API, content-addressed blob store, SQLite database, Apple Silicon MLX ASR (`large-v3-turbo`), diarization, local 8B/14B LLM extraction, hybrid search API, private Web UI, CLI, encrypted offsite `restic` backups |
| **Mac mini (Apple Silicon)** *(Optional Future)* | Dedicated home Mac (16 GB+ unified RAM) | Optional Phase 4 upgrade (100% Harsha-owned) | Drop-in always-on replacement for the MacBook Air hub if Harsha ever wants 24/7 remote audio streaming and always-on Q&A without waking his laptop |

*(Scarlett's Muse VM is explicitly excluded from Recollect so zero personal audio or transcripts ever reside on third-party infrastructure.)*

---

## Document Map

### Core Architecture Documents

| # | Document | Focus |
| :--- | :--- | :--- |
| 01 | [Product Shape](./docs/01-product-shape.md) | Challenged assumptions, capture modes, daily user loops, UX surfaces, explicit non-goals |
| 02 | [System Architecture](./docs/02-system-architecture.md) | End-to-end Mac-first topology, `launchd` boundaries, laptop sleep handling, job lifecycle |
| 03 | [iOS Capture & Sync](./docs/03-ios-capture-and-sync.md) | `AVAudioSession` design, interruption handling, VAD gating, crash safety, asymmetric store-and-forward sync & offline index mirror |
| 04 | [Transcription Pipeline](./docs/04-transcription-pipeline.md) | Audio normalization, Silero VAD, Apple Silicon `mlx-whisper` (`large-v3-turbo`), diarization, model versioning |
| 05 | [Structured Memory](./docs/05-structured-memory.md) | Epistemic tiers, extraction schema, local MLX LLM strategy, provenance invariants, user correction overlays, safe re-indexing |
| 06 | [Querying & Retrieval](./docs/06-querying-and-retrieval.md) | Hybrid search (FTS5 + vectors + temporal/entity filters), offline iPhone search, grounded synthesis, citation contract |
| 07 | [Data Model](./docs/07-data-model.md) | Logical & physical SQLite schema, macOS blob storage layout, mobile mirror subset, deletion cascade, open-format export spec |
| 08 | [Privacy, Security & Consent](./docs/08-privacy-security-consent.md) | Single-owner threat model, consent workflows, FileVault 2 & Keychain encryption, Tailscale zero-trust, retention & redaction |
| 09 | [Budgets & Capacity](./docs/09-budgets-and-capacity.md) | Engineering budgets for iPhone battery/storage, MacBook Air M2 unified RAM/thermals/SSD, sync bandwidth, and monthly cost |
| 10 | [Risks & Mitigations](./docs/10-risks-and-mitigations.md) | iOS platform, laptop availability, fanless M2 thermal/RAM, epistemic, privacy/legal, and operational risks |
| 11 | [Open Questions](./docs/11-open-questions.md) | Unresolved decisions with recommended defaults, trade-offs, and revisit triggers |
| 12 | [Roadmap & Experiments](./docs/12-roadmap-and-experiments.md) | Phased implementation plan starting with Phase 0 validation experiments on iPhone + M2 Air and explicit pass/fail gates |

### Architecture Decision Records (ADRs)

| ADR | Decision |
| :--- | :--- |
| [ADR-001](./docs/adr/ADR-001-capture-modes-over-blind-24x7.md) | Support tiered capture modes (Voice Note, Session, opt-in VAD-gated Ambient) instead of blind 24/7 recording |
| [ADR-002](./docs/adr/ADR-002-sqlite-and-filesystem-over-distributed-stack.md) | Use SQLite (WAL + FTS5 + `sqlite-vec`) and a content-addressed filesystem instead of Postgres/Kafka/object storage |
| [ADR-003](./docs/adr/ADR-003-epistemic-separation-and-provenance.md) | Enforce strict epistemic separation between immutable audio/transcripts and provisional AI-derived memory |
| [ADR-004](./docs/adr/ADR-004-tailscale-zero-public-surface.md) | Expose zero public inbound ports; connect Harsha's iPhone and Mac exclusively over a private Tailscale WireGuard mesh |
| [ADR-005](./docs/adr/ADR-005-mac-first-hub-and-compute-placement.md) | Remove external Linux VM; run canonical hub and Apple Silicon MLX compute on Harsha's MacBook Air M2 (16 GB) from Day 1 |

---

## Suggested Reading Order

1. Start with **[01-product-shape.md](./docs/01-product-shape.md)** to align on what is actually worth building and which assumptions are challenged.
2. Read **[02-system-architecture.md](./docs/02-system-architecture.md)** and **[05-structured-memory.md](./docs/05-structured-memory.md)** for the Mac-first system backbone and truth model.
3. Review **[03-ios-capture-and-sync.md](./docs/03-ios-capture-and-sync.md)** and **[04-transcription-pipeline.md](./docs/04-transcription-pipeline.md)** for iOS background audio, asymmetric laptop sync, and MLX transcription.
4. Check **[08-privacy-security-consent.md](./docs/08-privacy-security-consent.md)**, **[09-budgets-and-capacity.md](./docs/09-budgets-and-capacity.md)**, and **[12-roadmap-and-experiments.md](./docs/12-roadmap-and-experiments.md)** before writing a single line of code.
