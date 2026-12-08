## Parent

Spec: PocketServer v1 — self-hosted Minecraft Java servers on an Android phone (#1)

## What to build

The version catalog: the data-driven map from Minecraft version → required JDK major → mirror asset → SHA-512 checksum (ADR-0003). It covers all supported Minecraft generations (Java 8 for 1.16.5-and-older, Java 17 for 1.17–1.20.4, Java 21 for 1.20.5+), loads from an app-bundled catalog file, and can refresh from a same-schema remote file at the project's GitHub Releases (bundled stays authoritative when the remote is absent or invalid — the trust shape the spec's Further Notes settled). Demoable: given a Minecraft version, the app (or a test) resolves the exact runtime it must install and the checksummed asset to fetch.

**Verification:** This ticket is verified by Tier-1 acceptance (build exit 0, emulator launch with PID confirmed) and by running the catalog mapping test on device (unknown version handling, checksum validation).

## Acceptance criteria

- [ ] Catalog maps every supported Minecraft version to its required JDK major per ADR-0003's generation table.
- [ ] Each catalog entry carries the mirror asset reference and its SHA-512 checksum.
- [ ] Adding a JDK major is a catalog edit only — no code change (validated by test).
- [ ] Remote update: a same-schema file fetches, validates, and replaces the in-memory catalog; invalid/absent remote falls back to bundled.
- [ ] Unknown Minecraft versions fail with an informative error (the app can name the closest supported generation).
- [x] Seam-1 unit tests green: mapping correctness, schema validation, remote-fallback behavior — no I/O in the mapping tests.

## Blocked by

- #01 (baseline skeleton)
