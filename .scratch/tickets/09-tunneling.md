## Parent

Spec: PocketServer v1 — self-hosted Minecraft Java servers on an Android phone (#1)

## What to build

Tunneling (ADR-0006): friends join by URL. CI builds a bionic aarch64 playit agent (cargo-ndk) and a bore client (Go), published to the project's release mirror; the catalog maps tunnel provider → asset → checksum; both binaries install through the acquisition pipeline. The tunnel provider is selectable per instance configuration: playit.gg primary (zero setup; MC Java tunnels auto-created on the free tier), Bore secondary/advanced (user-supplied server address; the public bore.pub relay carries an "unofficial, may be flaky" warning). Tunnel lifecycle runs alongside the instance in the foreground service — starts and stops with it, credentials/claim tokens stored with the instance's tunnel configuration. Demoable: enable the tunnel on a running server, copy the address, and a friend on another network joins and plays.

## Acceptance criteria

- [ ] CI builds the bionic aarch64 playit agent and bore client; artifacts publish to the project's release mirror.
- [ ] Catalog entries map each tunnel provider to its asset and checksum; both binaries install through the acquisition pipeline (no separate download path).
- [ ] Provider selection per tunnel configuration: playit.gg primary; Bore with a user-supplied server address as the advanced option.
- [ ] bore.pub usage surfaces the "unofficial, may be flaky" warning.
- [ ] Tunnel starts and stops alongside its instance in the foreground service; the exposed address is shown and copyable.
- [ ] Credentials/claim tokens persist with the instance's tunnel configuration; a restarted server keeps its address.
- [ ] Free-tier constraint accepted: generic manual TCP tunnels nag for Premium; Minecraft Java is whitelisted and unaffected.
- [ ] Device-verified: a player outside the host's network joins a tunneled running server.
- [ ] `dart analyze`/build/tests green.

## Blocked by

- #7 (foreground service hosts the supervisor)
