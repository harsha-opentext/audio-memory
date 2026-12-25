# ADR-005: Mac-First Canonical Hub & Compute Placement (No Third-Party VM)

- **Status:** Accepted (Supersedes v1.0 "VM Now, M2 Later")
- **Date:** 2026-12-25
- **Context:** The v1.0 architecture brief misidentified an external Linux VM (Scarlett's Muse VM) as Harsha's own always-on server. Recollect is a deeply private, single-user personal audio archive that must be 100% owned, operated, and runnable by Harsha alone—and ultimately Mac-based without any dependency on Muse or Scarlett. Harsha owns an iPhone 16 Pro Max and a MacBook Air M2 (16 GB unified memory).

## Decision

Remove the external Linux VM (Scarlett's Muse VM) **entirely** from the architecture—not even as a temporary bootstrap node. Make **Harsha's MacBook Air M2 (16 GB)** the canonical hub, storage vault, and Apple Silicon MLX batch worker from Day 1, running two native macOS `launchd` agents (`recollect-server` + AC-power-gated `recollect-worker`).

Handle intermittent laptop availability (sleep / lid-closed / travel) architecturally via:
1. **Store-and-forward iPhone buffering** (up to 10 GB / ~600+ hrs locally, opportunistic sync over Tailscale).
2. **Fast M2 MLX batch bursts** (`mlx-whisper` `large-v3-turbo` + 7B–8B/14B MLX LLM processes an entire day in 6–25 minutes while docked/plugged in, instead of needing a 6-hour overnight CPU window).
3. **Offline read-only iPhone search mirror** (compact SQLite FTS5 + Tier 2 memory synced down from the Mac so Harsha can search his archive on iPhone even when the MacBook is asleep).
4. **Clean Phase 4 optional upgrade:** If 24/7 remote audio streaming or always-on Q&A is ever wanted, migrate the single data directory (`~/Library/Application Support/Recollect/`) and `launchd` agents as-is to a **Harsha-owned Apple Silicon Mac mini**.

## Rationale

1. **Sole Ownership & Privacy Boundary:** Storing intimate personal audio on someone else's VM (Scarlett's Muse VM) breaks the core security and privacy premise—even temporarily—and creates unnecessary migration debt.
2. **Dramatically Better Day-1 Quality & Speed:** Apple Silicon M2 runs `large-v3-turbo` (10–20× real-time), multi-speaker diarization, and 7B–8B/14B local LLMs from Day 1, eliminating the `small` INT8 CPU compromise and 3B CPU LLM bottleneck.
3. **Simpler Operations & Lower Cost:** Native FileVault 2 + macOS Keychain replaces manual SSH LUKS2 reboot unlocks, and ongoing infrastructure cost drops to ~\$0.30/mo for Backblaze B2 (plus \$99/yr Apple Developer account in Phase 1B).

## Consequences

- **Positive:** 100% Harsha-owned hardware, zero third-party trust boundary, dramatically higher ASR/extraction accuracy on Day 1, no server bills, and zero migration from a temporary VM.
- **Negative:** Live remote streaming of >48h-old audio and local-LLM Q&A synthesis from the iPhone require the MacBook Air M2 to be awake on Tailscale (mitigated by the offline iPhone search mirror, 48h local audio cache, and optional future Mac mini migration).
