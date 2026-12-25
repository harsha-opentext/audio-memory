# ADR-004: Zero Public Attack Surface via Tailscale Private Mesh

- **Status:** Accepted
- **Date:** 2026-12-25
- **Context:** Personal audio archives are extraordinarily sensitive; exposing a self-hosted API to the public internet invites credential stuffing, zero-day exploits, and scraping.

## Decision

Expose **zero public inbound ports** on the Linux VM. Bind `recollect-server` exclusively to the Tailscale interface (`tailscale serve` HTTPS with MagicDNS certificates), enforce Tailscale ACLs limiting access to Harsha's personal devices, and require a secondary per-device 256-bit Bearer token stored in iOS/macOS Keychain.

## Rationale

1. **Dramatic Risk Reduction:** Eliminates the entire class of public internet scanning, reverse-proxy CVEs, and login brute-force attacks.
2. **Seamless Mobile Sync:** Tailscale runs natively on iOS and macOS, handles NAT traversal automatically across home Wi-Fi, office networks, and cellular, and provides automatic TLS certificates without public DNS or Let's Encrypt port-80 exposure.
3. **Zero Cost:** Tailscale's personal plan is free for 1 user and up to 100 devices.

## Consequences

- **Positive:** Strong defense-in-depth (WireGuard + TLS + Tailscale ACL + per-device revocable token) with near-zero networking maintenance.
- **Negative:** Harsha's iPhone and MacBook must keep Tailscale enabled to sync or query (already standard practice for self-hosted personal infrastructure; offline capture buffers locally up to 10 GB regardless).
