## Parent

Spec: PocketServer v1 — self-hosted Minecraft Java servers on an Android phone (#1)

## What to build

The repo baseline is reset to match the ADRs before any new architecture lands: the packages ADR-0008 cuts are removed, the JNI native launcher ADR-0002 retires is deleted, the spike-era UI and services that the re-architecture replaces are cleared out, and `targetSdkVersion` is explicitly pinned at 28 per ADR-0001. What remains is a minimal app shell that builds green — the floor every later ticket stands on. Demoable: the app builds, analyzes clean, launches to a placeholder screen, and the ADR-0009 structural-grep checks run as a script and pass.

## Acceptance criteria

- [ ] The seven packages named for removal in ADR-0008 are gone from dependencies and the analyzer reports no unused-dependency surface.
- [ ] The C++/JNI native launcher — its native source, Kotlin bridge, and CMake wiring — is deleted; no dlopen-of-libjli path remains (structural grep passes).
- [ ] Spike-era code the re-architecture replaces (the in-memory downloader, the 3-location storage/exec-probe registry, the Java-test screen) is removed or reduced to what the skeleton needs.
- [ ] `targetSdkVersion` is pinned at 28 explicitly, with a comment citing ADR-0001.
- [ ] `dart analyze` reports 0 errors; `flutter build apk --debug` exits 0; `flutter test` runs green (trivially acceptable at this point).
- [ ] The structural-grep checks from ADR-0009 (native JNI launcher absent, no full-archive byte decoding, no dead upstream URLs) exist as a runnable script later tickets and CI reuse.
- [ ] The app launches on device or emulator to a minimal shell.

## Blocked by

None (can start immediately).
