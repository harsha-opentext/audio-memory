# ADR-003: Strict Epistemic Separation & Mandatory Provenance

- **Status:** Accepted
- **Date:** 2026-12-25
- **Context:** LLM extraction from noisy transcripts inevitably produces misattributions, missed sarcasm, and hallucinations.

## Decision

Enforce a three-tier epistemic architecture:
- **Tier 0 (Raw Audio):** Immutable evidence.
- **Tier 1 (Verbatim Transcripts + `transcript_edits`):** Versioned ASR output with non-destructive user correction overlays.
- **Tier 2 (Structured Memory):** Strictly provisional (`extracted_unverified` by default) until Harsha explicitly confirms, edits, or retracts it via `memory_adjudications`.

Every Tier 2 record must carry at least one programmatically verified `memory_evidence_span` (`chunk_id`, `segment_id`, `start_ms`, `end_ms`, `verbatim_quote`).

## Rationale

1. **Trust Preservation:** Harsha can always verify *why* the system believes a claim by tapping once to hear the original audio 2 seconds before the quote.
2. **Safe Model Upgrades:** Because Tier 2 is derived and separated from user adjudications, the entire structured memory layer can be regenerated when better models arrive without losing Harsha's confirmed facts or resurrecting retracted claims.
3. **Honest Q&A:** Synthesized answers visibly separate Verified Facts, Inferred Claims, and Conflicting Records.

## Consequences

- **Positive:** Eliminates silent AI fact corruption; builds durable long-term trust in the archive.
- **Negative:** Adds modest schema complexity (overlay and adjudication tables) and requires a lightweight quote-verification step during extraction ingest.
