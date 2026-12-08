## Parent

Spec: PocketServer v1 — self-hosted Minecraft Java servers on an Android phone (#1)

## What to build

The instance lifecycle as a pure state machine (ADR-0008): states stopped / starting / running / crashed; commands (start, stop) and process events (ready line, exit, crash) as inputs. Crash surfacing captures exit code + last console lines and renders them as instance state. Each instance pins its runtime at creation; changing the pin requires the instance stopped (refusal otherwise). The device-truth ticket's ad-hoc process handling is refactored behind this machine — one supervisor path, now state-driven. Demoable: an instance list screen shows each instance's live state; stopping, killing, and force-crashing a test instance all render the correct state with crash diagnostics on the crashed path.

## Acceptance criteria

- [ ] State machine covers stopped / starting / running / crashed with commands (start, stop) and events (ready, exit, crash) as the only transitions.
- [ ] Crash captures exit code and the last console lines; the instance view renders them as state, not a hidden log.
- [ ] Runtime pin stored per instance; pin change while running is refused with an informative message (both paths tested).
- [ ] The device-truth ticket's process handling is refactored behind the state machine — no second, ad-hoc lifecycle path remains.
- [ ] Seam-3 tests green with a fake process spawner (no real JVM in tests): start→starting→running on ready; stop→stopped; nonzero exit→crashed with captured output; pin refusal.
- [ ] Minimal instance-list screen renders states live.

## Blocked by

- #5 (device truth: server runs on-device)
