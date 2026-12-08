# ADR-0003: Multi-version JDK runtime matrix with on-demand install

- Status: accepted
- Date: 2026-12-08
- Deciders: Unbinding

## Context

Minecraft Java generations require different JDK majors: 1.16.5 and older → Java 8,
1.17–1.20.4 → Java 17, 1.20.5+ → Java 21. Supporting "all possible versions" of Minecraft is a
non-negotiable product requirement, so the app cannot ship a single JDK, and a runtime choice
made once at app level would block whole Minecraft generations.

Under ADR-0001 (sideload at targetSdk 28) the app may download and execute runtimes in app
storage, so runtimes need not be bundled.

## Decision

1. Maintain a **runtime matrix**: the app can hold multiple bionic JDK majors side by side
   (initially 8, 17, 21), each under its own directory, downloadable on demand.
2. Each **server instance pins one runtime** (a *runtime pin*) at creation, auto-suggested from
   the Minecraft version the user selects; changing it requires stopping the instance.
3. Runtimes are consumed from the Shiraishi-Arata `android-openjdk-build-multiarch` bionic builds
   (ADR-0002), mirrored to the project's own GitHub Releases; every download is size-checked and
   hash-verified before extraction.
4. The matrix is data-driven: a version catalog shipped with the app (and updatable remotely)
   maps Minecraft version → required JDK major → mirror asset. Adding a JDK major is a catalog
   edit, not an app release.
5. App storage budget: the app must show installed runtimes and their disk usage, and allow
   deleting a runtime not pinned by any instance.

## Consequences

- The downloader/extraction pipeline (ADR on extraction) runs per runtime, not once — idempotent,
  resumable installs matter.
- Storage on device can reach ~3 runtimes × 200 MB extracted; acceptable for the audience, but
  surfaced in the UI.
- The runtime-launcher native path must accept a `javaHome` parameter per invocation (it already
  does) — no compile-time coupling to one JDK.

## Alternatives considered

- **Single JDK 21 for everything:** rejected — older Minecraft (1.8–1.16) breaks on Java 21
  (class-file version, removed APIs); the multi-version requirement is non-negotiable.
- **Bundle all runtimes in the APK:** rejected — >500 MB APK and every patch release becomes an
  app release.

## Related

- ADR-0001 (enables runtime download), ADR-0002 (bionic JDK source and execution path).
- Glossary: *Runtime matrix*, *Runtime pin*, *Bionic JDK*, *Server instance*.
