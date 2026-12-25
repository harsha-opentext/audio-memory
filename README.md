# Recollect — Personal Audio-Memory System Architecture

**Owner:** Harsha (single-user personal system)  
**Status:** Architecture RFC (v1.0 — Pre-Implementation)  
**Scope:** Architecture and system design only. No application code in this commit.

Recollect is a private, local-first personal audio-memory system designed for one user. Harsha's iPhone 16 Pro Max captures spoken moments through the day, syncs encrypted audio chunks to a private Linux VM over a zero-public-port mesh network, transcribes them in batch (no live transcription required), and builds a provenance-backed, queryable memory layer where **raw audio and verbatim transcripts remain the sole source of truth**.

---

## Core Architectural Thesis

Most "AI lifelogging" designs fail for three reasons: they assume iOS allows effortless 24/7 background recording, they let LLM summaries silently overwrite reality, and they over-engineer a multi-service cloud stack for one person.

Recollect takes the opposite stance:

1. **Intentional capture first; bounded ambient capture earned through validation.** Quick voice notes and explicit session recordings deliver 80% of the value with a fraction of the battery, acoustic, and consent cost. Always-on rolling-buffer recording is designed into the architecture as an opt-in mode, gated behind Phase 0 hardware and acoustic experiments on the iPhone 16 Pro Max.
2. **Strict epistemic separation.** The system enforces a hard wall between **Tier 0 (Immutable Audio Evidence)**, **Tier 1 (Versioned Verbatim Transcripts + Non-Destructive User Edits)**, and **Tier 2 (Provisional, Regenerable AI-Derived Memory)**. Every extracted claim, task, or summary must cite exact `(recording_id, start_ms, end_ms)` spans and never silently becomes fact.
3. **Boring, single-node hub + pluggable compute.** A single 4 vCPU / 8 GB RAM Linux VM runs the entire canonical hub using **SQLite (WAL + FTS5 + `sqlite-vec`)** and a content-addressed encrypted filesystem—zero Kafka, Redis, Postgres, or microservices. When Harsha's MacBook Air M2 (16 GB RAM) becomes available later, it joins over Tailscale as an opportunistic high-accuracy compute worker without changing the storage or query architecture.
4. **Privacy, consent, correction, deletion, and export are architectural primitives.** Zero public inbound ports (Tailscale-only), explicit consent guardrails, instant "Forget last N minutes" redaction, full cascading hard deletion (including documented backup-expiry semantics), and one-command open-format export.

---

## Hardware Topology

| Node | Specs | Availability | Architectural Role |
| :--- | :--- | :--- | :--- |
| **iPhone 16 Pro Max** | A18 Pro, ~4,685 mAh battery, 256 GB–1 TB storage | Always with Harsha | Capture, local VAD pre-filtering, encrypted rolling buffer, store-and-forward sync, mobile query/playback client |
| **Linux VM** | ~4 vCPUs, 8 GB RAM, no GPU, SSD | Always on (now) | Canonical hub: ingest API, encrypted blob store, SQLite database, overnight batch ASR/extraction worker, hybrid search API, encrypted offsite backups |
| **MacBook Air M2** | Apple Silicon M2, 16 GB unified RAM | Not available yet (future) | Opportunistic high-accuracy batch worker (`large-v3-turbo` ASR, speaker diarization, local LLM extraction via MLX) and desktop review/export client |

---

## Document Map

### Core Architecture Documents

| # | Document | Focus |
| :--- | :--- | :--- |
| 01 | [Product Shape](./docs/01-product-shape.md) | Challenged assumptions, capture modes, daily user loops, UX surfaces, explicit non-goals |
| 02 | [System Architecture](./docs/02-system-architecture.md) | End-to-end topology, component boundaries, compute placement (VM now, M2 later), job lifecycle |
| 03 | [iOS Capture & Sync](./docs/03-ios-capture-and-sync.md) | `AVAudioSession` design, interruption handling, VAD gating, crash safety, resumable chunked sync |
| 04 | [Transcription Pipeline](./docs/04-transcription-pipeline.md) | Audio normalization, Silero VAD, `faster-whisper` on 4 vCPU/8 GB RAM, diarization, model versioning |
| 05 | [Structured Memory](./docs/05-structured-memory.md) | Epistemic tiers, extraction schema, provenance invariants, user correction overlays, safe re-indexing |
| 06 | [Querying & Retrieval](./docs/06-querying-and-retrieval.md) | Hybrid search (FTS5 + vectors + temporal/entity filters), grounded synthesis, citation contract |
| 07 | [Data Model](./docs/07-data-model.md) | Logical & physical SQLite schema, blob storage layout, deletion cascade, open-format export spec |
| 08 | [Privacy, Security & Consent](./docs/08-privacy-security-consent.md) | Threat model, consent workflows, encryption at rest/transit, Tailscale zero-trust, retention & redaction |
| 09 | [Budgets & Capacity](./docs/09-budgets-and-capacity.md) | Engineering budgets for iPhone battery/storage, bandwidth, VM CPU/RAM/disk, M2 speedup, and monthly cost |
| 10 | [Risks & Mitigations](./docs/10-risks-and-mitigations.md) | Technical, iOS platform, epistemic, privacy/legal, and operational risks with severity ratings |
| 11 | [Open Questions](./docs/11-open-questions.md) | Unresolved decisions with recommended defaults, trade-offs, and revisit triggers |
| 12 | [Roadmap & Experiments](./docs/12-roadmap-and-experiments.md) | Phased implementation plan starting with Phase 0 validation experiments and explicit pass/fail gates |

### Architecture Decision Records (ADRs)

| ADR | Decision |
| :--- | :--- |
| [ADR-001](./docs/adr/ADR-001-capture-modes-over-blind-24x7.md) | Support tiered capture modes (Voice Note, Session, opt-in VAD-gated Ambient) instead of blind 24/7 recording |
| [ADR-002](./docs/adr/ADR-002-sqlite-and-filesystem-over-distributed-stack.md) | Use SQLite (WAL + FTS5 + `sqlite-vec`) and a content-addressed filesystem instead of Postgres/Kafka/object storage |
| [ADR-003](./docs/adr/ADR-003-epistemic-separation-and-provenance.md) | Enforce strict epistemic separation between immutable audio/transcripts and provisional AI-derived memory |
| [ADR-004](./docs/adr/ADR-004-tailscale-zero-public-surface.md) | Expose zero public inbound ports; connect all devices exclusively over a private Tailscale WireGuard mesh |
| [ADR-005](./docs/adr/ADR-005-compute-placement-vm-now-m2-later.md) | Run canonical hub + overnight batch ASR on the Linux VM today; attach MacBook Air M2 later as a pluggable worker |

---

## Suggested Reading Order

1. Start with **[01-product-shape.md](./docs/01-product-shape.md)** to align on what is actually worth building and which assumptions are challenged.
2. Read **[02-system-architecture.md](./docs/02-system-architecture.md)** and **[05-structured-memory.md](./docs/05-structured-memory.md)** for the system backbone and truth model.
3. Review **[03-ios-capture-and-sync.md](./docs/03-ios-capture-and-sync.md)** and **[04-transcription-pipeline.md](./docs/04-transcription-pipeline.md)** for the two hardest engineering constraints (iOS background audio and CPU-only ASR).
4. Check **[08-privacy-security-consent.md](./docs/08-privacy-security-consent.md)**, **[09-budgets-and-capacity.md](./docs/09-budgets-and-capacity.md)**, and **[12-roadmap-and-experiments.md](./docs/12-roadmap-and-experiments.md)** before writing a single line of code.
