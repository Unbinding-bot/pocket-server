# ADR-0006: Tunneling — playit.gg primary (self-built bionic agent), Bore secondary

- Status: accepted
- Date: 2026-12-08
- Deciders: Unbinding

## Context

A Minecraft server on a phone is unreachable from the internet without a tunnel (carrier NAT, no
port forwarding). The original playit download URL 404s (asset renamed upstream) and the
upstream agent is glibc-linked — unusable on Android as shipped. Alternatives evaluated: Bore
(TCP-only, MIT, official Termux package proves bionic viability; free public server bore.pub has
recurring outages and abuse congestion), Cloudflare Tunnel (requires every player to run
cloudflared/Modflared plus a domain — dead end for "friend joins by URL"), FRP (requires a VPS —
not free).

## Decision

1. **playit.gg is the v1 primary tunnel.** Rationale: zero setup for hosts and players (MC Java
   tunnels are auto-created on the free tier; 4 ports / 2 agents; no hard bandwidth cap).
2. The app ships its **own bionic aarch64 build of the playit agent**, cross-compiled with
   cargo-ndk in CI and published to the same GitHub Releases mirror as the JDK runtimes,
   acquired through the same acquisition pipeline (ADR-0004/0005). Upstream asset renames stop
   mattering.
3. **Bore is the secondary/advanced option:** an in-app tunnel-provider toggle supporting
   user-supplied Bore servers (self-hosted = fully free and reliable). The client is one Go
   binary built for bionic. bore.pub remains usable but carries an "unofficial, may be flaky"
   warning in the UI.
4. Free-tier constraint accepted: generic manual TCP tunnels nag for Premium; Minecraft Java is
   whitelisted and unaffected.

## Consequences

- Two binaries (playit agent, bore client) join the runtime matrix's mirror and manifest;
  version catalog entries map tunnel provider → asset → checksum.
- A Rust CI job exists to maintain the playit bionic build; if playit's agent architecture drifts
  (the 1.x playitd/playit-cli split), the catalog absorbs the change.
- Tunnel lifecycle (start/stop alongside server instance, credential/claim-token storage) is
  scoped in the background-service decision (ADR-0008).

## Alternatives considered

- **Bore primary via bore.pub:** zero build cost, but player experience rides on a volunteer-run
  public server with documented reliability issues.
- **Cloudflare Tunnel:** rejected — every player needs a client or a mod.
- **FRP:** rejected — requires a paid VPS, contradicting "free."

## Related

- ADR-0004/0005 (mirror + acquisition pipeline reused for tunnel binaries).
- Glossary: *Tunnel*, *Playit agent / Bore client*, *Host*.
