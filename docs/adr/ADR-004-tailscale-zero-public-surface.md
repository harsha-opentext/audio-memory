# ADR-004: Zero Public Attack Surface via Tailscale Private Mesh

- **Status:** Accepted (Updated v1.1 for Mac-First Hub)
- **Date:** 2026-12-25
- **Context:** Personal audio archives are extraordinarily sensitive; exposing a self-hosted API on a home router or public internet invites port scanning, credential stuffing, and zero-day exploits.

## Decision

Expose **zero public inbound ports** on Harsha's MacBook Air M2 (and no router port-forwarding). Bind `recollect-server` exclusively to `127.0.0.1` and the Tailscale interface (`tailscale serve` HTTPS with MagicDNS certificates), enforce Tailscale ACLs limiting access to Harsha's personal devices, and require a secondary per-device 256-bit Bearer token stored in iOS/macOS Keychain.

## Rationale

1. **Dramatic Risk Reduction:** Eliminates public internet exposure, home router port-forwarding, dynamic DNS, and reverse-proxy CVE surface.
2. **Seamless LAN + Remote Sync:** Tailscale runs natively on iOS and macOS, automatically establishes direct peer-to-peer LAN connections when iPhone and MacBook share home Wi-Fi (full Wi-Fi speed, zero relay), handles NAT traversal when traveling, and provides automatic TLS certificates without public DNS.
3. **Zero Cost & Zero External Server:** Tailscale's personal plan is free for 1 user and up to 100 devices, and connects Harsha's iPhone directly to Harsha's Mac without any third-party VPS.

## Consequences

- **Positive:** Strong defense-in-depth (WireGuard + TLS + Tailscale ACL + per-device revocable token) with near-zero networking maintenance and fast direct-LAN transfers at home.
- **Negative:** Harsha's iPhone and MacBook must keep Tailscale enabled to sync or query remotely (offline capture buffers locally up to 10 GB and the offline iPhone search mirror works regardless).
