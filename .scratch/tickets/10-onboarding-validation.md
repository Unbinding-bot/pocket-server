## Parent

Spec: PocketServer v1 — self-hosted Minecraft Java servers on an Android phone (#1)

## What to build

Onboarding and the validation close-out (ADR-0009). First-run flow guides the new host through enabling "install unknown apps", storage permissions, and the battery-optimization exemption — sideloading becomes guided rather than cryptic. The Tier-3 checklist (`docs/testing-checklist.md`) records the Tier-2 device steps plus edge cases (network interruption mid-download, app kill mid-extraction, restart, stop command), making device truth repeatable rather than oral tradition. Final Tier-1 sweep across the whole app. Demoable: a fresh device goes from APK install to a running, tunneled server following only in-app guidance; the checklist reruns the same path verifiably.

## Acceptance criteria

- [ ] First-run onboarding: enable-unknown-apps guidance, storage permissions, battery-optimization exemption — each asked at the moment it's needed, not all at once.
- [ ] `docs/testing-checklist.md` written: Tier-2 steps plus the edge cases (network interruption mid-download, app kill mid-extraction, restart, stop command).
- [ ] Checklist validated by re-running it once on device.
- [ ] CI runs the structural-grep script from #2 on every push.
- [ ] Full Tier-1 sweep: `dart analyze` 0 errors, debug build exit 0, full test suite green.
- [ ] First-run-to-server path walked once end to end on a fresh device: install → onboard → create → start → tunnel address reachable.

## Blocked by

- #8 (creation wizard), #9 (runtime matrix management + world backup), #10 (tunneling)
