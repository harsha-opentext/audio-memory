# ADR-002: SQLite (WAL + FTS5 + sqlite-vec) & Filesystem Over Distributed Stack

- **Status:** Accepted
- **Date:** 2026-12-25
- **Context:** Recollect is a single-user personal system running on a 4 vCPU, 8 GB RAM Linux VM.

## Decision

Store all structured metadata, transcripts, lexical search indexes (`FTS5`), vector embeddings (`sqlite-vec`), memory records, and background job queues in a single **SQLite database (WAL mode)** paired with a **content-addressed encrypted filesystem** for immutable `.ogg`/`.m4a` audio blobs. Do not deploy PostgreSQL, Qdrant/Weaviate, Redis, Kafka, or MinIO.

## Rationale

1. **RAM Discipline:** On an 8 GB VM that also runs Whisper and a local LLM overnight, every gigabyte saved from database/broker daemons directly prevents OOM kills.
2. **Scale Fit:** For one person, 5 years of transcripts is ~250,000 retrieval windows (<400 MB of 384-d embeddings). SQLite + FTS5 + `sqlite-vec` answers hybrid queries in <150 ms with zero network hops.
3. **Atomic Deletion & Portability:** Hard-deleting a recording across transcripts, FTS5, vectors, and memory spans happens in a single ACID transaction, and the entire database backs up cleanly with `sqlite3 .backup` + `restic`.
4. **Zero Ops Overhead:** One user should not spend weekends upgrading database clusters or debugging message brokers.

## Consequences

- **Positive:** Minimal RAM (~250 MB server footprint), atomic cascading deletes, trivial backups, and effortless open-format exports.
- **Negative:** Single-writer concurrency model (completely non-issue for one user + one sequential batch worker with WAL mode and `busy_timeout`).
