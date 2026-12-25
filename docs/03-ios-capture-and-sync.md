# 03 — iOS Capture & Sync Design

Capturing reliable audio on an iPhone 16 Pro Max without wrecking battery life, losing data on OS interruptions, or fighting iOS background execution limits is the single trickiest engineering area in Recollect.

---

## 1. iOS Audio Session & Background Execution

### 1.1 `AVAudioSession` Configuration
- **Background Mode:** Declare `UIBackgroundModes: ["audio"]` in `Info.plist`. iOS permits indefinite background audio recording *only* while an active audio capture session is running, and always displays the system orange microphone indicator.
- **Category & Mode:**
  - Category: `.record` (preferred for Voice Notes and Ambient Mode so it does not duck or fight system media playback unnecessarily) or `.playAndRecord` with `.mixWithOthers` + `.allowBluetooth` (when Harsha wants to listen to music/podcasts or use AirPods while recording).
  - Mode: `.spokenAudio` or `.measurement` (test both in Phase 0; `.measurement` disables Apple's aggressive AGC/noise suppression which can sometimes pump or clip pocket speech, while `.spokenAudio` optimizes for voice intelligibility).
- **Audio Hardware & Format:**
  - Capture from `AVAudioEngine` input tap (single channel mono, 16 kHz sample rate—Whisper's native sample rate).
  - Encode incrementally to **Opus in an Ogg container (`.ogg`)** at **24 kbps VBR** (wideband speech, ~10.8 MB/hour). *Fallback if Ogg/Opus packaging adds friction in Phase 0:* AAC-LC `.m4a` at 32 kbps mono (~14.4 MB/hour), natively supported by `AVAudioFile` with zero third-party C libraries.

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
- **Overlap:** **2.0 seconds of audio overlap** between consecutive chunks in the same session (implemented via a tiny 2-second ring buffer in RAM) so words spoken across a 5-minute boundary are never clipped mid-syllable during ASR. The server deduplicates overlap timestamps during transcript stitching.
- **Metadata Sidecar:** Each chunk writes an atomic SQLite row in the local iOS buffer DB containing:
  - `chunk_id` (UUIDv7), `session_id` (UUIDv7), `seq_num`
  - `started_at_utc`, `ended_at_utc`, `timezone_offset`, `monotonic_clock_ms`
  - `capture_mode` (`voice_note` | `session` | `ambient`), `consent_tag` (`solo` | `consented_group` | `ambient_untagged`)
  - `audio_route`, `codec`, `sample_rate`, `duration_ms`, `sha256`
  - `moment_pins`: array of relative millisecond offsets where Harsha tapped "Bookmark".

### 2.2 On-Device VAD Pre-Filter (Ambient Mode)
Uploading 8 hours of pocket silence wastes battery, bandwidth, and VM CPU.
- **Mechanism:** When an Ambient Mode chunk closes, a lightweight on-device VAD pass (Silero VAD CoreML or WebRTC VAD, taking <200 ms on A18 Pro for a 5-minute chunk) computes `speech_ratio` and `speech_seconds`.
- **Policy:**
  - If `capture_mode == "ambient"` AND `speech_seconds < 3.0` AND `moment_pins` is empty → **delete audio file locally immediately**, retaining only a lightweight timeline gap log (`discarded_silence`).
  - Voice Notes and Explicit Sessions **bypass** local silence discard so Harsha's intentional recordings are never silently dropped.

### 2.3 Instant Local Redaction ("Forget Last N Minutes")
- Accessible from the Lock Screen **Live Activity** and Action Button menu: **"Drop last 5m"**, **"Drop last 15m"**, or **"Cancel current note"**.
- Immediately truncates/deletes the active chunk and any un-synced chunks overlapping the redaction window, and queues a `DELETE /v1/chunks/range` command for any chunks in that window that already synced to the VM.

---

## 3. Store-and-Forward Sync Protocol

Live streaming is unnecessary and brittle. Recollect uses an **idempotent, resumable, background HTTP upload queue** over Tailscale.

### 3.1 Sync Triggers & Power Discipline
- **Default Policy (Session & Ambient):** Upload only on **Wi-Fi** (`allowsCellularAccess = false`) and preferably while **charging** (`BGProcessingTask` with `requiresExternalPower = true`), using `URLSessionConfiguration.background` so uploads complete even when the app is suspended.
- **Fast Path (Quick Voice Notes):** Optional toggle allowing small Voice Notes (<5 MB) to upload immediately over Wi-Fi (or cellular if Harsha wants instant web access) without waiting for overnight charging.
- **Local Storage Cap:** Configurable ceiling (default **10 GB** on iPhone 16 Pro Max). Once a chunk receives `201 Created` + matching `sha256` receipt from the Linux VM, it is marked `synced` and eligible for local LRU eviction after 48 hours (keeping the most recent 48 hours locally for offline instant playback).

### 3.2 Upload Protocol Contract
1. **Chunk Upload (`PUT /v1/chunks/{chunk_id}`):**
   - Headers: `Authorization: Bearer <device_token>`, `X-Content-SHA256: <hex>`, `Content-Type: audio/ogg` (or `audio/mp4`), `X-Chunk-Metadata: <base64-json>` (or multipart with JSON metadata + binary audio).
   - **Idempotency:** If `chunk_id` already exists on the VM with the same `sha256`, the server returns `200 OK` (already stored). If `chunk_id` exists with a *different* hash, returns `409 Conflict`.
   - **Resumability:** For larger chunks or spotty Wi-Fi, support HTTP `Content-Range` / Tus-style offset resume—though at ~0.9 MB per 5-minute Opus chunk, single-request atomic PUT with retry is fast and simple (0.9 MB takes <0.5 seconds on home Wi-Fi).
2. **Session Finalization (`POST /v1/sessions/{session_id}/complete`):**
   - Signals that all chunks for a session have been uploaded, allowing the VM to stitch transcripts across chunk boundaries and schedule session-level memory extraction.
3. **Sync Reconciliation (`GET /v1/sync/status?since=<cursor>`):**
   - Pulls updated transcript statuses, newly generated daily digests, and deletion confirmations back to the iOS client.

---

## 4. iOS Distribution & Maintenance Reality Check

A subtle operational risk for personal iOS apps is code signing:
- **Free Apple ID:** Sideloaded apps expire every **7 days** (unusable for a daily-driver tool).
- **Paid Apple Developer Program (\$99/year):** Allows 1-year provisioning profiles and **TestFlight** internal testing (90-day builds, auto-updated from Xcode/CI).
- **Recommendation:** Budget the \$99/year Apple Developer account from Day 1, or validate Phase 0 using Apple's built-in **Voice Memos + Shortcuts + Tailscale upload script** before building the native Swift app (see [12-roadmap-and-experiments.md](./12-roadmap-and-experiments.md)).
