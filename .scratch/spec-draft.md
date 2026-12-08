# Spec: PocketServer v1 — self-hosted Minecraft Java servers on an Android phone

## Problem Statement

Running a Minecraft Java Edition server today requires a PC (or a paid VPS), a JDK, port forwarding or a tunnel, and console access — a stack most players don't have. Players who want a small persistent world with friends are locked out. Existing "server on phone" attempts break because stock glibc JDKs cannot execute under Android's linker, Android's W^X policy blocks executing downloaded binaries for apps targeting newer API levels, and any server that dies when the screen locks fails the core promise of hosting.

The person hosting from a phone needs: a JVM that actually runs on Android, a way to get it onto the device, tunnels that friends can join by URL, and a server that keeps running when they switch apps.

## Solution

PocketServer is a Flutter Android app that creates and supervises real Minecraft Java server instances on-device. It downloads bionic-linked JDK runtimes (Java 8/17/21) on demand from the project's own release mirror, executes each server as a child process of a foreground service (so servers survive app swipe), streams the console into the app with live command input, and exposes the server to friends through a tunnel (playit.gg primary, user-supplied Bore secondary). It is distributed by sideload from GitHub Releases, deliberately keeping the Android exec permission that makes the whole design possible.

## User Stories

1. As a host, I want to create a server instance by picking a Minecraft version, so that I don't need to know anything about JDKs or jar files.
2. As a host, I want the app to suggest the correct Java runtime for the Minecraft version I picked, so that my server launches with a compatible JVM.
3. As a host, I want runtime downloads to show progress and be resumable, so that a dropped mobile connection doesn't restart a 200 MB download from zero.
4. As a host, I want to see which runtimes are installed and how much disk each uses, so that I can manage limited phone storage.
5. As a host, I want to delete a runtime that no instance pins, so that I can reclaim space.
6. As a host, I want to be told when a runtime download failed verification (checksum mismatch), so that I don't extract a corrupt archive.
7. As a host, I want a warning when free disk space is too low before a download starts, so that extraction doesn't fail halfway and leave junk.
8. As a host, I want to start a server instance with one tap, so that hosting doesn't require terminal commands.
9. As a host, I want to stop a server instance cleanly, so that the world saves before shutdown.
10. As a host, I want a live console view of the running server, so that I can watch startup, joins, and errors as they happen.
11. As a host, I want to type server commands (say, whitelist, op) into the console, so that I can manage the server without SSH.
12. As a host, I want my server to keep running when I swipe the app away or lock the screen, so that my friends' world doesn't vanish mid-session.
13. As a host, I want a persistent notification with the instance name, status, and a stop action while a server runs, so that Android keeps the server alive and I can stop it from anywhere.
14. As a host, I want a crashed server to show its exit code and last console lines as the instance state, so that I can understand what happened without reading logs files elsewhere.
15. As a host, I want to pin a Java runtime to an instance, so that I control exactly which JVM my server uses.
16. As a host, I want the app to refuse changing a pinned runtime while the instance is running, so that a live server isn't yanked onto a different JVM.
17. As a host, I want to accept the Minecraft EULA from within the creation wizard, so that the server doesn't stall on first start.
18. As a host, I want to create a vanilla server of any supported Minecraft version, so that "all possible versions" is real, not a marketing line.
19. As a host, I want to join my own server from the same device or another device on LAN, so that I can test before inviting friends.
20. As a host, I want to enable a tunnel (playit.gg) with one tap, so that friends can join by URL without port forwarding.
21. As a host, I want the tunnel to start and stop alongside the server instance, so that I don't pay for ports when the server is down.
22. As an advanced host, I want to point the app at my own Bore server, so that I have a fully free, self-hosted tunnel option.
23. As a host connecting via Bore public server, I want a clear "unofficial, may be flaky" warning, so that I know flakiness is the free relay, not the app.
24. As a host, I want the app to obtain the tunnel binary and JDK runtimes from the same trusted mirror, so that every executable component has one integrity story.
25. As a host, I want onboarding that walks me through enabling "install unknown apps", so that sideloading is guided rather than cryptic.
26. As a host, I want the battery-optimization exemption requested at the right moment, so that OEM process killers don't murder my server.
27. As a host, I want to zip a world to shared storage in one action, so that I have a backup before risky experiments.
28. As a host, I want to see the list of instances with their state (stopped / starting / running / crashed), so that I know what's live at a glance.
29. As a host, I want app updates to never bundle or force-update runtimes, so that runtime fixes arrive independent of app releases.
30. As a host, I want the first run of each JDK major to tell me it's ~100-200 MB before it starts, so that I'm not surprised on metered data.
31. As a player, I want to join by a single address copied from the host, so that playing is as easy as any public server.
32. As a player, I want the tunnel address to stay stable across host restarts, so that I don't re-add the server every session.
33. As the owner, I want device truth (real install, real server, real tunnel) validated early in development, so that architectural risk is retired before UI polish.
34. As the owner, I want a repeatable device-test checklist, so that validation isn't oral tradition.

## Implementation Decisions

**Distribution and exec model (ADR-0001, ADR-0002).** Sideload-only via GitHub Releases; `targetSdkVersion` pinned at 28 (keeps the `untrusted_app_27` SELinux exec domain). The JVM runs as a child process — `execve` of the bionic `java` launcher from app storage — never `dlopen`-ed into the app process. The existing C++/JNI native launcher and its Kotlin bridge are deleted; stdout/stderr capture moves to real child-process pipes. Play Store distribution would force jniLibs bundling and supersede this ADR; not pursued in v1.

**Runtime source (ADR-0002).** Bionic aarch64 JDK builds come from the Shiraishi-Arata fork of the PojavLauncher OpenJDK build repo, mirrored to the project's own GitHub Releases so URLs are stable and project-controlled. Every asset has a SHA-512 checksum in the version catalog. If the fork stalls, the fallback is building our own JDKs with its scripts in CI; the mirror abstracts the app from that.

**Runtime matrix and pins (ADR-0003).** The app supports multiple JDK majors side by side (initially 8, 17, 21), each in its own directory, installed on demand. Each server instance pins one runtime at creation (auto-suggested from the Minecraft version); changing the pin requires the instance to be stopped. The matrix is data-driven: a version catalog (shipped with the app, remotely updatable) maps Minecraft version → required JDK major → mirror asset → checksum. Adding a JDK major is a catalog edit, not an app release. Storage UI shows installed runtimes and sizes; deletion is blocked while any instance pins the runtime.

**Single acquisition pipeline (ADR-0004, ADR-0005).** Every downloadable component (JDK runtimes, tunnel binaries) flows through exactly one pipeline: streamed download (with progress events and HTTP Range resumability) → free-disk-space check → SHA-512 verification against the catalog (mismatch = delete and fail loudly) → entry-by-entry streamed extraction on a background isolate with bounded buffers (peak RAM single-digit MB) → tar mode bits applied as files are written (the executable bit on `bin/java` comes from the archive, not a `chmod` heuristic) → install marker written on completion. A completed install is detected by its install marker, never by directory presence. A failed/interrupted extraction cleans its partial target directory and can be re-run. The current in-memory decode (reads the whole ~190 MB archive into a ~1 GB spike) and the `directoryExists` install heuristic are both retired. The `archive` package stays on v3.x for v1 (stream APIs known-good); v4 migration is tracked, deferred.

**No bundled runtime (ADR-0004).** The APK contains no JRE. First use of each matrix entry pays one ~100-200 MB download, surfaced in the UI before it starts. JDK patch releases ship as catalog/mirror changes, never app releases.

**Tunneling (ADR-0006).** playit.gg is the v1 primary: zero setup for hosts and players, MC Java tunnels auto-created on the free tier. The app ships its own bionic aarch64 build of the playit agent (cross-compiled with cargo-ndk in CI) and a Bore client (one Go binary), both published to the same mirror and acquired through the same pipeline; the version catalog maps tunnel provider → asset → checksum. Bore is the secondary/advanced option with a user-supplied server address; the public bore.pub relay carries an "unofficial, may be flaky" warning. Tunnel lifecycle (start/stop alongside the instance, credential/claim-token storage) lives in the background-service design.

**Supervision and lifecycle (ADR-0002, ADR-0007).** While any instance is running, the app holds a thin native Android foreground service (not `flutter_background_service`) with a persistent notification (instance name, status, stop action). The process supervisor lives in the service; the UI talks to it over an app-internal channel — one supervisor implementation, two entry points. Starting an instance starts the service; stopping the last instance stops it. The server process is a child of the service, so crashes of the service itself are supervisable (restart policy). Instance state is a small state machine: stopped / starting / running / crashed. Crash surfacing renders exit code + last console lines as instance state. Wake-lock usage is native, scoped to the service while an instance runs. Force-stop from system settings kills everything; that universal Android limit is not surfaced as an error.

**Instances and storage layout (ADR-0008).** One app directory for runtimes, one for instances. Each server instance owns its working directory (world, config, jars), its state, and its JVM process. The old 3-location discovery/exec-probe storage registry is retired in favor of this fixed layout. Server creation is a wizard: MC version → suggested runtime → server type (vanilla only in v1) → EULA acceptance → done.

**World backup (ADR-0008).** Thin: zip the instance's world directory to shared storage; one screen. No scheduling, no differential backups in v1.

**Dependency changes (ADR-0008).** Removed: `google_sign_in`, `googleapis`, `googleapis_auth`, `process_run`, `flutter_background_service` (replaced by the thin native service), `wakelock_plus` (native wake lock), `provider` (state flows from the service channel; Riverpod introduced consciously if UI state grows). Kept: `http`, `archive` (v3), `file_picker` (stays for v1.1 mod import), `shared_preferences`, `google_fonts`, `path_provider`, `permission_handler`.

**Drive sync / Floating Host (ADR-0008).** Deferred to v2, not cut. It requires its own ADR (OAuth rewrite for google_sign_in 7.x, Drive quota/latency, and the authoritative-copy checkout/push world-sync model) before implementation. Drive packages are removed from pubspec now and re-added with the v2 ADR.

**Onboarding and permissions.** First-run flow covers: enable "install unknown apps" guidance, storage permissions, and the battery-optimization exemption request (kept as OEM hardening). At targetSdk 28 there is no foreground-service-type declaration bureaucracy (that regime begins at API 34).

## Testing Decisions

**Good tests observe external behavior at the seam, not implementation details.** We test what a component promises — "a catalog entry maps this Minecraft version to this JDK major and this checksummed asset", "a corrupt archive is rejected and the partial target cleaned", "a start command on a stopped instance yields starting then running; a nonzero exit yields crashed with captured output" — never how the bytes got there. No test asserts on internal method call sequences or private state.

**Three seams, all named by ADR-0009's Tier 1:**

1. **Version catalog** — pure mapping unit tests: Minecraft version → JDK major → mirror asset → checksum; unknown versions fail informatively; catalog schema validates. No I/O.
2. **Acquisition pipeline** — one seam: catalog entry + fixture archive → installed, marker-registered runtime. Tests run against a small local fixture archive (not GitHub): streamed download with progress, SHA-512 gate (positive and negative case), streamed extraction preserving mode bits, install-marker detection, idempotent re-run, interrupted-extraction cleanup, free-disk-space refusal.
3. **Instance lifecycle state machine** — pure state machine tests with a fake process spawner (no real JVM in tests): start/stop transitions, crash path capturing exit code and last console lines, pin-change refusal while running, service stop when the last instance stops.

UI is not directly unit-tested in v1: it sits behind the app-internal channel protocol (ADR-0007), and the protocol's message shapes are the testable surface if regressions appear. Widget tests stay minimal.

**Prior art.** The repo has no test directory yet — the current code is a spike (`main.dart` is a Java-download test screen; services are singletons wired directly to UI dialogs). Tests land with the re-architecture, not retrofitted onto the spike; `flutter_test` and the fixture-archive approach are the established pattern going forward.

**Validation contract (ADR-0009).** Done = Tier 1 + Tier 2. Tier 1 (machine-verifiable, produced during implementation): `dart analyze` 0 errors, `flutter build apk --debug` exit 0, `flutter test` green with the three seams covered, structural greps (native JNI launcher absent, no full-archive byte decoding, no dead upstream URLs). Tier 2 (device truth, performed by the owner, deliberately early — before UI work builds on it): sideload APK → bionic JDK runtime download → create vanilla server → start → console prints the server's ready line. Tier 3: a `docs/testing-checklist.md` records the Tier-2 steps plus edge cases (network interruption mid-download, app kill mid-extraction, restart, stop command), written early enough that Tier 2 runs before the wizard/UI polish exists.

## Out of Scope

- **Google Drive sync / Floating Host** — v2, with its own ADR before implementation (checkout/push world model is the central open question).
- **Plugin/mod import** — deferred to v1.1 (trivial once instances exist; `file_picker` stays installed).
- **Server types beyond vanilla** — Forge/Paper/etc. come later; the wizard scaffolds for them but v1 creates vanilla only.
- **Play Store distribution** — deliberately out (ADR-0001).
- **Scheduled/differential backups** — v1 backup is a single manual zip action.
- **Multiple simultaneous instances** — supported architecturally (one supervisor, per-instance processes), but the v1 UI optimizes for the single-instance flow; no multi-instance dashboard.
- **Custom JVM flags / server.properties editors** — file-based config editing is possible but no dedicated UI in v1.
- **iOS** — the Flutter project retains its iOS scaffold; no iOS support is claimed or tested in v1 (the entire exec model is Android-specific).

## Further Notes

- The current code is a proof-of-spike: `main.dart` is a two-button Java-download test screen, and every service is a singleton reached directly from widgets. The spec describes the target architecture; the migration is destructive (JNI launcher deleted, downloader rewritten, storage registry retired, pubspec shrunk) rather than incremental.
- Recent commit history ("extraction attemt fix", "download java fix") shows the spike fighting exactly the failure mode ADR-0005 retires — the in-memory decode. The ADR is the settled answer; extraction work should start from the streamed-isolate design, not from fixing the spike's decoder.
- The version catalog's remote-update mechanism (ADR-0003 point 4) needs a concrete shape (URL, signature/trust model) — recommended to settle in the catalog implementation ticket, defaulting to "catalog shipped with app is authoritative; remote update is a plain fetch of a same-schema file from the project's GitHub Releases with SHA-512 pinned per release."
- Tier 2's early device-truth run is the schedule's forcing function: the minimal start path (no wizard) is part of the plan, not an afterthought.
- worktree note: repo working tree is dirty across the Android layer (manifests, gradle, MainActivity) — pre-ADR state; the re-architecture lands on top of a commit of that baseline or a clean discard, decided at implementation start.
