# 03 — iOS Capture & Sync Design

Capturing reliable audio on an iPhone 16 Pro Max without wrecking battery life, losing data on OS interruptions, or fighting iOS background execution limits—while syncing cleanly to a MacBook Air M2 that is not always awake—is the central client engineering challenge in Recollect.

---

## 1. iOS Audio Session & Background Execution

### 1.1 `AVAudioSession` Configuration
- **Background Mode:** Declare `UIBackgroundModes: ["audio"]` in `Info.plist`. iOS permits indefinite background audio recording *only* while an active audio capture session is running, and always displays the system orange microphone indicator.
- **Category & Mode:**
  - Category: `.record` (preferred for Voice Notes and Ambient Mode so it does not duck or fight system media playback unnecessarily) or `.playAndRecord` with `.mixWithOthers` + `.allowBluetooth` (when Harsha wants to listen to music/podcasts or use AirPods while recording).
  - Mode: `.spokenAudio` or `.measurement` (test both in Phase 0; `.measurement` disables Apple's aggressive AGC/noise suppression which can sometimes pump or clip pocket speech, while `.spokenAudio` optimizes for voice intelligibility).
- **Audio Hardware & Format:**
  - Capture from `AVAudioEngine` input tap (single channel mono, 16 kHz sample rate—Whisper's native sample rate).
  - Encode incrementally to **AAC-LC `.m4a` at 32 kbps mono** (~14.4 MB/hour, natively supported by `AVAudioFile` with zero third-party C libraries; transcoded to Opus 24 kbps `.ogg` on the Mac during ingest if desired) or **Opus in Ogg (`.ogg`) at 24 kbps VBR** (~10.8 MB/hour) once native Swift packaging is validated.

### 1.2 Handling iOS Interruptions Gracefully
iOS will inevitably interrupt the recording session throughout the day. Recollect treats interruptions as normal lifecycle events, never fatal errors:

| Interruption Event | iOS Behavior | Recollect Handling |
| :--- | :--- | :--- |
| **Cellular / FaceTime / WhatsApp Call** | Fires `AVAudioSession.interruptionNotification` (`.began`). App mic is suspended; remote call audio is inaccessible. | Immediately flush and seal the active audio chunk with `end_reason = "os_interruption_call"`. Record a metadata gap marker. On `.ended` (if `.shouldResume` and mode is Session/Ambient), attempt clean restart of a *new* chunk; if restart fails, post a silent local notification or update Live Activity to "Paused (tap to resume)". |
| **Camera Video / Siri / Dictation** | Temporarily claims microphone. | Seal current chunk (`end_reason = "os_interruption_media"`). Auto-resume new chunk when `.ended` fires. |
| **Bluetooth / AirPods Connect or Disconnect** | Fires `AVAudioSession.routeChangeNotification`. | Log `audio_route` change (`built_in_mic`, `airpods_hfp`, `wired_mic`), seal current chunk cleanly to avoid sample-rate glitches, and open a new chunk on the new route. |
| **App Crash / Jetsam (Memory Kill)** | Process terminates immediately. | Because audio is written in **rolling 5-minute chunks** with periodic container flush every 10 seconds, worst-case loss is ≤10 seconds—never an entire session. On next launch, recovery scanner finalizes any `.partial` chunk and queues it. |

---

## 2. Crash-Safe Rolling Chunking & Local VAD

### 2.1 Chunking Strategy
- **Chunk Duration:** Fixed maximum of **300 seconds (5 minutes)** for Session and Ambient modes; single chunk for Voice Notes <5 minutes.
- **Overlap:** **2.0 seconds of audio overlap** between consecutive chunks in the same session (implemented via a tiny 2-second ring buffer in RAM) so words spoken across a 5-minute boundary are never clipped mid-syllable during ASR. The Mac hub deduplicates overlap timestamps during transcript stitching.
- **Metadata Sidecar:** Each chunk writes an atomic SQLite row in the local iOS buffer DB containing:
  - `chunk_id` (UUIDv7), `session_id` (UUIDv7), `seq_num`
  - `started_at_utc`, `ended_at_utc`, `timezone_offset`, `monotonic_clock_ms`
  - `capture_mode` (`voice_note` | `session` | `ambient`), `consent_tag` (`solo` | `consented_group` | `ambient_untagged`)
  - `audio_route`, `codec`, `sample_rate`, `duration_ms`, `sha256`
  - `moment_pins`: array of relative millisecond offsets where Harsha tapped "Bookmark".

### 2.2 On-Device VAD Pre-Filter (Ambient Mode)
Uploading 8 hours of pocket silence wastes battery, bandwidth, and storage.
- **Mechanism:** When an Ambient Mode chunk closes, a lightweight on-device VAD pass (Silero VAD CoreML or WebRTC VAD, taking <200 ms on A18 Pro for a 5-minute chunk) computes `speech_ratio` and `speech_seconds`.
- **Policy:**
  - If `capture_mode == "ambient"` AND `speech_seconds < 3.0` AND `moment_pins` is empty → **delete audio file locally immediately**, retaining only a lightweight timeline gap log (`discarded_silence`).
  - Voice Notes and Explicit Sessions **bypass** local silence discard so Harsha's intentional recordings are never silently dropped.

### 2.3 Instant Local Redaction ("Forget Last N Minutes")
- Accessible from the Lock Screen **Live Activity** and Action Button menu: **"Drop last 5m"**, **"Drop last 15m"**, or **"Cancel current note"**.
- Immediately truncates/deletes the active chunk and any un-synced chunks overlapping the redaction window, and queues a durable `DELETE /v1/chunks/range` command for any chunks in that window that already synced to the Mac (delivered automatically on the next Mac connection if the Mac is currently asleep).

---

## 3. Store-and-Forward Sync to an Intermittently Awake Mac

Live streaming is unnecessary and brittle—especially when the canonical hub is a MacBook Air M2 that sleeps when closed. Recollect uses an **idempotent, opportunistic, resumable HTTP sync queue** over Tailscale (which automatically routes directly over home LAN when both devices share Wi-Fi, with zero extra configuration).

### 3.1 Sync Triggers & Asymmetric Availability
- **Opportunistic Reachability Check:** Before attempting bulk upload, the iOS sync agent sends a tiny lightweight probe (`GET /v1/health`, 2-second timeout) to `https://harsha-mba.<tailnet>.ts.net`. If the Mac is asleep or unreachable, the agent backs off cleanly with zero battery waste.
- **Sync Triggers:**
  1. **Foreground / App Open:** Immediate lightweight reachability probe + background flush of pending chunks and mirror pull whenever Harsha opens Recollect while his Mac is awake.
  2. **Background Wi-Fi + Charging (`BGProcessingTask` with `requiresExternalPower = true`):** Uses `URLSessionConfiguration.background` to flush queued chunks and pull the latest search mirror automatically while charging at home or desk.
  3. **Fast Path (Quick Voice Notes):** Small Voice Notes (<5 MB) attempt immediate upload over Wi-Fi (or Tailscale over cellular if enabled) as soon as recording stops, succeeding immediately if the Mac is awake and quietly queuing if it is asleep.
  4. **Manual "Sync Now" Button:** One tap in the iOS app (or triggered from the Mac menu bar/CLI status view) to immediately flush chunks when Harsha opens his laptop.
- **Local Storage Cap:** Configurable ceiling (default **10 GB** on iPhone 16 Pro Max = ~600+ hours of Opus / ~450+ hours of AAC). Once a chunk receives `201 Created` + matching `sha256` receipt from the Mac, it is marked `synced` and eligible for local LRU eviction after 48 hours (keeping the most recent 48 hours locally for offline instant playback).

### 3.2 Upload & Downstream Mirror Protocol Contract
1. **Chunk Upload (`PUT /v1/chunks/{chunk_id}`):**
   - Headers: `Authorization: Bearer <device_token>`, `X-Content-SHA256: <hex>`, `Content-Type: audio/mp4` (or `audio/ogg`), `X-Chunk-Metadata: <base64-json>`.
   - **Idempotency:** If `chunk_id` already exists on the Mac with the same `sha256`, the server returns `200 OK` (already stored). If `chunk_id` exists with a *different* hash, returns `409 Conflict`.
   - **Resumability:** At ~0.9–1.2 MB per 5-minute chunk, single-request atomic PUT with retry completes in <0.3 seconds on home Wi-Fi; optional HTTP `Content-Range` resume handles spotty remote Tailscale links.
2. **Session Finalization (`POST /v1/sessions/{session_id}/complete`):**
   - Signals that all chunks for a session have been uploaded, allowing the Mac to stitch transcripts across chunk boundaries and schedule session-level memory extraction.
3. **Sync Reconciliation & Offline Mirror Pull (`GET /v1/sync/delta?since=<cursor>`):**
   - Pulls updated transcript segments, user edits, confirmed/provisional Tier 2 memory items, daily digests, and deletion tombstones into the iPhone's **offline read-only SQLite search mirror** (and triggers local deletion of any tombstoned audio chunks).
   - Because text + FTS5 metadata is tiny (~1–2 MB/day), pulling a full week of processed transcripts takes <1 second.

---

## 4. iOS Distribution & Maintenance Reality Check

A subtle operational risk for personal iOS apps is code signing:
- **Free Apple ID:** Sideloaded apps expire every **7 days** (unusable for a daily-driver tool).
- **Paid Apple Developer Program (\$99/year):** Allows 1-year provisioning profiles and **TestFlight** internal testing (90-day builds, auto-updated from Xcode on Harsha's MacBook Air M2).
- **Recommendation:** Validate Phase 0 using Apple's built-in **Voice Memos + iOS Shortcuts + Tailscale HTTP upload** directly to Harsha's MacBook Air M2 (zero Apple Developer fee upfront), then enroll in the \$99/year Apple Developer Program at Phase 1B once the daily loop is proven (see [12-roadmap-and-experiments.md](./12-roadmap-and-experiments.md)).
