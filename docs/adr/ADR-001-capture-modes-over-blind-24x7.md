# ADR-001: Tiered Capture Modes Over Blind 24/7 Ambient Recording

- **Status:** Accepted
- **Date:** 2026-12-25
- **Context:** The initial concept imagines Harsha's iPhone recording continuously through the day.

## Decision

Recollect will treat **Intentional Capture** (Mode A: Action Button Quick Voice Notes; Mode B: Explicit Consented Sessions) as the primary daily workflow, and implement **Bounded Ambient Capture** (Mode C: rolling 5-minute buffer with on-device VAD silence discard, geofenced quiet zones, and Lock Screen "Forget last N min" redaction) as an opt-in mode gated by Phase 0 battery and acoustic validation experiments.

## Rationale

1. **iOS Platform Reality:** Background recording triggers a permanent orange microphone indicator and is interrupted by every phone/WhatsApp/Zoom call, Camera launch, and Siri invocation.
2. **Acoustic Reality:** Pocket/bag audio has high fabric noise and low speech-to-noise ratio, causing high WER and Whisper hallucinations.
3. **Consent & Social Risk:** Unbounded passive recording of coworkers, friends, and bystanders carries legal risk (two-party consent rules / NDAs) and social friction.
4. **Value Density:** Short intentional voice notes and consented meetings deliver the majority of actionable personal memory at <10% of the battery, storage, and compute cost.

## Consequences

- **Positive:** High transcript accuracy, near-zero consent risk in default usage, low iPhone battery drain, and immediate utility in Phase 1.
- **Negative:** Requires Harsha to build a lightweight habit of pressing the Action Button or starting a session (mitigated by <300 ms Action Button launch and Live Activity controls).
