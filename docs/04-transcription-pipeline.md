# 04 — Transcription Pipeline

Because live transcription is not required and Harsha's **MacBook Air M2 (16 GB unified memory)** runs the batch pipeline from Day 1, Recollect skips low-accuracy CPU-only compromises and targets **high-accuracy Apple Silicon MLX transcription (`whisper-large-v3-turbo`)**, fast diarization, and clean model versioning.

---

## 1. Pipeline Overview

```mermaid
flowchart LR
    IN["Verified Audio Chunk<br/>(Immutable Tier 0)"] --> DEC["1. Decode & Normalize<br/>16 kHz Mono PCM (in-memory)"]
    DEC --> VAD["2. Silero VAD<br/>Extract Speech Spans"]
    VAD --> ASR["3. Batch ASR (M2 MLX)<br/>mlx-whisper large-v3-turbo"]
    ASR --> STITCH["4. Overlap Stitch<br/>Deduplicate 2s Boundary"]
    STITCH --> DIAR["5. Speaker Labeling<br/>Owner Match / M2 Diarization"]
    DIAR --> STORE["6. Store Tier 1 Transcript<br/>Versioned Segments + Words"]
    STORE --> IDX["7. Index & Mirror<br/>FTS5 + Embeddings + iPhone Delta"]
```

---

## 2. Stage-by-Stage Design

### Stage 1: Decode, Optional Archive Transcode & Normalize
- If the iPhone uploaded AAC-LC `.m4a` (Phase 0–1 default), the Mac can either store `.m4a` directly as Tier 0 or transcode once on ingest to **Opus 24 kbps `.ogg`** (~25–33% smaller) before computing the canonical archive hash (storing both original client `chunk_id` and canonical `sha256`).
- For ASR, decode on the fly via `ffmpeg` into 16 kHz 16-bit mono PCM in memory (or temporary scratch deleted immediately after ASR).
- Apply gentle loudness normalization (`loudnorm` or RMS peak limiting) *only* to the transient ASR buffer—never modifying the canonical Tier 0 audio file.

### Stage 2: Silero VAD (Silence Trimming & Hallucination Prevention)
Running Whisper on silence wastes energy and causes **Whisper hallucinations** (*"Thank you for watching"*, *"Subtitles by..."* repeated on quiet audio).
- **Tool:** Silero VAD (ONNX Runtime / CoreML on M2). Runs at >50× real-time using <150 MB RAM.
- **Output:** Clean speech intervals `[start_ms, end_ms]` with 300 ms padding before/after speech and merging of pauses <700 ms.
- **Result:** Typical 8-hour ambient audio collapses to **1.5–2.5 hours of speech**; typical 1-hour meeting collapses to **35–45 minutes of speech**.

### Stage 3: Batch ASR Engine on Apple Silicon M2 (16 GB Unified RAM)
- **Primary Engine:** **`mlx-whisper`** (or `whisper.cpp` with Metal/CoreML acceleration) running natively on Apple Silicon GPU/Neural Engine.
- **Resource & Thermal Discipline:** Run sequentially (never concurrently with the local extraction LLM), at macOS `Background` QoS, on AC power by default. Because the MacBook Air M2 is fanless, processing 5-minute chunks sequentially with brief pauses on huge multi-hour backlogs prevents sustained thermal throttling.
- **Model Choice (M2 16 GB Trade-Off Analysis):**

| Model (on MacBook Air M2 16 GB) | Peak Unified RAM | Est. Speed (vs. Speech Real-Time) | Time for 2h Speech | Recommendation |
| :--- | :---: | :---: | :---: | :--- |
| `small` (multilingual) | ~0.8 GB | ~25–35× | ~3–5 min | Unnecessary when M2 handles `large-v3-turbo` effortlessly |
| `large-v3-turbo` (4-bit MLX) | ~1.5–2.0 GB | ~12–20× | ~6–10 min | **Recommended Day-1 default** — dramatic accuracy jump on Indian English & proper nouns with tiny RAM footprint |
| `large-v3-turbo` (FP16 MLX) | ~3.0–3.5 GB | ~10–15× | ~8–12 min | **Alternative default** if Phase 0 shows any measurable WER edge over 4-bit |
| `large-v3` (FP16 MLX) | ~4.5–5.0 GB | ~5–8× | ~15–24 min | Optional high-accuracy re-run pass for noisy/critical sessions |

> **Accent & Code-Switching Note:** Because Harsha is based in Bengaluru, spoken audio may include Indian English pronunciation, local place/person names, and occasional code-switching (e.g., Hindi, Kannada, Telugu). **Always use multilingual Whisper weights** (never `.en`-only) and benchmark `large-v3-turbo` (4-bit vs FP16) on Harsha's actual voice in Phase 0 (`P0-3`).

- **Prompt Conditioning (`initial_prompt`):** Maintain a tiny user-editable glossary (`custom_vocabulary` table: names of Harsha's colleagues, projects, family, and local places—capped at ~150 tokens) passed as Whisper's `initial_prompt` to dramatically reduce proper-noun spelling errors without fine-tuning.

#### Optional Hybrid Escape Hatch (Strictly Opt-In, Default OFF)
- Harsha may optionally enable a cloud ASR provider (e.g., Whisper API / Deepgram) *only* for chunks explicitly tagged `privacy_tier = "cloud_allowed"`. With `large-v3-turbo` running locally on M2 in minutes, local-only is expected to satisfy >99% of needs with zero audio ever leaving Harsha's hardware.

### Stage 4: Overlap Stitching & Hallucination Guardrails
- **2-Second Boundary Stitch:** For consecutive chunks in the same session, align overlapping words using timestamp proximity + fuzzy token match, keeping the version with higher token log-probability.
- **Hallucination Filter:** Flag or suppress segments where Whisper's `no_speech_prob > 0.75`, `avg_logprob < -1.2`, or `compression_ratio > 2.4` (classic looping hallucination signature). Flagged segments are stored with `quality_flag = "low_confidence"` rather than silently deleted, so Harsha can still inspect the audio.

### Stage 5: Speaker Identification & Diarization
Running on Apple Silicon M2 makes speaker separation practical without waiting for future hardware:

- **Phase 1 (Fast Baseline):**
  - Voice Notes are tagged `speaker = "harsha"` automatically (single speaker).
  - Multi-speaker sessions use lightweight **owner voiceprint matching** (ECAPA-TDNN / Wespeaker ONNX embedding model comparing each speech segment against Harsha's enrolled voiceprint): labels segments as `harsha` vs `other_speaker` (with confidence score).
- **Phase 2 (Full M2 Diarization):**
  - Full clustering diarization (`pyannote` via PyTorch MPS or `sherpa-onnx` speaker clustering on M2) separates `Speaker A`, `Speaker B`, etc., running a full day's multi-speaker sessions in ~3–5 minutes.
  - **Privacy default:** External speakers remain anonymous cluster labels (`Speaker A`, `Speaker B`) unless Harsha explicitly maps a label within a session. No persistent biometric voiceprint database of third parties is built without explicit opt-in.

---

## 3. Transcript Versioning & Immutability

- Every ASR run writes an immutable `transcript_runs` record capturing `worker_node` (`mba_m2`, or future `mac_mini`), `engine`, `model_name`, `quantization`, `vad_version`, `vocab_hash`, and `created_at`.
- Segments link to `transcript_run_id`. One run per chunk is marked `is_active = true`.
- When a future model (e.g., Whisper v4 or a better multilingual ASR model) re-transcribes a chunk:
  1. A new `transcript_run` is created and set active.
  2. Existing **user corrections (`transcript_edits`)** are matched to the new segments via `(start_ms, end_ms)` overlap and preserved (or flagged for quick review if text diverged significantly).
  3. Downstream FTS5, vector indexes, and the iPhone read-only mirror delta rebuild cleanly for that chunk.
