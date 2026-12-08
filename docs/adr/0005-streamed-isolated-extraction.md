# ADR-0005: Streamed, isolate-based archive extraction with integrity gating

- Status: accepted
- Date: 2026-12-08
- Deciders: Unbinding

## Context

The current downloader decodes the entire JDK tar.gz in memory
(`readAsBytes` → `GZipDecoder.decodeBytes` → `TarDecoder.decodeBytes`), peaking near or above
1 GB for a ~190 MB archive — unreliable on phone heaps — and blocks the UI isolate during
decompression. It also loses tar permission bits (files are re-chmodded by path heuristic) and
performs no integrity or disk-space checks.

## Decision

The acquisition pipeline (one path per ADR-0004) is:

1. **Download:** streamed to disk with progress events; **resumable** via HTTP Range requests;
   free-disk-space check before start.
2. **Integrity gate:** SHA-512 of the downloaded file compared against the catalog checksum
   **before** extraction; mismatch = delete and fail loudly.
3. **Extraction:** entry-by-entry through `InputFileStream`/stream decoders with bounded buffers
   (peak RAM: single-digit MB regardless of archive size), executed on a **background isolate**,
   reporting per-entry progress back to the UI.
4. **Permissions:** apply the tar entry's mode bits as files are written (the executable bit on
   `bin/java` et al. comes from the archive, not a path heuristic).
5. **Idempotency:** a failed/interrupted extraction cleans its partial target directory and can
   be re-run; a completed install is detected by a marker file, not by directory presence
   (the current `directoryExists` heuristic is what let the corrupted install go unnoticed).

## Package version

Stay on `archive` v3.x for v1 (stream APIs known-good); migration to v4 (renamed stream APIs) is
a deferred item, tracked, not blocking.

## Alternatives considered

- **Main-isolate streaming:** rejected — visible jank during multi-minute extraction on
  mid-range devices.
- **Parallel chunked decompression:** rejected — gzip is not seekable; complexity without user
  value.

## Related

- ADR-0002 (integrity gate belongs to the mirror pipeline), ADR-0004 (single acquisition path).
- Glossary: *Runtime download*, *Runtime matrix*.
