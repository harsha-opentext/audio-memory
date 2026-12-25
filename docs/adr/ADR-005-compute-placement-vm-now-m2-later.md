# ADR-005: Compute Placement — Linux VM Hub Today, Pluggable MacBook Air M2 Worker Later

- **Status:** Accepted
- **Date:** 2026-12-25
- **Context:** Harsha currently has an iPhone 16 Pro Max and a 4 vCPU / 8 GB RAM CPU-only Linux VM. A MacBook Air M2 (16 GB RAM) exists in the hardware plan but is not available right now.

## Decision

Design the Linux VM as the **permanent, autonomous canonical hub** (ingest, storage, SQLite DB, search API, backups) with a sequential overnight batch worker (`faster-whisper` INT8 + lightweight 3B local LLM). Decouple heavy ML compute behind a SQLite-backed **Worker Lease API** so the MacBook Air M2 can join later as an opportunistic high-accuracy worker (`mlx-whisper` `large-v3-turbo`, diarization, 8B/14B local LLM) without changing storage, sync, or client contracts.

## Rationale

1. **Works Today:** Harsha does not have to wait for the MacBook Air M2 to get daily utility.
2. **Respects 8 GB RAM Ceiling:** Sequential stage execution (`VAD → Whisper → Embed → 3B LLM`, never co-resident) keeps VM peak RAM around ~4.1 GB with ample headroom.
3. **Graceful Upgrade Path:** When the M2 arrives, it immediately boosts transcription and extraction quality (and can retroactively upgrade historical `transcript_runs` and `extraction_runs` while preserving user edits and adjudications).
4. **No Laptop Dependency:** If the MacBook is closed, traveling, or offline for weeks, the VM continues operating autonomously with zero disruption.

## Consequences

- **Positive:** Immediate Phase 1 viability, clean future performance leap, and resilient offline operation.
- **Negative:** Early VM-only transcripts (`small` INT8) and 3B extractions will have lower nuance than M2 (`large-v3-turbo` + 8B/14B)—explicitly mitigated by versioning every `transcript_run` and `extraction_run` for painless retroactive upgrades.
