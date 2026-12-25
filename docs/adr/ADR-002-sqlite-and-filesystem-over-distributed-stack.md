# ADR-002: SQLite (WAL + FTS5 + sqlite-vec) & Filesystem Over Distributed Stack

- **Status:** Accepted (Updated v1.1 for Mac-First Hub)
- **Date:** 2026-12-25
- **Context:** Recollect is a single-user personal system running on Harsha's MacBook Air M2 (16 GB unified memory), which also runs Harsha's everyday desktop apps and local Apple Silicon MLX models.

## Decision

Store all structured metadata, transcripts, lexical search indexes (`FTS5`), vector embeddings (`sqlite-vec`), memory records, sync deltas, and background job queues in a single **SQLite database (WAL mode)** paired with a **content-addressed filesystem** (FileVault 2 protected) for immutable `.ogg`/`.m4a` audio blobs. Do not deploy PostgreSQL, Qdrant/Weaviate, Redis, Kafka, or MinIO.

## Rationale

1. **Unified RAM Discipline:** On a 16 GB MacBook Air sharing unified memory across macOS, browser/IDE, and local MLX models (Whisper + 8B/14B LLM), avoiding always-on database/broker daemons keeps idle footprint at ~200 MB and prevents swap pressure.
2. **Scale Fit:** For one person, 5 years of transcripts is ~250,000 retrieval windows (<400 MB of 384-d embeddings). SQLite + FTS5 + `sqlite-vec` answers hybrid queries in <100 ms on Apple Silicon with zero network hops.
3. **Atomic Deletion, Portability & Mobile Mirroring:** Hard-deleting a recording across transcripts, FTS5, vectors, and memory spans happens in a single ACID transaction; the entire hub backs up cleanly with `sqlite3 .backup` + `restic`, migrates trivially to a future Mac mini by copying one directory, and shares the exact same SQLite engine with the iPhone offline search mirror.
4. **Zero Ops Overhead:** One user should not spend weekends managing Docker Compose stacks, upgrading database clusters, or debugging message brokers on a laptop.

## Consequences

- **Positive:** Minimal idle RAM (~200 MB), atomic cascading deletes, trivial `restic` backups, effortless open-format exports, and drop-in portability to a future Mac mini.
- **Negative:** Single-writer concurrency model (completely non-issue for one user + one sequential batch worker with WAL mode and `busy_timeout`).
