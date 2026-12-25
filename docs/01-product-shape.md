# 01 — Product Shape

## 1. Challenging the Core Premise

The initial prompt sketches an appealing vision: *"Harsha's iPhone records audio through the day. Later, that audio is transcribed and turned into structured, queryable memory he can ask questions about."*

Before designing pipelines, three hidden assumptions in that premise must be confronted directly:

| Assumption | Reality Check | Architectural Decision |
| :--- | :--- | :--- |
| **"All-day passive iPhone recording is the default mode."** | An iPhone in a jeans pocket records muffled fabric rustle, HVAC hum, and traffic. iOS shows a persistent orange microphone indicator, interrupts recording on every phone/WhatsApp/Zoom call or camera launch, and passive recording of bystanders creates severe social and legal consent hazards. | Make **Intentional Capture** (Quick Voice Notes + Explicit Sessions) first-class, and treat **Bounded Ambient Capture** as an opt-in mode gated by Phase 0 acoustic and battery validation ([ADR-001](./adr/ADR-001-capture-modes-over-blind-24x7.md)). |
| **"AI memory should feel like a smart assistant that just knows things."** | LLMs routinely misattribute speakers, conflate jokes or hypotheticals with commitments, and miss sarcasm. If an AI summary is presented as ground truth, Harsha will stop trusting the system after two bad hallucinations. | Design a **citation-first evidence interface**. Every answer distinguishes *Direct Quotes (audio-backed)*, *User-Confirmed Facts*, and *AI-Inferred Claims (provisional)*, with one-tap audio playback at the exact timestamp. |
| **"We need an end-to-end automated pipeline before it is useful."** | Even a flawless searchable transcript archive with instant audio jump-to-timestamp delivers massive utility immediately. Over-investing in complex knowledge graphs before capture and transcription work reliably is a classic failure mode. | Build in vertical slices: **Reliable Capture + Searchable Verbatim Transcripts** first; **Structured Memory + Grounded Q&A** second. |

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
- **Behavior:** Records continuously in crash-safe 5-minute Opus chunks until manually stopped or a safety cap is reached (default: 4 hours with gentle notification). Displays a persistent Lock Screen **Live Activity** showing elapsed time, pause/resume, bookmark ("Mark moment"), and a **"Forget last 5m"** redaction button.
- **Use case:** Consented 1:1s, design discussions, solo brainstorming walks, talks/seminars.

### Mode C: Bounded Ambient Buffer (Opt-In, Validated in Phase 0)
- **Trigger:** Explicit toggle ("Ambient Day Mode") with a scheduled active window (e.g., 09:00–19:00) and geofence/context exclusions (e.g., auto-pause at home or specified private locations).
- **Behavior:** Records into rolling 5-minute chunks. On-device lightweight VAD (Voice Activity Detection) scores each chunk immediately on close: chunks with <3 seconds of speech energy are discarded locally before sync. Harsha can tap **"Drop last 15 min"** or **"Drop last 1 hour"** at any time from the Lock Screen Live Activity.
- **Gate:** Only enabled for daily use if Phase 0 experiments prove acceptable pocket audio intelligibility (WER) and <18% incremental battery drain over an 8-hour day.

---

## 3. Core User Loops

Recollect is built around four simple, repeatable daily loops rather than a complex productivity suite:

```mermaid
flowchart LR
    C["1. Capture (iPhone)<br/>Voice Note / Session / Ambient"] --> S["2. Silent Sync<br/>Wi-Fi + Charging -> VM"]
    S --> P["3. Overnight Batch<br/>VAD -> ASR -> Provisional Memory"]
    P --> R["4. Review & Query<br/>Search, Ask, Verify Audio, Correct/Delete"]
    R -.->|"Corrections & Confirmations"| P
```

1. **Frictionless Capture (Daytime, Seconds):** Harsha captures a thought or starts a consented session without opening menus, typing titles, or managing files. Optional one-tap **"Bookmark"** drops a timestamp marker (`moment_pin`) while recording.
2. **Invisible Sync & Batch Processing (Evening / Overnight, Zero Effort):** When the iPhone is on Wi-Fi (and preferably charging), encrypted audio chunks upload silently over Tailscale to the Linux VM. Overnight, the VM runs VAD, transcription, indexing, and provisional memory extraction.
3. **Morning / Weekly Digest & Triage (2–5 Minutes):** Harsha opens a clean mobile/web view showing yesterday's timeline: bookmarked moments, extracted commitments/tasks, decisions, and open questions—all marked `provisional` until confirmed, edited, or dismissed with one tap.
4. **On-Demand Recall & Verification (Anytime):** Harsha asks natural-language questions (*"What did I decide about the Bengaluru apartment lease last month?"*, *"When did I last mention knee pain?"*, *"List all open commitments I made this week"*). The system returns a grounded answer with inline verbatim quotes and **tap-to-play audio buttons** starting 2 seconds before the cited timestamp.

---

## 4. UX Surfaces (Single-User Minimalism)

Because Harsha is the only user, the UI should be fast, keyboard- and thumb-friendly, and free of multi-user clutter:

| Surface | Technology Direction | Responsibilities |
| :--- | :--- | :--- |
| **iOS Companion App** | Native Swift / SwiftUI (sideloaded via personal Apple Developer account or TestFlight) | Capture (all 3 modes), Live Activity, Action Button App Intent, local rolling buffer, instant redaction, background upload queue, lightweight timeline/query/playback view |
| **Private Web App** | Lightweight web UI served by the Linux VM over Tailscale HTTPS | Full-text & conversational Q&A, synchronized transcript + audio scrubber, side-by-side transcript correction, provisional memory review queue, deletion & export controls |
| **CLI (Power-User / Ops)** | Local CLI on Linux VM (and later MacBook Air M2) | Search, re-index, trigger exports, inspect job queue, run hard deletes, verify backups |

---

## 5. Explicit Non-Goals (v1)

To keep the system buildable and trustworthy for one person, Recollect explicitly **will not** do the following in v1:

- **No live / real-time transcription or live AI coaching during conversations.** Batch processing unlocks better accuracy, lower battery use, and simpler engineering.
- **No covert call recording.** iOS blocks app-level capture of cellular/VoIP remote audio; Recollect will not use hacky workarounds or speakerphone tricks to bypass OS boundaries.
- **No third-party wearable hardware dependency** (e.g., custom BLE pendant). The iPhone 16 Pro Max (plus AirPods/wired mic when already worn) is the sole capture hardware in v1, though the ingest API is device-agnostic so a dedicated mic/pendant could be added later.
- **No autonomous external actions.** Recollect never sends emails, creates calendar invites, or messages people automatically based on audio. It only proposes items for Harsha to confirm or export.
- **No multi-user accounts, sharing links, or social features.** Single-user isolation simplifies security and eliminates accidental data leaks.
- **No cloud-hosted SaaS dependencies for core storage or indexing.** Core data lives on Harsha's VM (and encrypted backups he controls).
