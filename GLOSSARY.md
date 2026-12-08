# Glossary

Canonical vocabulary for PocketServer. Terms are domain concepts only — no implementation
details, no file paths. Decisions live in `docs/adr/`.

## Runtime & execution

**Bionic JDK**
An OpenJDK build cross-compiled against Android's bionic libc, so the JVM runs natively on
Android. Distinct from a stock Linux (glibc) JDK, which cannot load under Android's linker.

**Runtime download**
The model where the app fetches the JDK (and tunnel binary) from a release server on first run,
rather than shipping it inside the APK. Enabled by ADR-0001.

**Runtime matrix**
The set of JDK major versions the app can install side by side (e.g., Java 8, 17, 21), each
matching the requirement of a Minecraft generation. A server instance pins one runtime from the
matrix; runtimes are downloaded on demand, not preinstalled.

**Runtime pin**
The binding between a server instance and one specific JDK major version, chosen at instance
creation and changeable only with a restart.

**Acquisition pipeline**
The single path by which any downloadable component (a JDK runtime today) reaches executable
state on the host: stream-download → checksum-verify → streamed-extract → register. Resumable,
idempotent, memory-bounded (ADR-0004/0005).

**Install marker**
A small file written after a component's extraction completes, used to detect a complete
install — as opposed to inferring it from a directory existing.

**W^X / noexec**
Android's security policy that forbids executing binary code from app-writable storage for apps
targeting Android 10+. Under ADR-0001 the app avoids this by targeting an older API level.

**Server instance**
One Minecraft Java Edition server: its working directory (world, config, jars), its lifecycle
state (stopped / starting / running / crashed), and the JVM process that runs it. The core
domain object of the app.

**Supervisor**
The app's role relative to a running server: it starts the JVM as a child process, streams its
console output, feeds it commands, and records its exit. The app never runs the JVM inside
itself (ADR-0002); it always supervises from outside. The supervisor lives in the foreground
service; the UI reaches it through an app-internal channel (ADR-0007).

**Foreground service**
The Android service class that hosts the supervisor while any instance runs, showing a
persistent notification so the system leaves the server alone (ADR-0007).

**Host**
The Android device running PocketServer — as opposed to *Player*, a remote user connecting
through a tunnel or LAN.

## Tunneling

**Tunnel**
A relay service that exposes the host's server port to the public internet without port
forwarding. v1 ships playit.gg as the primary provider and Bore as a secondary/advanced option
(ADR-0006).

**Tunnel provider**
The service a tunnel uses (playit.gg or a user-supplied Bore server). Selectable per tunnel
configuration, stored alongside the server instance it exposes.

**Playit agent / Bore client**
The vendor binary that establishes the tunnel from the host device to the tunnel service —
built for bionic by this project, distributed through the same mirror and acquisition pipeline
as JDK runtimes.

## Persistence & sync

**Floating Host**
The planned "same world, different host" model: a world's authoritative copy lives in cloud
storage (Google Drive), any host can check it out, run sessions, and push changes back.
Deferred to v2 (ADR-0008); requires its own ADR before implementation.

**World**
The persisted game state directory of a server instance (region files, level.dat, player data).
The unit of backup and (later) Floating Host sync.

## Distribution

**Sideload**
Installing the APK directly (e.g., from GitHub Releases) rather than through an app store.
The v1 distribution channel per ADR-0001.
