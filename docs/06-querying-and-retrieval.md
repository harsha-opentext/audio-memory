# 06 — Querying & Retrieval

Recollect treats querying as **evidence retrieval first, LLM synthesis second**. Harsha should always be able to find exact spoken moments in <200 ms without invoking an LLM, and optionally ask natural-language synthesis questions that are strictly grounded in retrieved audio spans.

---

## 1. Two Distinct Query Modes

### Mode 1: Direct Evidence Search (Zero-LLM, <150 ms)
Harsha searches directly across verbatim transcripts and structured memory items using structured filters + hybrid lexical/semantic ranking:
- **Lexical (SQLite FTS5 / BM25):** Exact names, numbers, acronyms, project codes, quotes.
- **Semantic (`sqlite-vec`):** Paraphrased concepts (*"that conversation about moving apartments"* matches *"lease renewal in Indiranagar"*).
- **Structured Filters:** Date range (`last_week`, `2026-10-01..2026-10-31`), capture mode (`voice_note`, `session`, `ambient`), speaker (`harsha`, `other`), entity (`Priya`), memory type (`commitment`, `decision`), and epistemic status (`user_confirmed` only vs include `extracted_unverified`).

### Mode 2: Grounded Q&A Synthesis (RAG over Evidence Spans)
Harsha asks an open-ended question (*"What did I decide about the apartment lease, and did I mention any follow-ups?"*).

```mermaid
flowchart LR
    Q["User Query"] --> P["1. Query Parser<br/>Time Range + Entity + Intent"]
    P --> FTS["2a. FTS5 BM25<br/>(Transcripts + Claims)"]
    P --> VEC["2b. sqlite-vec KNN<br/>(384-d Embeddings)"]
    P --> SQL["2c. Structured SQL<br/>(Commitments / Decisions)"]
    FTS --> RRF["3. Reciprocal Rank Fusion<br/>+ Context Window Expansion"]
    VEC --> RRF
    SQL --> RRF
    RRF --> SYN["4. Grounded Synthesizer<br/>(Local LLM or Opt-In Cloud)"]
    SYN --> VER["5. Citation & Epistemic Check<br/>Verify Every Span ID"]
    VER --> ANS["6. Answer + Verbatim Quotes<br/>+ Click-to-Play Audio"]
```

---

## 2. Chunking & Embedding Strategy

- **Retrieval Windowing:** Individual Whisper segments (3–8 seconds) are too fragmented for semantic embeddings. Recollect indexes **sliding transcript windows** of ~120–180 words (~45–60 seconds of speech) with 25% overlap, strictly respecting session boundaries.
- **Embedding Model (CPU-Friendly on 8 GB VM):**
  - Recommended: **`bge-small-en-v1.5`** or **`multilingual-e5-small`** (384 dimensions, ONNX INT8, ~120 MB RAM, embeds a full day of transcripts in <5 seconds on 4 vCPUs).
  - **Preference:** `multilingual-e5-small` handles Indian English and occasional Hindi/Kannada code-switching better than English-only models.
- **Vector Index (`sqlite-vec`):**
  - At 384 dimensions × `float32` (1.5 KB/vector) or `int8` (384 bytes/vector), **5 years of personal audio (~250,000 windows)** consumes only **~96 MB (int8) to ~384 MB (float32)**. Brute-force SIMD scan in `sqlite-vec` executes in <30 ms on 4 vCPUs with zero approximate-index drift and zero separate vector database process.

---

## 3. Ranking & Epistemic Weighting

When merging lexical (FTS5), semantic (`sqlite-vec`), and structured SQL candidates via **Reciprocal Rank Fusion (RRF)**:
1. **User-edited transcript text** takes precedence over raw ASR text.
2. **User-confirmed memory items (`user_confirmed` / `user_edited`)** receive a ranking boost over `extracted_unverified` items.
3. **`retracted` / `disputed` claims** are hard-filtered out of synthesis context (still inspectable in an explicit "Show retracted" audit view).
4. **Bookmarked moments (`moment_pins`)** receive a mild relevance boost when scores are close.
5. **Context Expansion:** For every top-K matching window, the retriever pulls ±30 seconds of surrounding verbatim transcript before passing context to the synthesizer, preventing out-of-context misreadings.

---

## 4. Grounded Response & Citation Contract

Every Q&A answer returned to the UI obeys a strict output contract:

1. **Three-Label Epistemic Separation:**
   - **Verified / Confirmed** (backed by `user_confirmed` memory or direct verbatim quote).
   - **Inferred (Provisional)** (synthesized by LLM from transcripts, not yet confirmed by Harsha).
   - **Conflicting / Unclear** (explicitly surfaces contradictions across dates—e.g., *"On Oct 4 you said Tuesday; on Oct 6 you moved it to Friday"*—instead of silently picking one).
2. **Inline Audio Citations:** Every factual statement carries a clickable `[YYYY-MM-DD HH:MM]` badge mapped to `(chunk_id, start_ms, end_ms)`. Clicking it streams the exact audio segment via HTTP `Range` request, starting **2 seconds before `start_ms`** for natural lead-in.
3. **Abstention Over Fabrication:** If top retrieval scores fall below a calibrated threshold (or no matching span exists), the synthesizer must reply *"No matching recording found in your archive"* and show the nearest lexical hits rather than guessing.

---

## 5. Audio Playback & Verification UX

- The Linux VM serves authenticated HTTP `206 Partial Content` byte-range streams from `/v1/chunks/{chunk_id}/audio`.
- Because `.ogg` Opus chunks are capped at 5 minutes (~0.9 MB), seeking to any timestamp in a cited recording starts playback in **<250 ms over Tailscale**.
- Inline in the citation drawer, Harsha can perform one-tap actions:
  - **Play / Scrub ±5s**
  - **Fix Transcript Word** (creates Tier 1 `transcript_edit`)
  - **Confirm / Edit / Retract Claim** (creates Tier 2 `memory_adjudication`)
  - **Delete This Chunk** (triggers full hard-delete cascade)
