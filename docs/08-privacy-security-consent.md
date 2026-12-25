# 08 — Privacy, Security & Consent

A personal audio archive is one of the most sensitive datasets an individual can possess: it captures private thoughts, health details, financial discussions, family conversations, and third-party voices. Recollect treats privacy, security, and consent as first-class architectural constraints, not afterthoughts.

---

## 1. Threat Model

| Threat Actor / Scenario | Risk Level | Primary Defenses |
| :--- | :--- | :--- |
| **Internet scanners / opportunistic attackers** | High | **Zero public inbound ports.** API and Web UI bind exclusively to the Tailscale interface (`100.x.y.z`); host firewall (`ufw`/`nftables`) drops all public traffic. ([ADR-004](./adr/ADR-004-tailscale-zero-public-surface.md)) |
| **VPS / Cloud host compromise or disk snapshot theft** | High | LUKS2 full-volume encryption for `/var/lib/recollect` (unlock key supplied via SSH dropbear/manual unlock or remote key broker on reboot, never stored unencrypted on the root disk). Offsite `restic` backups are client-side AES-256 encrypted before leaving the VM. |
| **Lost or stolen iPhone 16 Pro Max** | Medium | iOS hardware encryption + Face ID/passcode + App-level biometric lock for playback/search. Local buffer files use `NSFileProtectionCompleteUntilFirstUserAuthentication` (required for background recording when locked) and auto-evict 48 hours after verified VM sync. Remote device token revocation on VM. |
| **Accidental recording of private / non-consented moments** | High | Explicit capture modes, persistent orange mic indicator + Live Activity, geofenced auto-pause, instant Lock Screen **"Forget last 5m / 15m"** panic button, and cascading hard delete with `PRAGMA secure_delete = ON`. |
| **Third-party AI vendor data retention / training** | Medium | **100% local-first default.** Neither audio nor transcripts leave Harsha's VM/MacBook unless Harsha explicitly enables `cloud_allowed` on a specific session or mode. |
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
6. **Instant Retroactive Redaction:** If someone asks *"Hey, please don't record this"* or Harsha realizes a sensitive moment was captured, one tap on **"Forget last 15 min"** immediately wipes the audio locally and propagates a hard-delete command to the VM.

---

## 3. Security Architecture

### 3.1 Network & Authentication
- **Transport:** Tailscale WireGuard mesh (end-to-end ChaCha20-Poly1305 encryption) + HTTPS via Tailscale MagicDNS TLS certificates (`https://recollect.<tailnet>.ts.net`).
- **Defense-in-Depth Auth:**
  1. Tailscale ACL restricts access to port `443` on the Recollect VM strictly to Harsha's personal Tailscale user/devices (`tag:harsha-phone`, `tag:harsha-mac`).
  2. Application layer verifies both the Tailscale identity header (when fronted by `tailscale serve`) **and** a per-device 256-bit Bearer token stored in iOS Keychain (and macOS Keychain for the future M2 worker).
  3. Tokens can be revoked individually on the VM CLI (`recollect auth revoke iphone-16pm`) in seconds if a device is lost.

### 3.2 Encryption at Rest
- **Linux VM:** Dedicated LUKS2 encrypted volume mounted at `/var/lib/recollect`. Because a reboot requires unlocking the LUKS volume (manual SSH unlock via Tailscale or `dropbear-initramfs`), an attacker who steals a cold disk snapshot from the VPS provider gets only ciphertext. *Operational trade-off:* VM reboots require a 10-second manual unlock by Harsha (acceptable for a single-user personal vault; alerts via push/email if the VM reboots and awaits unlock).
- **iPhone 16 Pro Max:**
  - Active recording buffer: `NSFileProtectionCompleteUntilFirstUserAuthentication` so background recording continues smoothly while the phone is locked.
  - Completed/synced metadata cache & app UI: gated by Face ID / Passcode (`LAContext`).
- **Offsite Backups:** `restic` repository encrypted with a strong high-entropy passphrase stored in Harsha's password manager (never stored on the backup destination).

### 3.3 Secret & Log Hygiene
- Application logs **never** print transcript text, extracted claims, quotes, or query strings—only opaque IDs (`chunk_id`, `session_id`, `job_id`), durations, and error codes.
- Crash reports / telemetry are strictly disabled or local-only.

---

## 4. Retention & Lifecycle Policy

Harsha controls retention independently for raw audio vs. transcripts via `policy.toml`:

| Policy Lever | Recommended Default | Rationale |
| :--- | :--- | :--- |
| **Voice Notes & Explicit Sessions (Tier 0 Audio)** | Keep indefinitely (backed up) | Small footprint (~10–15 MB/hr); highest personal value; enables future ASR re-processing. |
| **Ambient Mode Audio (Tier 0 Audio)** | Auto-prune raw audio after **90 days** (keep Tier 1 transcripts + bookmarked/confirmed clips indefinitely) | Dramatically shrinks long-term storage and privacy blast radius while preserving searchable history and pinned moments. |
| **Discarded Silence Chunks** | Deleted immediately on iPhone | Zero storage, zero bandwidth. |
| **Offsite `restic` Snapshots** | Keep 14 daily + 4 weekly (configurable; manual immediate prune after sensitive deletes) | Balances disaster recovery against right-to-be-forgotten deletion semantics. |
| **Audit Tombstones** | Keep minimal ID + timestamp indefinitely | Proves deletion occurred without retaining any sensitive content. |
