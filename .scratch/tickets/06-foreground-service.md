## Parent

Spec: PocketServer v1 — self-hosted Minecraft Java servers on an Android phone (#1)

## What to build

The supervisor moves into a thin native Android foreground service (ADR-0007) — not `flutter_background_service`. While any instance runs, the app holds the service with a persistent notification (instance name, status, stop action). The server process becomes a child of the service, so it survives app swipe and screen lock; the UI talks to it over an app-internal channel — one supervisor implementation, two entry points. Starting an instance starts the service; stopping the last instance stops it. Wake lock is native, scoped to the service while an instance runs. Force-stop from system settings still kills everything (universal Android limit, not surfaced as an error). Demoable: start a server, swipe the app away, join from another device and play; the notification shows status and its stop action works; reopening the app reconnects to the live console.

## Acceptance criteria

- [ ] Thin native foreground service hosts the supervisor; the server process is a child of the service, not the activity.
- [ ] Server survives app swipe-away and screen lock (verified on device).
- [ ] Persistent notification shows instance name and status, with a working stop action.
- [ ] UI↔service app-internal channel carries console streaming, command input, and lifecycle commands; the service channel is the only path (no direct widget→process calls remain).
- [ ] Starting the first instance starts the service; stopping the last instance stops it (and removes the notification).
- [ ] Native wake lock held by the service while an instance runs; released when none do.
- [ ] Battery-optimization exemption request remains (hardening on OEMs that ignore FGS priority).
- [ ] `dart analyze`/build/tests green; channel message shapes covered where the lifecycle tests touch them.

## Blocked by

- #6 (instance lifecycle state machine)
