# 12 — Phased Implementation Roadmap & Validation Experiments

Recollect should be built **validation-first**, retiring the highest-risk hardware, acoustic, and MacBook Air M2 resource unknowns in Phase 0 before writing a full iOS app or LLM memory pipeline.

---

## Phase 0 — Validation Experiments (1–2 Weeks, Zero Production App)

Run four lightweight, time-boxed experiments directly on **Harsha's iPhone 16 Pro Max** and **MacBook Air M2 (16 GB)**—with zero external VMs or third-party servers. Every experiment has an explicit pass/fail gate.

| Exp | Hypothesis / Question | Test Protocol | Pass / Fail Gate | Architectural Consequence |
| :--- | :--- | :--- | :--- | :--- |
| **P0-1: iOS Background Battery & Interruption Test** | Can iPhone 16 Pro Max sustain 8 hours of background recording (5-min chunks) across calls, Camera, and AirPods without excessive drain or silent stalls? | Minimal prototype (or test harness) recording 8 hrs across a normal workday; log battery % delta, thermal state, and every `AVAudioSession` interruption/resume event. | **Pass:** ≤15% incremental battery drain over 8 hrs AND ≥95% automatic/alerted recovery after interruptions. | **If Fail:** Defer Mode C (Ambient Mode) indefinitely; focus 100% on Mode A (Quick Voice Notes) and Mode B (Explicit Sessions). |
| **P0-2: Real-World Acoustic Intelligibility (WER)** | Is audio captured from jeans pocket / desk / AirPods intelligible enough to produce trustworthy transcripts? | Record 5-minute samples in 4 conditions: (1) handheld Voice Note, (2) desk meeting 1m away, (3) shirt/jeans pocket while walking, (4) noisy café/traffic. Measure subjective WER and proper-noun accuracy. | **Pass:** Pocket/desk WER <20% for primary speaker; Voice Note WER <8%. | Calibrates which capture modes are viable and sets realistic expectations for Ambient Mode. |
| **P0-3: MacBook Air M2 MLX ASR & Thermal Benchmark** | How fast, accurate, and cool is `mlx-whisper` (`large-v3-turbo` 4-bit vs FP16) on Harsha's actual voice (Indian English, Bengaluru names, code-switching) after Silero VAD while everyday macOS apps are open? | Run 30 min of Harsha's real speech through Silero VAD + `mlx-whisper` on M2 (AC power, `Background` QoS, browser + IDE open). Measure wall-clock time, peak unified RAM, swap delta, chassis warmth, and WER with/without `initial_prompt` glossary. | **Pass:** 2 hrs of speech completes in <15 min; peak unified RAM <4 GB for ASR; zero noticeable UI stutter; WER acceptable on personal vocabulary. | Locks the v1 M2 ASR quantization (4-bit vs FP16) and confirms custom vocabulary fixes proper-noun errors. |
| **P0-4: MacBook Air M2 Local 7B–8B / 14B Extraction & Citation Fidelity** | Can a local 7B–8B (or 14B) 4-bit MLX LLM extract commitments/decisions with ≥95% valid verbatim `evidence_spans` without causing swap pressure on 16 GB unified RAM? | Feed 5 real daily transcripts into the candidate prompt + JSON schema validator via `mlx-lm`. Measure latency, peak unified RAM alongside desktop apps, valid-quote rate, and false-positive commitment rate. | **Pass:** ≥95% of extracted items match verbatim transcript spans; <10% junk/hallucinated commitments; 7B–8B fits comfortably alongside daily apps. | Locks the default Tier 2 extraction model (7B–8B daytime AC vs 14B idle/overnight). |

---

## Phase 1 — Vertical Slice: Mac Hub, Private Sync & Searchable Transcripts (Weeks 3–6)

**Goal:** Deliver immediate daily utility on Harsha's own iPhone + MacBook Air M2 with Tier 0 (audio) + Tier 1 (verbatim transcripts) + hybrid search + deletion + export—**before** building complex AI memory.

- **1A — MacBook Air M2 Core Hub:**
  - Verify FileVault 2, create `~/Library/Application Support/Recollect/` (`0700`), exclude from Time Machine (`tmutil addexclusion`), and configure Tailscale HTTPS (`tailscale serve`).
  - Deploy `launchd` user agents (`recollect-server` + AC-power-gated `recollect-worker` with scoped `caffeinate`), SQLite schema (Tier 0 + Tier 1 + FTS5 + `sqlite-vec` + `jobs` + `sync_changelog` + `deletion_tombstones`).
  - Build ingest API (`PUT /v1/chunks/{chunk_id}`), sequential MLX batch worker (Silero VAD → `mlx-whisper` `large-v3-turbo` → owner voiceprint → `multilingual-e5-small`), and HTTP range audio streaming.
  - Implement cascading hard delete (`PRAGMA secure_delete = ON`), scheduled `restic` offsite encrypted backups (Keychain passphrase), and `recollect export`.
- **1B — Capture Client:**
  - Start with an iOS Shortcut / Voice Memos uploader in Week 3 to dogfood the MacBook Air M2 hub immediately.
  - Enroll in the Apple Developer Program (\$99/yr) and build native Swift/SwiftUI iOS app (TestFlight) supporting **Mode A (Action Button Quick Voice Note)**, **Mode B (Explicit Session with Consent Toggle + Live Activity + Bookmarks)**, crash-safe 5-min chunks, and opportunistic store-and-forward sync over Tailscale.
- **1C — Minimal Private Web UI (Served Locally on Mac + Tailscale):**
  - Chronological day timeline, hybrid search (FTS5 + `sqlite-vec`), synchronized transcript + tap-to-play audio scrubber, inline Tier 1 transcript correction (`transcript_edits`), custom vocabulary editor, and hard-delete button.

**Phase 1 Exit Criteria:** Harsha uses Recollect daily for 2 consecutive weeks; zero lost recordings across Mac sleep/wake cycles; search finds any spoken moment in <100 ms; full export + `restic` restore tested end-to-end.

---

## Phase 2 — Provisional Structured Memory, Grounded Q&A, Diarization & Offline iPhone Mirror (Weeks 7–10)

**Goal:** Add Tier 2 structured memory, fast local MLX Q&A, multi-speaker diarization, and offline mobile search without compromising truth or trust.

- Implement Tier 2 schema (`extraction_runs`, `memory_items`, `memory_evidence_spans`, `memory_adjudications`, `entities`) with programmatic verbatim-quote verification before commit.
- Add local 7B–8B (or idle 14B) MLX extraction stage and multi-speaker M2 diarization (`Speaker A`/`B` anonymous clusters) to `recollect-worker` (running strictly sequentially after ASR finishes).
- Build **Morning/Evening Triage View** (1-tap Confirm / Edit / Retract / Complete) and **Grounded Q&A UI** enforcing the 3-label epistemic contract (Verified vs Inferred vs Conflicting) with inline `[timestamp]` audio jump buttons.
- Implement `GET /v1/sync/delta` and the **iPhone offline read-only search mirror** (FTS5 + Tier 2 memory) so Harsha can search his archive on iPhone even when the MacBook Air is asleep.
- Implement safe re-extraction (`recollect re-extract`) that preserves all `user_confirmed`, `user_edited`, and `retracted` adjudications.

**Phase 2 Exit Criteria:** Harsha reviews digests in <3 minutes/day; 100% of Q&A citations resolve to verified audio timestamps; offline iPhone search works cleanly with Mac closed; re-extraction preserves all manual corrections.

---

## Phase 3 — Optional Bounded Ambient Mode & Polish (Gated by P0-1 & P0-2)

**Goal:** Only if Phase 0 validated acceptable battery and acoustic quality, enable Mode C for daily use.

- Add on-device CoreML/WebRTC VAD silence discard on chunk close.
- Add geofenced quiet zones, scheduled active hours, and Lock Screen **"Forget last 5m / 15m"** instant redaction synced to Mac hard-delete.
- Enable 90-day automatic pruning of unbookmarked Ambient Tier 0 audio while retaining Tier 1 transcripts and pinned/confirmed clips.

---

## Phase 4 — Optional Always-On Home Mac Migration (Only If Needed)

**Goal:** Eliminate laptop sleep windows entirely if Harsha ever wants 24/7 remote audio streaming and always-on LLM Q&A while traveling.

- Copy `~/Library/Application Support/Recollect/` and the two `launchd` agents onto a dedicated **Harsha-owned Apple Silicon Mac mini** at home.
- Point the iOS app's Tailscale endpoint to `https://harsha-macmini.<tailnet>.ts.net`. Zero schema, sync protocol, or UI rewrite required.
