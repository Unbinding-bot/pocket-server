# ADR-0004: Pure runtime download — no JRE bundled in the APK

- Status: accepted
- Date: 2026-12-08
- Deciders: Unbinding
- Supersedes: the bundled-runtime alternative of ADR-0002 §Alternatives (now decided, not deferred)

## Context

The runtime matrix (ADR-0003) needs JDK 8, 17, and 21 available. Three placement models exist:
download all at runtime, bundle some in the APK, or bundle one and download the rest. A bundled
JRE couples JDK patch releases to app releases and bloats the APK; a hybrid keeps two acquisition
code paths alive simultaneously.

## Decision

All JDK runtimes are **downloaded at runtime** from the project's GitHub Releases mirror (per
ADR-0002), on first use of a matrix entry, and cached under app storage until the user deletes
them. Consequences accepted:

- The APK stays small; JDK updates (security patches, new matrix entries) ship as catalog/mirror
  changes, never as app releases.
- First-run of each JDK major pays one ~100-200 MB download + streamed extraction; the UI must
  make this visible and resumable.
- Exactly one acquisition code path exists: stream-download → hash-verify → streamed-extract →
  runtime-registered. It serves every matrix entry.
- The downloader must be resumable or retry-safe (mobile networks), verify SHA-512 before
  extraction, and check free disk space before starting.

## Alternatives considered

- **Bundle Java 21 in APK, download 8/17:** rejected — two code paths, APK +60 MB, JDK patches
  tied to app releases.
- **Bundle all runtimes:** rejected — multi-hundred-MB APK.

## Related

- ADR-0001 (enables download+exec from app storage), ADR-0002 (mirror + integrity),
  ADR-0003 (matrix and per-instance pins).
- Glossary: *Runtime download*, *Runtime matrix*, *Runtime pin*.
