# 09 — Budgets & Capacity Planning

Every architectural decision in Recollect is grounded in the real hardware ceilings of Harsha's two-device setup: an **iPhone 16 Pro Max** and a **MacBook Air M2 (16 GB unified memory, fanless)**.

---

## 1. Usage Scenarios (Modeling Assumptions)

To bound storage, battery, bandwidth, unified RAM, and thermals honestly, we model two daily usage profiles:

| Parameter | Profile A: Intentional Mode (Default v1) | Profile B: Bounded Ambient Mode (Opt-In) |
| :--- | :--- | :--- |
| **Daily Recording Time** | 1.5 hrs/day (Voice Notes + 1–2 Sessions) | 8.0 hrs/day active ambient window |
| **Post-VAD Actual Speech** | ~1.0 hr/day (~9,000 words) | ~2.5 hrs/day (~22,500 words) |
| **Audio Format (Archive)** | Opus 24 kbps mono (~10.8 MB/hr) | Opus 24 kbps mono (~10.8 MB/hr) |
| **Uploaded Audio / Day** | ~16 MB/day (~21 MB if AAC 32 kbps) | ~27–55 MB/day (after local silence discard) |

---

## 2. Storage Budgets (1-Year & 3-Year Projections)

| Component | Profile A (1 Year) | Profile B (1 Year) | Profile B (3 Years) | Notes |
| :--- | :---: | :---: | :---: | :--- |
| **Tier 0 Raw Audio (`.ogg` 24 kbps)** | ~5.8 GB | ~18.0 GB *(~4.5 GB with 90-day ambient audio prune)* | ~54.0 GB *(~13.0 GB with 90-day prune)* | Keeping AAC 32 kbps without transcoding adds ~33% |
| **Tier 1 Transcripts + Edits (SQLite)** | ~0.15 GB | ~0.40 GB | ~1.20 GB | Includes word-level JSON timestamps |
| **FTS5 + `sqlite-vec` (384-d int8)** | ~0.08 GB | ~0.20 GB | ~0.60 GB | ~200 windows/day → ~73k windows/year |
| **Tier 2 Structured Memory** | ~0.03 GB | ~0.08 GB | ~0.25 GB | Claims, spans, entities, adjudications |
| **Cached Local MLX Models (One-Time)** | ~7.5 GB | ~7.5 GB | ~7.5 GB | `large-v3-turbo` 4-bit (~0.9 GB) + 8B 4-bit LLM (~5.0 GB) + VAD/E5/Diarization (~1.6 GB) |
| **Total MacBook Air M2 SSD Needed** | **~13.6 GB** | **~26.2 GB** *(~12.7 GB w/ prune)* | **~63.6 GB** *(~22.6 GB w/ prune)* | Fits comfortably even on a 256 GB MacBook Air SSD |
| **iPhone Rolling Audio Buffer** | <0.2 GB | <0.5 GB (48h cache; 10 GB hard cap) | <0.5 GB | Holds ~600+ hrs offline if traveling without Mac |
| **iPhone Offline Search Mirror** | ~0.12 GB | ~0.35 GB | ~1.05 GB | Transcripts (no `words_json`) + FTS5 + Tier 2 memory |

---

## 3. iPhone 16 Pro Max Battery Budget

The iPhone 16 Pro Max has a ~4,685 mAh (~18.1 Wh) battery. Continuous mic capture + lightweight audio encoding keeps the audio DSP and an efficiency core awake:

- **Profile A (1.5 hrs/day Intentional):** Estimated **2–4% total daily battery impact**. Negligible.
- **Profile B (8 hrs/day Ambient + local VAD on chunk close):** Estimated **10–18% total daily battery impact** (heavily sensitive to whether Bluetooth HFP/AirPods mic is active vs built-in mic, and whether the app avoids waking the screen or GPS).
- **Hard Guardrail:** Phase 0 experiment `P0-1` sets a pass/fail gate at **≤15% incremental battery drain over 8 hours** on built-in mic. If exceeded, Ambient Mode stays strictly opt-in for plugged-in/desk use.
- **Sync Battery Cost:** Uploading 16–55 MB over home Wi-Fi takes **5–20 seconds**; running during evening/overnight charging costs **0% daytime battery**.

---

## 4. MacBook Air M2 Compute, Unified RAM & Thermal Budget (16 GB, Fanless)

Unlike a dedicated server, Harsha uses his MacBook Air M2 for daily work (browser tabs, IDE, video calls). **Rule #1: Never co-load `mlx-whisper` and the 8B/14B extraction LLM simultaneously**, and unload MLX models immediately when a batch finishes so unified memory returns to macOS.

### 4.1 Unified RAM Budget (16.0 GB Total)

| Process / Component | Idle RAM | Peak RAM (Batch Stage) | Notes |
| :--- | :---: | :---: | :--- |
| **macOS + Harsha's Everyday Apps (Browser/IDE)** | ~6.0–8.0 GB | ~6.0–8.0 GB | Must remain responsive without heavy swap thrashing |
| **`recollect-server` (API + SQLite + FTS5 + `sqlite-vec`)** | ~0.20 GB | ~0.35 GB | SQLite page cache bounded (`PRAGMA cache_size = -64000` = 64 MB) |
| **Stage A: Silero VAD (ONNX/CoreML)** | 0 GB | ~0.15 GB | Unloaded immediately after VAD step |
| **Stage B: `mlx-whisper` `large-v3-turbo` (4-bit)** | 0 GB | ~1.8 GB *(~3.3 GB FP16)* | Unloaded before diarization/LLM step |
| **Stage C: Diarization + `multilingual-e5-small`** | 0 GB | ~1.2 GB | Unloaded after embedding/diarization step |
| **Stage D: Local 7B–8B 4-bit MLX LLM** | 0 GB | ~5.5 GB | Peak total ~12.0–14.0 GB (leaves headroom without swap); **14B 4-bit (~9.5 GB)** reserved for idle/overnight AC runs only |

### 4.2 Batch Processing Time Budget (Apple Silicon M2, AC Power)

Because M2 MLX is an order of magnitude faster than a 4 vCPU Linux VM, Recollect does **not** need a 6-hour overnight window—a full day's audio processes during a single 15-minute desk session or while plugged in overnight:

| Pipeline Stage | Profile A (1.0 hr speech) | Profile B (2.5 hrs speech) | Fanless Thermal Impact |
| :--- | :---: | :---: | :--- |
| **Silero VAD** | <1 min | ~2 min | Negligible |
| **`mlx-whisper` `large-v3-turbo` (4-bit)** | ~3–5 min | ~8–13 min | Warm chassis; no severe throttling on <15 min burst |
| **Diarization (Multi-Speaker Sessions)** | ~1–2 min | ~3–5 min | Low–moderate |
| **Embeddings (`multilingual-e5-small`)** | <5 sec | <10 sec | Negligible |
| **Local 7B–8B 4-bit MLX Extraction** | ~1.5–2.5 min | ~3–5 min | Moderate; unloaded immediately after |
| **Total Daily Batch Time** | **~6–10 min** | **~15–25 min** | **Paced in 5-min chunk intervals for multi-day backlogs** |

---

## 5. Query Latency Budget

| Query Type | Target p95 Latency | Mechanism |
| :--- | :---: | :--- |
| **Direct Hybrid Search (Mac FTS5 + `sqlite-vec`)** | **<100 ms** | Local SQLite + Apple Silicon SIMD vector scan |
| **Offline Direct Search (iPhone FTS5 Mirror)** | **<80 ms** | Local SQLite FTS5 on iPhone A18 Pro (works when Mac is asleep) |
| **Audio Playback Start (Timestamp Jump)** | **<50 ms** (Mac / 48h iPhone cache)<br/>**<250 ms** (iPhone → Mac over Tailscale) | Local file / HTTP `206 Partial Content` |
| **Grounded Q&A Synthesis (Local 7B–8B MLX on M2)** | **2–5 sec** (first token in <0.8 s) | Local `mlx-lm` on M2 unified memory |

---

## 6. Financial Cost Budget (Monthly & Annual)

Removing the rented/external Linux VM brings ongoing infrastructure costs close to zero:

| Line Item | Estimated Cost | Notes |
| :--- | :---: | :--- |
| **MacBook Air M2 (16 GB) + iPhone 16 Pro Max** | **\$0 / month** | Already owned by Harsha |
| **External Linux VM** | **\$0 / month** | **Removed** (zero third-party server dependency) |
| **Tailscale Personal Plan** | **\$0 / month** | Free tier supports up to 3 users & 100 devices |
| **Offsite Encrypted Backup (Backblaze B2, 50 GB)** | **~\$0.30 / month** | \$0.006/GB/month |
| **Apple Developer Account (iOS Signing / TestFlight)** | **~\$8.25 / month** (\$99/year) | Required to avoid 7-day sideload expiration on iPhone (deferred until Phase 1B) |
| **Optional Cloud LLM / ASR API (Default OFF)** | **\$0 / month** | Rarely needed given M2 `large-v3-turbo` + 8B/14B MLX |
| **Total Ongoing Cost (100% Harsha-Owned)** | **~\$8.55 / month** *(~\$0.30/mo during Phase 0)* | Predictable, zero server bills, zero SaaS lock-in |
