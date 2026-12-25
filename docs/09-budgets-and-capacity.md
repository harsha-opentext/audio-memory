# 09 — Budgets & Capacity Planning

Every architectural decision in Recollect is grounded in the real hardware ceilings of Harsha's setup: an **iPhone 16 Pro Max**, a **4 vCPU / 8 GB RAM CPU-only Linux VM**, and (later) a **MacBook Air M2 (16 GB RAM)**.

---

## 1. Usage Scenarios (Modeling Assumptions)

To bound storage, battery, bandwidth, and compute honestly, we model two daily usage profiles:

| Parameter | Profile A: Intentional Mode (Default v1) | Profile B: Bounded Ambient Mode (Opt-In) |
| :--- | :--- | :--- |
| **Daily Recording Time** | 1.5 hrs/day (Voice Notes + 1–2 Sessions) | 8.0 hrs/day active ambient window |
| **Post-VAD Actual Speech** | ~1.0 hr/day (~9,000 words) | ~2.5 hrs/day (~22,500 words) |
| **Audio Format** | Opus 24 kbps mono (~10.8 MB/hr) | Opus 24 kbps mono (~10.8 MB/hr) |
| **Uploaded Audio / Day** | ~16 MB/day | ~27–55 MB/day (after local silence discard) |

---

## 2. Storage Budgets (1-Year & 3-Year Projections)

| Component | Profile A (1 Year) | Profile B (1 Year) | Profile B (3 Years) | Notes |
| :--- | :---: | :---: | :---: | :--- |
| **Tier 0 Raw Audio (`.ogg` 24 kbps)** | ~5.8 GB | ~18.0 GB *(~4.5 GB with 90-day ambient audio prune)* | ~54.0 GB *(~13 GB with 90-day prune)* | 32 kbps AAC fallback adds ~33% |
| **Tier 1 Transcripts + Edits (SQLite)** | ~0.15 GB | ~0.40 GB | ~1.20 GB | Includes word-level JSON timestamps |
| **FTS5 + `sqlite-vec` (384-d int8)** | ~0.08 GB | ~0.20 GB | ~0.60 GB | ~200 windows/day → ~73k windows/year |
| **Tier 2 Structured Memory** | ~0.03 GB | ~0.08 GB | ~0.25 GB | Claims, spans, entities, adjudications |
| **Total VM Disk Needed** | **~6.1 GB** | **~18.7 GB** | **~56.1 GB** | A **50–80 GB VM SSD** easily holds years of data |
| **iPhone Local Rolling Buffer** | <0.2 GB | <0.5 GB (48h cache; 10 GB hard cap) | <0.5 GB | Negligible on 256 GB+ iPhone 16 Pro Max |

---

## 3. iPhone 16 Pro Max Battery Budget

The iPhone 16 Pro Max has a ~4,685 mAh (~18.1 Wh) battery. Continuous mic capture + lightweight Opus encoding keeps the audio DSP and a low-power efficiency core awake:

- **Profile A (1.5 hrs/day Intentional):** Estimated **2–4% total daily battery impact**. Negligible.
- **Profile B (8 hrs/day Ambient + local VAD on chunk close):** Estimated **10–18% total daily battery impact** (heavily sensitive to whether Bluetooth HFP/AirPods mic is active vs built-in mic, and whether the app avoids waking the screen or GPS).
- **Hard Guardrail:** Phase 0 experiment P0-1 sets a pass/fail gate at **≤15% incremental battery drain over 8 hours** on built-in mic. If exceeded, Ambient Mode stays strictly opt-in for plugged-in/desk use.
- **Sync Battery Cost:** Uploading 20–55 MB over Wi-Fi while charging overnight costs **0% daytime battery**.

---

## 4. Linux VM Compute & Memory Budget (4 vCPUs, 8 GB RAM, No GPU)

This is the tightest operational constraint. **Rule #1: Never run Whisper and the extraction LLM concurrently.** The batch worker executes sequentially inside a `systemd` cgroup cap (`MemoryMax=5.5G`, `Nice=15`).

### 4.1 RAM Budget (8.0 GB Total)

| Process / Component | Idle RAM | Peak RAM (Batch Window) | Notes |
| :--- | :---: | :---: | :--- |
| **Linux OS + Tailscale + systemd** | ~0.5 GB | ~0.6 GB | Minimal Debian/Ubuntu server |
| **`recollect-server` (API + SQLite + FTS5 + `sqlite-vec`)** | ~0.25 GB | ~0.5 GB | SQLite page cache bounded (`PRAGMA cache_size = -64000` = 64 MB) |
| **Stage A: Silero VAD (ONNX)** | 0 GB | ~0.2 GB | Unloaded after VAD step |
| **Stage B: `faster-whisper` (`small` INT8)** | 0 GB | ~1.3 GB | Unloaded before LLM step (`medium` = ~2.6 GB) |
| **Stage C: Embedding (`multilingual-e5-small` ONNX)** | 0 GB | ~0.25 GB | Unloaded after embedding step |
| **Stage D: Local Extraction LLM (3B Q4_K_M via `llama.cpp`)** | 0 GB | ~3.0 GB | Only loaded during overnight extraction; never co-resident with Whisper |
| **Peak Concurrent RAM** | **~0.75 GB** | **~4.1 GB** (during Stage D) | **~3.9 GB headroom** for Linux page cache + spikes; 4 GB swapfile configured as safety net |

### 4.2 Overnight CPU Time Budget (4 vCPUs, 3 Worker Threads)

Target SLA: **Everything recorded during the day is transcribed, indexed, and extracted by 07:00 the next morning** (a 6-hour overnight window: 01:00–07:00).

| Pipeline Stage | Profile A (1.0 hr speech) | Profile B (2.5 hrs speech) | Bottleneck? |
| :--- | :---: | :---: | :--- |
| **Silero VAD (CPU)** | ~2 min | ~5 min | No |
| **`faster-whisper` `small` INT8 (3 threads)** | ~25–30 min | ~65–75 min | Comfortably fits overnight |
| **`faster-whisper` `medium` INT8 (3 threads)** | ~75 min | ~180–210 min | Fits overnight, leaves tighter margin |
| **Embeddings (`e5-small` ONNX)** | <10 sec | <25 sec | No |
| **Local 3B LLM Extraction (`llama.cpp` 3 threads)** | ~10–15 min | ~25–35 min | Comfortably fits overnight |
| **Total Overnight Batch (`small` INT8)** | **~40–50 min** | **~1.5–2.0 hrs** | **Well within 6-hour window** |

### 4.3 MacBook Air M2 (16 GB RAM) Speedup (Future)
When the MacBook Air M2 joins as an opportunistic worker:
- **`mlx-whisper` `large-v3-turbo`:** 2.5 hrs of speech in **~8–15 minutes** (~10–20× real-time) with dramatically lower WER on Indian English and proper nouns.
- **Local 8B/14B LLM (MLX 4-bit):** Full day extraction in **~2–4 minutes** with higher JSON fidelity and reasoning quality.
- **Speaker Diarization:** Full multi-speaker clustering in **~3–5 minutes**.

---

## 5. Query Latency Budget

| Query Type | Target p95 Latency | Mechanism |
| :--- | :---: | :--- |
| **Direct Hybrid Search (FTS5 + `sqlite-vec`)** | **<150 ms** | Local SQLite + SIMD vector scan on VM |
| **Audio Playback Start (Timestamp Jump)** | **<300 ms** | HTTP `206 Partial Content` over Tailscale |
| **Grounded Q&A Synthesis (Local 3B on VM)** | **8–20 sec** (streaming first token in ~1.5s) | `llama.cpp` on 3–4 vCPUs (acceptable for personal recall; drops to **1–3 sec** on M2 or opt-in cloud API) |

---

## 6. Financial Cost Budget (Monthly & Annual)

| Line Item | Estimated Cost | Notes |
| :--- | :---: | :--- |
| **Linux VM (4 vCPU, 8 GB RAM, 80 GB SSD)** | **\$0–\$15 / month** | Already available / existing small VM (e.g., Hetzner/DO/Oracle class) |
| **Tailscale Personal Plan** | **\$0 / month** | Free tier supports up to 3 users & 100 devices |
| **Offsite Encrypted Backup (Backblaze B2, 50 GB)** | **~\$0.30 / month** | \$0.006/GB/month |
| **Apple Developer Account (iOS Signing / TestFlight)** | **~\$8.25 / month** (\$99/year) | Required to avoid 7-day sideload expiration on iPhone |
| **Optional Cloud LLM / ASR API (Default OFF)** | **\$0 / month** (or ~\$3–\$10/mo if opted in) | 100% optional |
| **Total Ongoing Cost (Local-First)** | **~\$8.55–\$23.55 / month** | Predictable, zero per-minute SaaS lock-in |
