## Parent

Spec: PocketServer v1 — self-hosted Minecraft Java servers on an Android phone (#1)

## What to build

The single acquisition pipeline (ADR-0004/0005): every downloadable component goes stream-download (progress events, HTTP Range resume) → free-disk-space check → SHA-512 gate against the catalog → entry-by-entry streamed extraction on a background isolate with bounded buffers → tar mode bits applied as written → install marker on completion. A completed install is detected by its marker, never by directory presence; a failed/interrupted extraction cleans its partial target and can re-run. Demoable: from a debug surface, pick a catalog entry and watch it download with live progress, resume after a killed connection, and land as a registered install — verified by marker, then re-run idempotently.

## Acceptance criteria

- [ ] One pipeline serves every downloadable component; no component-specific download path exists (JDK runtimes now; tunnel binaries in #10 ride the same code).
- [ ] Download streams to disk with progress events; a killed connection resumes via HTTP Range rather than restarting from zero.
- [ ] Free-disk-space check runs before download starts; refusal is informative.
- [ ] SHA-512 gate: checksum match proceeds; mismatch deletes the file and fails loudly (both cases tested).
- [ ] Extraction runs on a background isolate with bounded buffers; the UI stays responsive during a multi-minute extract (fixture-scale).
- [ ] Extracted files carry the archive's mode bits; the executable bit on `bin/java` comes from the tar, not a chmod heuristic (structural grep: no full-archive byte decoding).
- [ ] Install marker written on completion; completed installs detected by marker; interrupted installs clean their partial directory and re-run cleanly.
- [ ] Seam-2 tests green against a small local fixture archive: download+progress, checksum positive/negative, extraction+mode bits, marker detection, idempotent re-run, cleanup after interruption.

## Blocked by

- #3 (version catalog)
