# ADR-0007: Foreground service hosts the supervisor; servers survive app swipe

- Status: accepted
- Date: 2026-12-08
- Deciders: Unbinding

## Context

A hosting app whose server dies when the screen locks or the app is swiped away fails its core
promise. Android reclaims background app processes under memory pressure; a plain activity-held
child process does not survive that. The standard, policy-safe mechanism is a foreground service
with a persistent notification. At targetSdk 28 (ADR-0001) no foreground-service-type declaration
bureaucracy applies (that regime begins at API 34).

## Decision

1. While any server instance is running, the app holds a **foreground service** showing a
   persistent notification (instance name, status, players if cheaply available) with a
   **stop action**.
2. The **process supervisor lives in the service**; the UI talks to it over an in-app channel.
   One supervisor implementation, two entry points. Starting an instance starts the service;
   stopping the last instance stops it.
3. The service is implemented as a **thin native Android foreground service**, not via the
   `flutter_background_service` package: fewer indirection layers, and the package is stale with
   community-reported breakage on newer Android. The package is removed from pubspec (see the
   v1 scope table).
4. The existing battery-optimization exemption request remains, as a hardening measure on OEMs
   that ignore foreground-service priority.
5. Accepted limit: force-stop from system settings still kills everything — this is universal
   for third-party apps and is not surfaced as an error.

## Consequences

- Console streaming, command input, and instance lifecycle must be exposed over an app-internal
  channel (UI ↔ service), not direct method calls from widgets.
- Crashes of the service itself are supervisable (restart policy) — the server process is a child
  of the service, not of the activity.
- Wake-lock usage stays scoped to the service while an instance runs (revisit the unused
  `wakelock_plus` dependency there — likely replaced by a native wake lock in the service).

## Alternatives considered

- **Screen-bound server (no service):** rejected — guaranteed breakage in the primary use case.
- **flutter_background_service package:** rejected for the thin native service — stale upstream,
  Android 15 breakage reports, and the supervisor needs a shape the package does not dictate.

## Related

- ADR-0002 (supervisor model this service hosts), ADR-0001 (targetSdk 28 keeps FGS simple).
- Glossary: *Supervisor*, *Server instance*.
