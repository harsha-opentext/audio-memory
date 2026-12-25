# 05 — Structured Memory & Epistemic Model

The defining architectural requirement of Recollect is: **the audio and verbatim transcript remain the source of truth; AI interpretation must never silently harden into fact.**

---

## 1. Three-Tier Epistemic Architecture

```mermaid
flowchart TB
    T0["TIER 0: Raw Evidence (Immutable)<br/>FileVault-Protected Audio + SHA-256 + Capture Metadata"]
    T1["TIER 1: Verbatim Record (Versioned + Overlay)<br/>ASR Transcript Segments + Non-Destructive User Edits"]
    T2["TIER 2: Derived Structured Memory (Provisional & Regenerable)<br/>Claims, Commitments, Decisions, Entities, Episodic Summaries"]

    T0 -->|"ASR Run (Versioned)"| T1
    T1 -->|"Extraction Run (Prompt + Model Versioned)"| T2
    T2 -.->|"Mandatory Provenance Pointer<br/>(chunk_id, segment_id, start_ms, end_ms, quote)"| T1
    T1 -.->|"Audio Offset Pointer<br/>(chunk_id, start_ms, end_ms)"| T0
```

| Tier | Mutability | Authority Level | Rebuildable? |
| :--- | :--- | :--- | :--- |
| **Tier 0 — Raw Audio** | Immutable (append or hard-delete only) | **Ground Truth** | No (backed up encrypted via `restic`) |
| **Tier 1 — Verbatim Transcript** | Versioned per ASR run; user edits stored as overlays | **Verified Record** (ASR = machine-observed; User Edit = user-verified) | Yes (re-run ASR on Tier 0; user edits preserved) |
| **Tier 2 — Structured Memory** | Provisional; versioned per extraction run; user adjudications stored separately | **Hypothesis / Index** until `user_confirmed` | Yes (wipe & regenerate from Tier 1 anytime) |

---

## 2. What Structured Memory Actually Extracts

Rather than building a brittle, over-normalized ontology, Recollect extracts a **small, high-utility set of typed memory objects** from each session (or rolling 30-minute thematic window):

| Memory Type | What It Captures | Required Fields | Example |
| :--- | :--- | :--- | :--- |
| **`commitment`** | Promises, action items, tasks Harsha or someone else agreed to | `actor`, `action`, `due_date_raw`, `due_date_iso` (nullable), `status` (`open`/`done`/`dismissed`) | *"Send updated deck to Priya by Thursday"* |
| **`decision`** | Explicit choices or conclusions reached | `topic`, `decision_text`, `rationale` (optional) | *"Decided to keep SQLite instead of Postgres for v1"* |
| **`fact_claim`** | Personal facts, preferences, health/life notes, project updates | `subject`, `claim_text`, `temporal_scope` (`point_in_time` / `ongoing`) | *"Right knee felt tight after 8 km run in Indiranagar"* |
| **`open_question`** | Unresolved questions or things to look up later | `question_text`, `resolved` (bool) | *"Check whether renewal notice period is 30 or 60 days"* |
| **`entity_mention`** | Normalized references to people, projects, places, organizations | `canonical_entity_id`, `surface_form`, `entity_type` | `Priya` → `entity:person:priya_work` |
| **`episode_summary`** | Cohesive 2–4 bullet recap of a session or day | `scope` (`session` / `day`), `summary_bullets[]`, `topics[]` | Daily/session timeline card |

### Mandatory Provenance Contract (Hard Schema Invariant)
No Tier 2 record can be inserted into SQLite unless it has **at least one valid `evidence_span`**:
- `chunk_id`
- `transcript_run_id`
- `segment_id`
- `start_ms` and `end_ms`
- `verbatim_quote` (substring verified programmatically against the Tier 1 transcript before commit)

If the extraction LLM outputs a claim whose quote cannot be matched back to the transcript, the validator **rejects that claim** rather than storing an ungrounded hallucination.

---

## 3. Epistemic Status Lifecycle

Every Tier 2 item carries an explicit `epistemic_status`:

1. **`extracted_unverified` (Default):** Produced by the LLM extraction pass. Always rendered with a subtle visual badge (e.g., *Inferred*) in UI and Q&A.
2. **`user_confirmed`:** Harsha tapped "Confirm" (e.g., during morning/evening triage). Promoted in retrieval ranking and preserved across re-extractions.
3. **`user_edited`:** Harsha modified the text, due date, or actor. Stores `original_extracted_text` alongside `user_text`.
4. **`disputed` / `retracted`:** Harsha marked it false (*"I was joking"*, *"That was a podcast playing in the background"*, *"Misheard"*). Excluded from future Q&A answers and retained as a negative signal so re-extraction does not resurrect it for the same span.
5. **`superseded`:** A newer confirmed fact or decision explicitly replaced this one (e.g., *"Moved API launch from Tuesday to Friday"*). Both remain in history with a `supersedes_id` link so temporal queries (*"What was the original deadline?"*) still work.

---

## 4. Extraction Compute Strategy (MacBook Air M2 16 GB Local MLX)

Structured extraction requires an instruction-following LLM that reliably emits strict JSON with verbatim quotes. Running directly on Harsha's **MacBook Air M2 (16 GB unified memory)** eliminates the 3B CPU-only bottleneck from the earlier design:

| Option | Feasibility on MacBook Air M2 (16 GB) | Privacy | Accuracy | Recommendation |
| :--- | :--- | :--- | :--- | :--- |
| **Local 7B–8B 4-bit MLX LLM (`mlx-lm` / `ollama`, e.g., Qwen2.5-7B-Instruct / Llama-3.1-8B)** | ~5.0–5.8 GB unified RAM; ~25–40 tokens/sec on M2. Extracts 1 day of speech (~15k words) in **~2–4 minutes**. | **100% Local** | High accuracy, strong structured JSON adherence | **Recommended Day-1 default** (coexists comfortably with macOS desktop apps; unloaded immediately after batch) |
| **Local 14B 4-bit MLX LLM (e.g., Qwen2.5-14B-Instruct 4-bit)** | ~9.0–10.0 GB unified RAM; ~12–18 tokens/sec on M2. Extracts 1 day in **~5–8 minutes**. | **100% Local** | Very high nuance & commitment precision | **Overnight / idle upgrade option** (run only when user is idle on AC power so desktop apps don't swap) |
| **Opt-In Cloud API (e.g., Gemini / Claude / OpenAI with zero-data-retention API)** | Zero local RAM | Leaves Mac (transcript text only, never raw audio) | Highest accuracy | **Strictly opt-in escape hatch** (disabled by default; only processes sessions explicitly tagged `cloud_allowed`) |

> **Critical Design Choice:** Recollect is **100% useful even with Tier 2 extraction paused**, because Tier 1 hybrid search (FTS5 + embeddings) searches the verbatim transcripts directly—both on the Mac and in the iPhone's offline mirror. Never let LLM extraction block transcript availability.

---

## 5. User Corrections & Re-Indexing

### 5.1 Correcting Transcripts (Tier 1)
When ASR mishears *"Indiranagar"* as *"Indira nagar"* or *"Rohan"* as *"Rowan"*:
- Harsha edits the segment inline in the Mac Web UI (or iOS app when synced).
- The edit writes a row to `transcript_edits(segment_id, original_text, edited_text, edited_at)`—never overwriting the raw ASR output.
- A lightweight background hook immediately updates the FTS5 index, recomputes the chunk's embedding, queues an updated mobile mirror delta, and optionally offers: *"Add 'Rohan' to custom Whisper vocabulary?"*

### 5.2 Correcting Structured Memory (Tier 2)
- Harsha can Confirm, Edit, Dismiss/Retract, or Merge Entities (e.g., merging `Priya` and `Priya Menon`).
- All user adjudications live in `memory_adjudications`, keyed by `memory_item_id` and `(chunk_id, start_ms, end_ms)`.
- When Harsha runs `recollect re-extract --from 2026-01-01` after upgrading to a better local MLX model or prompt version:
  - `extracted_unverified` items from older extraction runs are replaced.
  - `user_confirmed`, `user_edited`, and `retracted` items are **never overwritten or resurrected**.
