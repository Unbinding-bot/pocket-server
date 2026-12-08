# ADR-0001: Sideload-only distribution at targetSdk 28

- Status: accepted
- Date: 2026-12-08
- Deciders: Unbinding

## Context

PocketServer must execute a JVM and (in v1+) a tunnel binary on-device. Since Android 10
(targetSdk 29+), SELinux W^X policy forbids `execve()` and executable `dlopen` of files in
app-writable storage for apps targeting 29 or higher. Play Store distribution forces targetSdk 35
on current toolchains, making the restriction unbreakable. Sideloaded APKs may keep targetSdk 28,
whose SELinux domain (`untrusted_app_27`) retains data-directory exec permissions — the model
PojavLauncher has shipped for years.

## Decision

Distribute exclusively via GitHub Releases (and equivalent direct-download channels). Keep
`targetSdkVersion` pinned at 28. Consequences accepted:

- The JVM may be **downloaded at first run** into app storage and executed from there; the JDK is
  versioned server-side (GitHub Releases of the bionic JDK build), not inside the APK.
- No Play Store policy surface: the app is never submitted, so MANAGE_EXTERNAL_STORAGE policy and
  Play review do not apply (permissions are still governed by Android itself).
- Users must enable "install unknown apps"; the app should surface clear onboarding for that.
- If Play distribution is ever revisited, ADR-0002 (JDK bundling via jniLibs) becomes mandatory
  and this ADR must be superseded.

## Alternatives considered

- **Play Store + bundled bionic JDK in jniLibs (~60-120 MB APK, JDK updates require app
  releases):** rejected for v1 — review friction, policy risk, and slow JDK iteration for a hobby
  project.
- **Both channels:** rejected — pays both costs simultaneously.

## Related

- ADR-0002 (JDK acquisition & execution architecture) depends on this decision.
- ADR-0003 (multi-version JDK runtime matrix) refines the runtime-download model: multiple JDK
  major versions are offered simultaneously, selected per server instance.
- Glossary: *Bionic JDK*, *Runtime download*, *W^X / noexec*, *Runtime matrix*.
