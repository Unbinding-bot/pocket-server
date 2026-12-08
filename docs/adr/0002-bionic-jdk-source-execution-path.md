# ADR-0002: Bionic JDK from the Shiraishi-Arata fork, executed from app storage

- Status: accepted
- Date: 2026-12-08
- Deciders: Unbinding
- Confirmed by user: 2026-12-08 (child-process supervisor approved after full explanation)

## Context

Stock Adoptium/Temurin Linux aarch64 JDKs are glibc-linked and cannot `dlopen` or execve under
Android's bionic linker. The original PojavLauncher JDK build repo
(`PojavLauncherTeam/android-openjdk-build-multiarch`) was archived May 2025; the maintained fork
`Shiraishi-Arata/android-openjdk-build-multiarch` (branch `feat/jdk21_update`) continues bionic
aarch64 builds for JDK 8/17/21. Under ADR-0001 (targetSdk 28) executing downloaded binaries from
app storage is permitted.

## Decision

1. **Consume, don't build:** use the fork's published bionic aarch64 JDK release assets as the
   runtime source for the runtime matrix (ADR-0003); mirror them to this project's own GitHub
   Releases so download URLs are stable and under the project's control.
2. **Execution path:** launch the JVM as a child process (`execve` of `bin/java` — the
   bionic `java` launcher binary) from app storage, NOT by `dlopen`-ing `libjvm.so` into the app
   process. A child process isolates crashes from the app, allows multiple server instances, and
   avoids in-process JVM lifecycle complexity. The existing native `dlopen libjli.so` launcher
   (native_launcher.cpp) is retired.
3. **Integrity:** every runtime download verifies SHA-512 against a checksum recorded in the
   version catalog before extraction begins.
4. If the fork disappears or stalls, the fallback is building our own JDKs with the fork's
   scripts in CI — the mirror keeps the app agnostic to which produced the assets.

## Consequences

- The C++ `native_launcher.cpp` JNI launcher and its Kotlin bridge are deleted (they exist to
  dlopen glibc libjli, which is unsalvageable for glibc JDKs and unnecessary for bionic ones).
- stdout/stderr capture moves from `System.setOut` tricks to real child-process pipes
  (`Process.start` stream capture or a pty wrapper).
- Removing the JNI launcher removes the UI-thread JVM-launch hazard (ADR on threading will cover
  process supervision) and the glibc dlopen failure class entirely.

## Alternatives considered

- **glibc Temurin + compatibility layer (bionilux-style):** rejected — stacks an experimental
  loader on top of an unsupported execution model; every Pojav-class project converged on
  bionic-native builds.
- **Own bionic builds from day one:** deferred — unnecessary build infrastructure until the fork
  actually stalls.

## Related

- ADR-0001 (targetSdk 28 makes this legal), ADR-0003 (runtime matrix consuming these builds).
- Glossary: *Bionic JDK*, *Runtime download*, *Runtime pin*.
