# 11: Onboarding — first-run permissions walkthrough

**What to build:** The first-run experience from the spec's "Onboarding and permissions" section: a guided walkthrough that checks and requests, at the moment each is needed, the three sideload prerequisites — "install unknown apps" guidance, storage permission, and the battery-optimization exemption. Each step shows its current state (granted / needs action / skipped) and can be revisited from a status card on the shell home screen. The skeleton screen from T1 becomes this home screen: after onboarding it summarizes readiness (all three granted = ready for the creation wizard) instead of showing "v1 skeleton". Demoable: a fresh app install walks through onboarding, each Android permission prompt appears at the right moment, and the home card reflects the granted state after re-open.

**Blocked by:**
- #02 (baseline skeleton) — the shell this builds on
- #04 (device truth) NOT required, but onboarding should land before #07 (creation wizard) so first-run users never hit the wizard unprepared.

**Tracker:** GitHub issue #12 (`Unbinding-bot/pocket-server`)

**Status:** ready-for-agent

- [ ] First-run detection: onboarding shows automatically once (fresh install), never re-shows after completion unless a prerequisite is later revoked.
- [ ] Step 1 — install-unknown-apps: guidance screen for the sideload source; deep-links to the system settings page; state refreshes on return.
- [ ] Step 2 — storage permission: requested via permission_handler at the moment of need (not at app start).
- [ ] Step 3 — battery-optimization exemption: requested via permission_handler; the spec's "requested at the right moment" is honored (explained before the system dialog).
- [ ] Each step renders three states: granted, needs action, skipped — and the home readiness card sums them up.
- [ ] Onboarding can be re-opened from the home screen status card.
- [ ] Widget test covers the three-state rendering and the readiness summary; no platform channels in tests (permissions state injected through a seam).
- [ ] Tier 1 green: `dart analyze` 0 errors, `flutter build apk --debug` exit 0, `flutter test` green, structural checks pass.
