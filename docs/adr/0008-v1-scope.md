# ADR-0008: v1 scope — what ships, what is deferred, what is cut

- Status: accepted
- Date: 2026-12-08
- Deciders: Unbinding

## Decision

### Ships in v1

| Capability | Notes |
|---|---|
| Multi-version runtime matrix (JDK 8/17/21) | ADR-0003; on-demand install, per-instance pins |
| Server instances: create / start / stop, live console, command input | Core product; child-process supervisor (ADR-0002) in a foreground service (ADR-0007) |
| Server creation wizard | MC version → suggested runtime → server type (vanilla only in v1) → done |
| Tunneling: playit.gg primary, Bore (user-supplied server) advanced | ADR-0006 |
| Crash/signal surfacing | Exit code + last console lines rendered as instance state |
| World backup (thin) | zip instance dir to shared storage; one screen |
| Storage layout simplified | One app dir for runtimes, one for instances; the 3-location discovery/exec-probe registry is retired (superseded in part by ADR-0001's exec model) |

### Deferred (planned, not v1)

- **Plugin/mod import** (`file_picker` stays installed; wire in v1.1 — trivial once instances
  exist; SAF picking works at targetSdk 28).
- **Google Drive sync / Floating Host → v2, not cut.** User priority. Deferred because it is the
  largest unwritten subsystem: OAuth rewrite (google_sign_in 7.x), Drive quota/latency on mobile,
  and world-sync conflict semantics (authoritative copy, checkout/push model per the Glossary).
  A dedicated ADR will precede implementation. The three Drive packages are removed from pubspec
  now (dead weight) and re-added with the v2 ADR.

### Cut

- `google_sign_in`, `googleapis`, `googleapis_auth`, `process_run`,
  `flutter_background_service` (replaced by thin native foreground service, ADR-0007),
  `wakelock_plus` (native wake lock in the service), `provider` (state flows from the
  service channel; introduce Riverpod consciously if UI state grows).
- The C++/JNI native launcher (ADR-0002) and the 3-location storage registry.
- Kept: `http`, `archive` (v3, ADR-0005), `file_picker`, `shared_preferences`,
  `google_fonts`, `path_provider`, `permission_handler`.
- Added 2026-12-09: `material_ui` — Flutter 3.50's SDK Material library
  (`package:flutter/material.dart`) is deprecated in favor of this package
  (analyzer: `deprecated_member_use` after 3.47.0-0.0.pre). Same design system,
  maintained out-of-tree; kept set grows by one, nothing else changes.

## Consequences

- pubspec shrinks by 7 packages; the analyzer's unused-dependency surface clears.
- v2 planning starts from the Drive/Floating Host ADR, with the checkout/push world model as its
  central open question.

## Related

- ADR-0001 through ADR-0007; Glossary (*Floating Host*, *World*, *Server instance*).
