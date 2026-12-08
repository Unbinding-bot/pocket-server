# ADR-0009: Validation contract — three tiers, device truth is explicit

- Status: accepted
- Date: 2026-12-08
- Deciders: Unbinding

## Decision

"Done" is defined as **Tier 1 + Tier 2**, with Tier 3 making Tier 2 repeatable:

1. **Tier 1 — machine-verifiable (produced during implementation):**
   - `dart analyze` → 0 errors
   - `flutter build apk --debug` → exit 0
   - `flutter test` → green, minimum coverage: version catalog mapping, acquisition pipeline
     against a small fixture archive, instance lifecycle state machine
   - Structural greps: native JNI launcher absent, no full-archive byte decoding, no dead
     upstream URLs
2. **Tier 2 — device truth (performed by the owner, deliberately early — before UI work is
   built on top):** sideload APK → bionic JDK runtime download → create vanilla server → start →
   console prints the server's ready line. This tests the architecture's riskiest assumption
   (a bionic JVM runs on-device through the acquisition pipeline).
3. **Tier 3 — checklist:** `docs/testing-checklist.md` records the Tier-2 steps plus edge cases
   (network interruption mid-download, app kill mid-extraction, restart, stop command), so the
   device test is repeatable and not oral tradition.

## Consequences

- Implementation work ends with Tier-1 evidence attached; the owner runs Tier 2 from the
  checklist. Neither tier alone is "done."
- The checklist is written early enough that Tier 2 can run before the wizard/UI polish exists
  (a minimal start path is part of the plan, not an afterthought).

## Related

- All ADRs 0001–0008 define what is being validated; this ADR defines what "validated" means.
