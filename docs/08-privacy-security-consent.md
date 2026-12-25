# 08 — Privacy, Security & Consent

A personal audio archive is one of the most sensitive datasets an individual can possess: it captures private thoughts, health details, financial discussions, family conversations, and third-party voices. Recollect treats **sole ownership by Harsha**, privacy, security, and consent as first-class architectural constraints.

Removing any third-party VM (such as Scarlett's Muse VM) eliminates an entire class of shared-host and external-operator trust risks: **every byte of audio and transcript lives exclusively on Harsha's own iPhone 16 Pro Max, Harsha's own MacBook Air M2, and Harsha's own client-side encrypted backups.**

---

## 1. Threat Model

| Threat Actor / Scenario | Risk Level | Primary Defenses |
| :--- | :--- | :--- |
| **Internet scanners / opportunistic network attackers** | High | **Zero public inbound ports.** `recollect-server` binds exclusively to `127.0.0.1` and the Tailscale interface (`tailscale serve` HTTPS); macOS Application Firewall blocks unsolicited inbound LAN/WAN connections. ([ADR-004](./adr/ADR-004-tailscale-zero-public-surface.md)) |
| **Lost or stolen MacBook Air M2** | High | **FileVault 2** full-disk encryption backed by Apple Silicon Secure Enclave + strong login password + Touch ID + short auto-lock timer + Find My remote wipe. Secrets (`restic` passphrase, device tokens) live in macOS Keychain. Offsite `restic` backups are client-side AES-256 encrypted. |
| **Lost or stolen iPhone 16 Pro Max** | Medium | iOS hardware encryption + Face ID/passcode + App-level biometric lock (`LAContext`) for playback/search. Local buffer files use `NSFileProtectionCompleteUntilFirstUserAuthentication` (required for background recording when locked) and auto-evict 48 hours after verified Mac sync. Remote device token revocation on Mac CLI. |
| **Untrusted browser tab or local macOS process** | Medium | Strict `Origin`/CORS allowlist (only `localhost` and `harsha-mba.<tailnet>.ts.net`), CSRF protection, per-device Bearer token auth, and standard macOS user-account filesystem permissions (`0700` on `~/Library/Application Support/Recollect/`). |
| **Accidental recording of private / non-consented moments** | High | Explicit capture modes, persistent orange mic indicator + Live Activity, geofenced auto-pause, instant Lock Screen **"Forget last 5m / 15m"** panic button, and cascading hard delete with `PRAGMA secure_delete = ON`. |
| **Third-party AI vendor data retention / training** | Medium | **100% local-first default.** Both `mlx-whisper` and local 8B/14B MLX LLM run entirely on Harsha's MacBook Air M2. Zero audio or transcript leaves Harsha's hardware unless he explicitly enables `cloud_allowed` on a specific session. |
| **Self-inflicted misremembering (AI hallucination)** | High | Strict epistemic separation (Tier 0/1 vs Tier 2), mandatory verbatim evidence spans, and one-tap audio verification. |

---

## 2. Consent & Ethical Posture

Recording conversations involving other people carries both ethical obligations and legal risk (jurisdictions vary between one-party consent and all-party consent, and workplace/NDA policies often prohibit unconsented recording regardless of local statute).

Recollect bakes consent into the product architecture:

1. **Default-Solo Capture:** Mode A (Quick Voice Notes) captures only Harsha's own voice—zero third-party consent friction.
2. **Explicit Session Consent Tagging:** Starting Mode B (Session Recording) prompts a lightweight one-tap state: `Solo` or `With Others (Consented)`. A subtle reminder banner (*"Confirm everyone present knows recording is active"*) is displayed on `With Others`.
3. **Visible Recording State:** Never disguise or hide recording. iOS enforces the orange mic indicator, and Recollect pairs it with a clear Lock Screen Live Activity.
4. **Geofenced & Scheduled Quiet Zones (Ambient Mode):** If Ambient Mode is used, Harsha defines exclusion geofences (e.g., medical clinics, private rooms, specific offices) and quiet-hour schedules where capture automatically suspends.
5. **No Covert Third-Party Voiceprint Database:** Diarization uses ephemeral per-session labels (`Speaker A`, `Speaker B`) rather than building a biometric voice database of friends or colleagues.
6. **Instant Retroactive Redaction:** If someone asks *"Hey, please don't record this"* or Harsha realizes a sensitive moment was captured, one tap on **"Forget last 15 min"** immediately wipes the audio locally and queues a hard-delete command to the Mac.

---

## 3. Security Architecture

### 3.1 Network & Authentication
- **Transport:** Harsha's personal Tailscale WireGuard mesh (end-to-end ChaCha20-Poly1305 encryption) + HTTPS via Tailscale MagicDNS TLS certificates (`https://harsha-mba.<tailnet>.ts.net`). When iPhone and MacBook are on the same home Wi-Fi, Tailscale automatically establishes a direct peer-to-peer LAN tunnel (zero relay hops, full Wi-Fi speed).
- **Defense-in-Depth Auth:**
  1. Tailscale ACL restricts access to the Recollect port on `harsha-mba` strictly to Harsha's own devices (`tag:harsha-phone`, `tag:harsha-mac`).
  2. Application layer verifies both the Tailscale identity header (via `tailscale serve`) **and** a per-device 256-bit Bearer token stored in iOS Keychain / macOS Keychain.
  3. Tokens can be revoked individually via Mac CLI (`recollect auth revoke iphone-16pm`) in seconds if the iPhone is lost.

### 3.2 Encryption at Rest
- **MacBook Air M2:** **FileVault 2** enabled on the boot APFS volume (mandatory prerequisite in Phase 1 setup), protecting `~/Library/Application Support/Recollect/` with directory mode `0700`. Optional extra layer: store Recollect inside a dedicated FileVault/APFS encrypted sparsebundle if Harsha wants a separate vault lock distinct from macOS login.
- **iPhone 16 Pro Max:**
  - Active recording buffer: `NSFileProtectionCompleteUntilFirstUserAuthentication` so background recording continues smoothly while the phone is locked.
  - Offline search mirror & app UI: protected by `NSFileProtectionComplete` (encrypted when locked) and gated by Face ID / Passcode (`LAContext`).
- **Offsite Backups:** `restic` repository encrypted with a strong high-entropy passphrase stored in macOS Keychain and Harsha's password manager (never stored on the backup destination).

### 3.3 Secret & Log Hygiene
- Application logs (`~/Library/Logs/Recollect/`) **never** print transcript text, extracted claims, quotes, or query strings—only opaque IDs (`chunk_id`, `session_id`, `job_id`), durations, and error codes.
- Crash reports / telemetry are strictly disabled or local-only.

---

## 4. Retention & Lifecycle Policy

Harsha controls retention independently for raw audio vs. transcripts via `policy.toml`:

| Policy Lever | Recommended Default | Rationale |
| :--- | :--- | :--- |
| **Voice Notes & Explicit Sessions (Tier 0 Audio)** | Keep indefinitely (backed up via `restic`) | Small footprint (~10–15 MB/hr); highest personal value; enables future ASR re-processing. |
| **Ambient Mode Audio (Tier 0 Audio)** | Auto-prune raw audio after **90 days** (keep Tier 1 transcripts + bookmarked/confirmed clips indefinitely) | Dramatically shrinks Mac SSD footprint and privacy blast radius while preserving searchable history and pinned moments. |
| **Discarded Silence Chunks** | Deleted immediately on iPhone | Zero storage, zero bandwidth. |
| **macOS Time Machine** | **Explicitly excluded** (`tmutil addexclusion`) | Prevents Time Machine local/external snapshots from resurrecting hard-deleted sensitive audio. |
| **Offsite `restic` Snapshots** | Keep 14 daily + 4 weekly (configurable; manual immediate prune after sensitive deletes) | Balances disaster recovery against right-to-be-forgotten deletion semantics. |
| **Audit Tombstones** | Keep minimal ID + timestamp indefinitely | Proves deletion occurred without retaining any sensitive content. |
