# 12 — Phased Implementation Roadmap & Validation Experiments

Recollect should be built **validation-first**, retiring the highest-risk hardware and accuracy unknowns in Phase 0 before writing a full iOS app or LLM memory pipeline.

---

## Phase 0 — Validation Experiments (1–2 Weeks, Zero Production App)

Run four lightweight, time-boxed experiments on Harsha's actual iPhone 16 Pro Max and 4 vCPU / 8 GB RAM Linux VM. Every experiment has an explicit pass/fail gate.

| Exp | Hypothesis / Question | Test Protocol | Pass / Fail Gate | Architectural Consequence |
| :--- | :--- | :--- | :--- | :--- |
| **P0-1: iOS Background Battery & Interruption Test** | Can iPhone 16 Pro Max sustain 8 hours of background recording (5-min chunks) across calls, Camera, and AirPods without excessive drain or silent stalls? | Minimal prototype (or test harness) recording 8 hrs across a normal workday; log battery % delta, thermal state, and every `AVAudioSession` interruption/resume event. | **Pass:** ≤15% incremental battery drain over 8 hrs AND ≥95% automatic/alerted recovery after interruptions. | **If Fail:** Defer Mode C (Ambient Mode) indefinitely; focus 100% on Mode A (Quick Voice Notes) and Mode B (Explicit Sessions). |
| **P0-2: Real-World Acoustic Intelligibility (WER)** | Is audio captured from jeans pocket / desk / AirPods intelligible enough to produce trustworthy transcripts? | Record 5-minute samples in 4 conditions: (1) handheld Voice Note, (2) desk meeting 1m away, (3) shirt/jeans pocket while walking, (4) noisy café/traffic. Measure subjective WER and proper-noun accuracy. | **Pass:** Pocket/desk WER <20% for primary speaker; Voice Note WER <8%. | Calibrates which capture modes are viable and sets realistic expectations for Ambient Mode. |
| **P0-3: Linux VM ASR Benchmark (4 vCPU, 8 GB RAM)** | How fast and accurate is `faster-whisper` (`small` vs `medium` vs `large-v3-turbo`, INT8) on Harsha's actual voice (including Indian English, Bengaluru names, and code-switching) after Silero VAD? | Run 30 min of Harsha's real speech through Silero VAD + `faster-whisper` (3 threads, `Nice=15`). Measure wall-clock time, peak RSS RAM, and WER with/without `initial_prompt` glossary. | **Pass:** Peak RAM <4.5 GB; 2 hrs of speech completes in <3 hrs overnight; WER acceptable on personal vocabulary. | Locks the v1 VM ASR model (`small` vs `medium`) and verifies whether custom vocabulary fixes proper-noun errors. |
| **P0-4: Local 3B Extraction & Citation Fidelity** | Can a local 3B quantized LLM (`llama.cpp` Q4_K_M on VM) extract commitments/decisions with ≥90% valid verbatim `evidence_spans`? | Feed 5 real daily transcripts into the candidate prompt + JSON schema validator. Measure latency, peak RAM, valid-quote rate, and false-positive commitment rate. | **Pass:** Peak RAM <4.5 GB; ≥90% of extracted items match verbatim transcript spans; <15% junk/hallucinated commitments. | If weak on 3B, keep Tier 2 extraction minimal (summaries + explicit commitments only) until M2 arrives or opt-in cloud is enabled. |

---

## Phase 1 — Vertical Slice: Capture, Sync & Searchable Transcripts (Weeks 3–6)

**Goal:** Deliver immediate daily utility with Tier 0 (audio) + Tier 1 (verbatim transcripts) + hybrid search + deletion + export—**before** building complex AI memory.

- **1A — Linux VM Core Hub:**
  - Provision LUKS2 volume, Tailscale HTTPS (`tailscale serve`), `systemd` units, and SQLite schema (Tier 0 + Tier 1 + FTS5 + `sqlite-vec` + `jobs` + `deletion_tombstones`).
  - Build ingest API (`PUT /v1/chunks/{chunk_id}`), sequential batch worker (Silero VAD → `faster-whisper` INT8 → `multilingual-e5-small`), and HTTP range audio streaming.
  - Implement cascading hard delete (`PRAGMA secure_delete = ON`), `restic` nightly encrypted backups, and `recollect export`.
- **1B — Capture Client:**
  - Start with an iOS Shortcut / Voice Memos uploader in Week 3 to dogfood the VM immediately.
  - Build native Swift/SwiftUI iOS app (TestFlight via Apple Developer account) supporting **Mode A (Action Button Quick Voice Note)**, **Mode B (Explicit Session with Consent Toggle + Live Activity + Bookmarks)**, crash-safe 5-min chunks, and background Wi-Fi/charging sync.
- **1C — Minimal Private Web UI:**
  - Chronological day timeline, hybrid search (FTS5 + `sqlite-vec`), synchronized transcript + tap-to-play audio scrubber, inline Tier 1 transcript correction (`transcript_edits`), custom vocabulary editor, and hard-delete button.

**Phase 1 Exit Criteria:** Harsha uses Recollect daily for 2 consecutive weeks; zero lost recordings; search finds any spoken moment in <150 ms; full export + restore tested end-to-end.

---

## Phase 2 — Provisional Structured Memory & Grounded Q&A (Weeks 7–10)

**Goal:** Add Tier 2 structured memory and natural-language Q&A without compromising truth or trust.

- Implement Tier 2 schema (`extraction_runs`, `memory_items`, `memory_evidence_spans`, `memory_adjudications`, `entities`) with programmatic verbatim-quote verification before commit.
- Add overnight extraction stage to `recollect-worker` (running strictly after ASR finishes) producing `commitment`, `decision`, `fact_claim`, `open_question`, and `episode_summary` records—all initialized to `extracted_unverified`.
- Build **Morning Triage View** (1-tap Confirm / Edit / Retract / Complete) and **Grounded Q&A UI** enforcing the 3-label epistemic contract (Verified vs Inferred vs Conflicting) with inline `[timestamp]` audio jump buttons.
- Implement safe re-extraction (`recollect re-extract`) that preserves all `user_confirmed`, `user_edited`, and `retracted` adjudications.

**Phase 2 Exit Criteria:** Harsha reviews morning digests in <3 minutes/day; 100% of Q&A citations resolve to verified audio timestamps; re-extraction preserves all manual corrections.

---

## Phase 3 — MacBook Air M2 Worker & High-Accuracy Upgrades (When M2 Becomes Available)

**Goal:** Plug in Apple Silicon compute seamlessly without migrating storage or changing client apps.

- Expose authenticated **Worker Lease API** on `recollect-server` over Tailscale.
- Deploy lightweight M2 worker daemon (runs only on AC power / idle) executing:
  - `mlx-whisper` `large-v3-turbo` upgrade passes on Voice Notes, Sessions, and bookmarked chunks (creating new `transcript_runs` while remapping `transcript_edits`).
  - Full multi-speaker session diarization (`Speaker A`/`B` anonymous clusters + owner voiceprint matching).
  - Higher-accuracy 8B/14B local MLX LLM for Tier 2 extraction and fast (<3s) Q&A synthesis.

---

## Phase 4 — Optional Bounded Ambient Mode & Polish (Gated by P0-1 & P0-2)

**Goal:** Only if Phase 0 validated acceptable battery and acoustic quality, enable Mode C for daily use.

- Add on-device CoreML/WebRTC VAD silence discard on chunk close.
- Add geofenced quiet zones, scheduled active hours, and Lock Screen **"Forget last 5m / 15m"** instant redaction synced to VM hard-delete.
- Enable 90-day automatic pruning of unbookmarked Ambient Tier 0 audio while retaining Tier 1 transcripts and pinned/confirmed clips.
