# 01 — Product Shape

## 1. Challenging the Core Premise

The initial prompt sketches an appealing vision: *"Harsha's iPhone records audio through the day. Later, that audio is transcribed and turned into structured, queryable memory he can ask questions about."*

Before designing pipelines, three hidden assumptions in that premise must be confronted directly:

| Assumption | Reality Check | Architectural Decision |
| :--- | :--- | :--- |
| **"All-day passive iPhone recording is the default mode."** | An iPhone in a jeans pocket records muffled fabric rustle, HVAC hum, and traffic. iOS shows a persistent orange microphone indicator, interrupts recording on every phone/WhatsApp/Zoom call or camera launch, and passive recording of bystanders creates severe social and legal consent hazards. | Make **Intentional Capture** (Quick Voice Notes + Explicit Sessions) first-class, and treat **Bounded Ambient Capture** as an opt-in mode gated by Phase 0 acoustic and battery validation ([ADR-001](./adr/ADR-001-capture-modes-over-blind-24x7.md)). |
| **"AI memory should feel like a smart assistant that just knows things."** | LLMs routinely misattribute speakers, conflate jokes or hypotheticals with commitments, and miss sarcasm. If an AI summary is presented as ground truth, Harsha will stop trusting the system after two bad hallucinations. | Design a **citation-first evidence interface**. Every answer distinguishes *Direct Quotes (audio-backed)*, *User-Confirmed Facts*, and *AI-Inferred Claims (provisional)*, with one-tap audio playback at the exact timestamp. |
| **"You need an always-on cloud server before a personal memory system is useful."** | Running an always-on remote server adds monthly bills, security maintenance, or third-party trust risk—and live transcription isn't needed anyway. A MacBook Air M2 (16 GB) paired with store-and-forward iPhone sync and a compact offline mobile search index delivers far better local AI accuracy with 100% single-owner control. | Make Harsha's **MacBook Air M2** the canonical hub and MLX worker from Day 1, and build in vertical slices: **Reliable Capture + Searchable Verbatim Transcripts** first; **Structured Memory + Grounded Q&A** second. |

---

## 2. Capture Modes

Recollect supports three distinct capture modes on the iPhone 16 Pro Max, sharing one unified chunking and sync engine:

### Mode A: Quick Voice Note (Primary Daily Driver)
- **Trigger:** iPhone 16 Pro Max Action Button, Lock Screen widget, or Control Center tile.
- **Behavior:** Starts recording in <300 ms with subtle haptic confirmation. Press again (or auto-stop after configurable silence timeout, e.g., 10 s) to finish.
- **Use case:** Post-meeting recaps ("Just spoke with Rohan—we're pushing the API migration to Tuesday"), fleeting ideas, personal reflections, book notes, errands.
- **Why it matters:** Near-zero consent risk (Harsha's own voice), crystal-clear audio, highest information density per minute of compute.

### Mode B: Explicit Session Recording (Meetings, Walks, Lectures, Brainstorms)
- **Trigger:** Explicit "Start Session" button in-app or via Live Activity / Shortcut, with optional quick tag (`work`, `personal`, `walk`, `meeting`) and a **consent confirmation toggle** (`solo` vs `with_others_consented`).
- **Behavior:** Records continuously in crash-safe 5-minute Opus/AAC chunks until manually stopped or a safety cap is reached (default: 4 hours with gentle notification). Displays a persistent Lock Screen **Live Activity** showing elapsed time, pause/resume, bookmark ("Mark moment"), and a **"Forget last 5m"** redaction button.
- **Use case:** Consented 1:1s, design discussions, solo brainstorming walks, talks/seminars.

### Mode C: Bounded Ambient Buffer (Opt-In, Validated in Phase 0)
- **Trigger:** Explicit toggle ("Ambient Day Mode") with a scheduled active window (e.g., 09:00–19:00) and geofence/context exclusions (e.g., auto-pause at home or specified private locations).
- **Behavior:** Records into rolling 5-minute chunks. On-device lightweight VAD (Voice Activity Detection) scores each chunk immediately on close: chunks with <3 seconds of speech energy are discarded locally before sync. Harsha can tap **"Drop last 15 min"** or **"Drop last 1 hour"** at any time from the Lock Screen Live Activity.
- **Gate:** Only enabled for daily use if Phase 0 experiments prove acceptable pocket audio intelligibility (WER) and ≤15% incremental battery drain over an 8-hour day.

---

## 3. Core User Loops

Recollect is built around four simple, repeatable daily loops rather than a complex productivity suite:

```mermaid
flowchart LR
    C["1. Capture (iPhone)<br/>Voice Note / Session / Ambient"] --> S["2. Private Sync<br/>Wi-Fi / Tailscale -> Mac M2"]
    S --> P["3. Local MLX Batch (Mac)<br/>VAD -> large-v3-turbo -> Memory"]
    P --> R["4. Review & Query<br/>Mac Web UI or Offline iPhone Mirror"]
    R -.->|"Corrections & Confirmations"| P
```

1. **Frictionless Capture (Daytime, Seconds):** Harsha captures a thought or starts a consented session without opening menus, typing titles, or managing files. Optional one-tap **"Bookmark"** drops a timestamp marker (`moment_pin`) while recording.
2. **Opportunistic Private Sync & Fast MLX Batch Processing (Evening / Docked, Zero Effort):** Whenever Harsha's iPhone and MacBook Air M2 are both online (home Wi-Fi or Tailscale, ideally while charging/docked), encrypted audio chunks upload silently to the Mac. Apple Silicon MLX runs Silero VAD, `whisper-large-v3-turbo`, embeddings, and local 8B/14B structured extraction in **5–15 minutes** (instead of hours on a CPU VM), then pushes a compact updated search mirror back to the iPhone.
3. **Morning / Evening Triage (2–5 Minutes):** On the Mac Web UI (or iPhone), Harsha reviews the day's timeline: bookmarked moments, extracted commitments/tasks, decisions, and open questions—all marked `provisional` until confirmed, edited, or dismissed with one tap.
4. **On-Demand Recall & Verification (Anytime, Even When Mac Sleeps):** Harsha searches or asks questions (*"What did I decide about the Bengaluru apartment lease last month?"*, *"When did I last mention knee pain?"*, *"List all open commitments I made this week"*). Direct hybrid search works **locally on the iPhone even when the MacBook is asleep**; when the Mac is awake over Tailscale (or when using the Mac directly), full grounded LLM Q&A and instant **tap-to-play audio** (starting 2 seconds before the cited timestamp) work across the entire multi-year archive.

---

## 4. UX Surfaces (Single-User Minimalism)

Because Harsha is the only user, the UI should be fast, keyboard- and thumb-friendly, and free of multi-user clutter:

| Surface | Technology Direction | Responsibilities |
| :--- | :--- | :--- |
| **iOS Companion App** | Native Swift / SwiftUI (sideloaded via personal Apple Developer account / TestFlight) | Capture (all 3 modes), Live Activity, Action Button App Intent, local rolling buffer, instant redaction, background upload queue, **offline read-only search mirror** (FTS5 + Tier 2 memory), recent-48h local playback, and remote audio streaming when Mac is awake |
| **Private Web App** | Lightweight web UI served locally by Harsha's MacBook Air M2 (`localhost` + Tailscale HTTPS) | Full-text & conversational Q&A, synchronized transcript + audio scrubber, side-by-side transcript correction, provisional memory review queue, deletion & export controls |
| **CLI (Power-User / Ops)** | Local CLI on Harsha's MacBook Air M2 | Search, re-index, trigger manual sync/batch runs, run exports, inspect job queue, run hard deletes, verify `restic` backups |

---

## 5. Explicit Non-Goals (v1)

To keep the system buildable and trustworthy for one person, Recollect explicitly **will not** do the following in v1:

- **No live / real-time transcription or live AI coaching during conversations.** Batch processing on M2 unlocks `large-v3-turbo` accuracy, lower iPhone battery use, and simpler engineering.
- **No covert call recording.** iOS blocks app-level capture of cellular/VoIP remote audio; Recollect will not use hacky workarounds or speakerphone tricks to bypass OS boundaries.
- **No third-party wearable hardware dependency** (e.g., custom BLE pendant). The iPhone 16 Pro Max (plus AirPods/wired mic when already worn) is the sole capture hardware in v1, though the ingest API is device-agnostic so a dedicated mic/pendant could be added later.
- **No autonomous external actions.** Recollect never sends emails, creates calendar invites, or messages people automatically based on audio. It only proposes items for Harsha to confirm or export.
- **No multi-user accounts, sharing links, or third-party hosting.** Single-user, single-owner isolation on Harsha's own devices eliminates external trust boundaries and accidental data leaks.
- **No cloud-hosted SaaS dependencies for core storage or indexing.** Core data lives on Harsha's MacBook Air M2 (and client-side encrypted backups he controls).
