# Recollect iOS

Native Swift / SwiftUI iOS companion app for **Recollect** (v1.1 Mac-First Architecture), built with Apple's **Liquid Glass** design language (iOS 26 native `.glassEffect` with graceful iOS 18+ `.ultraThinMaterial` fallback) and zero third-party package dependencies.

## Architecture Alignment

- **Capture Modes (`ADR-001`):** Quick Voice Note (Action Button / App Intent), Explicit Session (with `Solo` vs `With Others (Consented)` toggle, bookmarks, and Lock Screen Live Activity), and opt-in Bounded Ambient Buffer with on-device VAD silence discard.
- **Crash-Safe Rolling Chunker:** `AVAudioEngine` 16 kHz mono capture into 5-minute AAC-LC 32 kbps `.m4a` chunks with a 2.0-second PCM overlap ring buffer, 10-second flush checkpoints, `.partial` launch recovery, and `AVAudioSession` call/route interruption handling.
- **Mac-First Private Sync (`ADR-004`, `ADR-005`):** Opportunistic store-and-forward sync over Tailscale HTTPS to Harsha's **MacBook Air M2** (`PUT /v1/chunks/{id}`, `POST /v1/sessions/{id}/complete`, `DELETE /v1/chunks/range`, `GET /v1/sync/delta`). Buffers up to 10 GB locally when the Mac is asleep.
- **Offline Read-Only Search Mirror (`ADR-002`, `ADR-003`):** Local SQLite FTS5 mirror (`recollect_mirror.sqlite3`) synced from the Mac so lexical search and Tier 2 memory browsing work offline on iPhone even when the MacBook is closed.
- **Privacy & Security:** `KeychainStore` 256-bit Bearer token, `LAContext` Face ID lock, `PRAGMA secure_delete = ON`, instant **"Forget last 5m / 15m"** redaction, and 48-hour local audio eviction after verified sync.

## Getting Started (MacBook Air M2)

1. Open `Recollect.xcodeproj` in Xcode 26+ (or regenerate with `xcodegen generate` using `project.yml`).
2. Under **Signing & Capabilities** for both `Recollect` and `RecollectWidgets`, select your Apple Developer Team and update the bundle identifier prefix if needed (`com.harsha.recollect`).
3. Ensure App Group `group.com.harsha.recollect` is enabled on both targets so the Live Activity and Action Button intents share live capture state.
4. Build and run on your iPhone 16 Pro Max (or Simulator).
5. In **Settings → Mac Hub**, enter your MacBook Air M2 Tailscale URL (e.g. `https://harsha-mba.<tailnet>.ts.net`) and paste your per-device Bearer token—or tap **Load Sample Archive** to explore the Liquid Glass Timeline, Ask, and Triage views immediately.

## End-to-End Tests

### Default Suite (Fast — runs on ⌘U and CI)

Run the deterministic unit & full-stack simulated Mac Hub protocol E2E suite on your MacBook Air M2:

```bash
./scripts/run_tests.sh
```

Or press **⌘U** in Xcode using the shared `Recollect` scheme and default `Recollect.xctestplan`.
- **`RecollectTests` (enabled by default):** In-process `MockMacHubURLProtocol` tests covering capture→sync→mirror→offline search, laptop-sleep store-and-forward, 201/200/409 idempotency, Voice Note fast path, "Forget last 5m" offline redaction + Mac flush, server tombstone cascade + provenance invariant, Tier 1 transcript edit overlays, Tier 2 adjudication/retraction, 3-label Q&A + abstention, VAD silence gating, crash `.partial` recovery, and 10 GB LRU eviction.
- **`RecollectUITests` (disabled by default):** Excluded from `Recollect.xctestplan` so UI automation never slows down local `⌘U` runs or per-commit checks.

### End-to-End UI Automation (Manual Only — Disabled by Default)

Full Simulator XCUITest suites live under `RecollectUITests/` (built on a Page Object / Robot harness in `Support/` with isolated `--uitesting` SQLite state and automatic failure screenshots):
- `CaptureAndConsentUITests.swift` — capture modes, `With Others (Consented)` consent banner, Forget Last 5m confirmation, bookmark idle guard, quick tags.
- `TimelineAndDeletionUITests.swift` — empty state → sample archive, Tier 1 transcript edit overlay preserving immutable raw ASR, permanent hard-delete cascade across Timeline and Ask.
- `AskOfflineSearchUITests.swift` — offline MacBook Air indicator, FTS5 hit cards, zero-result abstention.
- `TriageWorkflowUITests.swift` — confirm/retract adjudication, Confirmed filter, All Caught Up state.
- `SettingsAndAccessibilityUITests.swift` — Bounded Ambient Mode C opt-in toggle and Mac Hub URL persistence.

Run UI automation manually via any of three entry points:
1. **CLI script (saves `.xcresult` under `build/ui-automation-results/`):**
   ```bash
   ./scripts/run_ui_automation.sh
   # Optional single-suite filter:
   ./scripts/run_ui_automation.sh RecollectUITests/CaptureAndConsentUITests
   ```
2. **Xcode:** Select the `Recollect` scheme → Test Plan → **`RecollectUIAutomation`**, then run **⌘U**.
3. **GitHub Actions:** Trigger `.github/workflows/ios-ui-automation.yml` manually via **Actions → iOS UI Automation (Manual Only) → Run workflow** (`workflow_dispatch` only; never runs on push or pull request).

CI:iOS Build workflow runs tests with code coveragereporting enabled.
