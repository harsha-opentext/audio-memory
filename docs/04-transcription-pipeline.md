# 04 — Transcription Pipeline

Because live transcription is not required, Recollect optimizes for **accuracy, low RAM footprint on the 4 vCPU / 8 GB RAM Linux VM, and clean re-transcribability** when Harsha's MacBook Air M2 becomes available.

---

## 1. Pipeline Overview

```mermaid
flowchart LR
    IN["Verified .ogg Chunk<br/>(Immutable Tier 0)"] --> DEC["1. Decode & Normalize<br/>16 kHz Mono PCM (in-memory)"]
    DEC --> VAD["2. Silero VAD (CPU)<br/>Extract Speech Spans"]
    VAD --> ASR["3. Batch ASR<br/>faster-whisper INT8 (VM)<br/>or mlx-whisper (M2)"]
    ASR --> STITCH["4. Overlap Stitch<br/>Deduplicate 2s Boundary"]
    STITCH --> DIAR["5. Speaker Labeling<br/>Owner Match / Diarization (Opt)"]
    DIAR --> STORE["6. Store Tier 1 Transcript<br/>Versioned Segments + Words"]
    STORE --> IDX["7. Index<br/>SQLite FTS5 + Embeddings"]
```

---

## 2. Stage-by-Stage Design

### Stage 1: Decode & Normalize (Zero Permanent Disk Expansion)
- Decode `.ogg` (Opus) or `.m4a` (AAC) on the fly via `ffmpeg` into 16 kHz 16-bit mono PCM in memory (or `/tmp` RAM-backed scratch, deleted immediately after ASR).
- Apply gentle loudness normalization (`loudnorm` or simple RMS peak limiting) *only* to the transient ASR buffer—never modifying the canonical Tier 0 `.ogg` file.

### Stage 2: Server-Side Silero VAD (Mandatory on CPU)
Running Whisper on silence causes two problems: wasted CPU cycles and **Whisper hallucinations** (*"Thank you for watching"*, *"Subtitles by..."* repeated on quiet audio).
- **Tool:** Silero VAD (ONNX Runtime on CPU). Runs at ~30–50× real-time on 1 vCPU using <150 MB RAM.
- **Output:** Clean speech intervals `[start_ms, end_ms]` with 300 ms padding before/after speech and merging of pauses <700 ms.
- **Result:** Typical 8-hour ambient audio collapses to **1.5–2.5 hours of speech**; typical 1-hour meeting collapses to **35–45 minutes of speech**.

### Stage 3: Batch ASR Engine (Compute-Adaptive)

#### Default Mode Today — Linux VM (4 vCPUs, 8 GB RAM, No GPU)
- **Engine:** `faster-whisper` (CTranslate2 backend) with **INT8 quantization**.
- **Resource Discipline:** `cpu_threads=3`, `num_workers=1`, process `nice -n 15`. Leaves 1 vCPU and ≥3 GB RAM free for the OS, SQLite, and `recollect-server`.
- **Model Choice (Trade-off Analysis):**

| Model (INT8 on 4 vCPU) | Peak RAM | Est. Speed (vs. Speech Real-Time) | Time for 2h Speech | Recommendation |
| :--- | :--- | :--- | :--- | :--- |
| `base` / `base.en` | ~0.5 GB | ~0.15× (very fast) | ~18 min | Too many proper-noun / Indian-English accent errors |
| `small` (multilingual) | ~1.2 GB | ~0.35–0.50× | ~45–60 min | **Recommended VM baseline** (handles English + Hindi/Kannada/Indian English code-switching far better than `.en` models) |
| `medium` (multilingual) | ~2.6 GB | ~1.0–1.5× | ~2–3 hrs | Viable overnight for Voice Notes + Meetings if `small` WER is too high |
| `large-v3-turbo` | ~3.2–4.0 GB | ~1.8–3.0× | ~3.5–6 hrs | Marginal on 4 vCPU; best reserved for **MacBook Air M2** |

> **Accent & Code-Switching Note:** Because Harsha is based in Bengaluru, spoken audio may include Indian English pronunciation, local place/person names, and occasional code-switching (e.g., Hindi, Kannada, Telugu). **Always use multilingual Whisper weights** (not `.en`-only) and test `small` vs `medium` vs `large-v3-turbo` on Harsha's own voice in Phase 0.

- **Prompt Conditioning (`initial_prompt`):** Maintain a tiny user-editable glossary (`custom_vocabulary` table: names of Harsha's colleagues, projects, family, and local places—capped at ~150 tokens) passed as Whisper's `initial_prompt` to dramatically reduce proper-noun spelling errors without fine-tuning.

#### Future Mode — MacBook Air M2 (16 GB RAM, Apple Silicon)
- **Engine:** `mlx-whisper` (or `whisper.cpp` with Metal/CoreML) running **`large-v3-turbo`** (4-bit or FP16).
- **Speed:** ~10–20× real-time (2 hours of speech transcribes in **6–12 minutes**).
- **Workflow:** M2 worker leases un-upgraded or high-priority sessions (`voice_note`, `session`, or bookmarked ambient chunks) from the VM, produces a new `transcript_version`, and pushes it back over Tailscale.

#### Optional Hybrid Escape Hatch (Strictly Opt-In, Default OFF)
- Harsha may optionally enable a cloud ASR provider (e.g., Whisper API / Deepgram) *only* for chunks explicitly tagged `privacy_tier = "cloud_allowed"`. Default is `local_only`, ensuring zero audio ever leaves Harsha's infrastructure without explicit per-mode consent.

### Stage 4: Overlap Stitching & Hallucination Guardrails
- **2-Second Boundary Stitch:** For consecutive chunks in the same session, align overlapping words using timestamp proximity + fuzzy token match, keeping the version with higher token log-probability.
- **Hallucination Filter:** Flag or suppress segments where Whisper's `no_speech_prob > 0.75`, `avg_logprob < -1.2`, or `compression_ratio > 2.4` (classic looping hallucination signature). Flagged segments are stored with `quality_flag = "low_confidence"` rather than silently deleted, so Harsha can still inspect the audio.

### Stage 5: Speaker Identification & Diarization
Full multi-speaker neural diarization (`pyannote-audio`) is heavy on a 4 vCPU CPU-only VM (~0.5–1× real-time and ~2 GB RAM). Recollect handles this pragmatically:

- **Phase 1–2 (Linux VM):**
  - Voice Notes are tagged `speaker = "harsha"` automatically (single speaker).
  - Multi-speaker sessions use lightweight **owner voiceprint matching** (a small ECAPA-TDNN / Wespeaker ONNX embedding model comparing each speech segment against Harsha's enrolled voiceprint): labels segments as `harsha` vs `other_speaker` (with confidence score).
- **Phase 3 (MacBook Air M2):**
  - Full clustering diarization (`pyannote` or `sherpa-onnx` speaker clustering) separates `speaker_1`, `speaker_2`, etc.
  - **Privacy default:** External speakers remain anonymous cluster labels (`Speaker A`, `Speaker B`) unless Harsha explicitly maps a label within a session. No persistent biometric voiceprint database of third parties is built without explicit opt-in.

---

## 3. Transcript Versioning & Immutability

- Every ASR run writes an immutable `transcript_runs` record capturing `engine`, `model_name`, `quantization`, `vad_version`, `vocab_hash`, and `created_at`.
- Segments link to `transcript_run_id`. One run per chunk is marked `is_active = true`.
- When a better model (e.g., M2 `large-v3-turbo`) re-transcribes a chunk:
  1. A new `transcript_run` is created and set active.
  2. Existing **user corrections (`transcript_edits`)** are matched to the new segments via `(start_ms, end_ms)` overlap and preserved (or flagged for quick review if text diverged significantly).
  3. Downstream FTS5 and vector indexes rebuild cleanly for that chunk.
