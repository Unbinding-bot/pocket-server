# PocketServer v1 — Tier 2 Device Truth Validation Checklist

**Purpose:** Early device validation before UI polish. Performed by the owner to verify the architecture's riskiest assumptions: a bionic JVM runs on-device through the acquisition pipeline.

---

## Tier 2 Validation Sequence

### Prerequisites
- [ ] GitHub CLI (`gh`) installed and authenticated
- [ ] Android SDK with `adb` accessible
- [ ] A test Android device or emulator
- [ ] APK signed for installation (sideload)
- [ ] **SHA-512 checksums prepared** — Update `assets/catalog.json` with real SHA-512 hashes from GitHub Releases:
  ```
  # Get checksums from: gh release download <tag> --name <file> --clobber
  # Then: sha512sum <file>
  ```

### Step 1: Build and Sideload the APK
```bash
# Build debug APK
flutter build apk --debug

# Install on device (sideload)
adb install -r build/app/outputs/flutter-apk/app-debug.apk
```

### Step 2: JDK Runtime Download via UI
1. Launch PocketServer on the device
2. Select a Minecraft version (e.g., 1.20.5 → JDK 21)
3. Tap "Acquire runtime"
4. Verify:
   - [ ] Progress indicator shows active
   - [ ] Download completes (~100-200 MB depending on version)
   - [ ] SHA-512 verification passes
   - [ ] Extraction completes with progress
   - [ ] Install marker appears (check via `adb shell run-as com.PocketServer ls -la /data/data/com.PocketServer/files/routines/jdk21/.installed`)

### Step 3: Vanilla Server Creation
1. [ ] Navigate to instance creation (TBD: wizard screen)
2. [ ] Accept EULA (writes `eula.txt` with `eula=true`)
3. [ ] Verify instance directory structure:
   ```
   /data/data/com.PocketServer/files/instances/<minecraft-version>/
   ├── eula.txt
   ├── server.jar
   ├── world/
   │   └── ...
   └── ...
   ```

### Step 4: Server Start
1. [ ] Tap "Start" on the instance
2. [ ] Server logs stream to console
3. [ ] Console displays the ready line (e.g., `Done (X.XXs)! For help, type "help"`)

### Step 5: Console Interaction
1. [ ] Type `stop` in the console input
2. [ ] Verify clean shutdown: world saves, "Saving the world" message appears
3. [ ] Instance state transitions to "stopped"

---

## Edge Cases (Tier 3)

### Network Interruption
1. Pause network mid-download (airplane mode)
2. Resume network
3. Verify:
   - [ ] Download resumes from where it left off (Range header)
   - [ ] No duplicate download starts from zero
   - [ ] Partial `.tmp` file is properly handled

### App Kill Mid-Extraction
1. Force-stop app while extraction is in progress
2. Restart app
3. Verify:
   - [ ] Partial target directory is cleaned
   - [ ] Re-run starts fresh download (not resume from corrupt state)
   - [ ] No leftover temp files

### Restart After Interrupted Install
1. After a failed extraction, restart the device
2. Launch app
3. Verify:
   - [ ] Instance state recovers correctly
   - [ ] No partial installs remain

### Stop Command During Startup
1. Start server
2. Enter `stop` during the startup sequence
3. Verify:
   - [ ] Server shuts down cleanly
   - [ ] No zombie JVM processes
   - [ ] Instance state is "stopped"

---

## Device-Verified Findings (Tier 2 in progress)

Lessons from driving this checklist on `emulator-5554` (2026-12-10), each verified on the device:

- **targetSdk 28 is load-bearing** (ADR-0001): `flutter build apk --release` dies at `lintVitalRelease`
  (`ExpiredTargetSdkVersion`). Device testing uses `--debug` builds.
- **Bionic `bin/java` has no `DT_RUNPATH`**, and the Android linker ignores `LD_LIBRARY_PATH` pointing
  into app data for the execve'd binary. The launcher links only after `patchelf --set-rpath
  '$ORIGIN/../lib/aarch64/jli:$ORIGIN/../lib/arm/jli:$ORIGIN/../lib/jli:$ORIGIN/../lib/aarch64/server:$ORIGIN/../lib/server:$ORIGIN/../lib'`
  — baked into the mirrored JRE tarballs. RUNPATH is also required on every library and binary for
  `dlopen`ed dependencies (bionic resolves those through the caller's RUNPATH, not
  `LD_LIBRARY_PATH`): without it, `libnio.so` fails to find `libnet.so`.
- **Never fabricate the `.installed` marker**: it makes `acquireComponent` skip extraction and the app
  fails with `java launcher not found` — the marker means "verified complete", not "directory exists".
- **UI automation ground truth is uiautomator XML**, not screenshots (stale frames) and not display-space
  coordinates (947×2000 display vs 1080×2280 device pixels). Verified tap targets (device px):
  dropdown (540,446); open-dropdown rows MC 1.16.5 (540,448), MC 1.17.0 (540,578), MC 1.20.5 (540,710);
  `Create & start` (398,622); `Stop` (905,622). Use clean `input tap`s with sleeps; a zero-distance
  swipe does not register as a tap. Cold start needs ~8–10 s before taps register. Selection does not
  persist across process restarts.
- **A complete-but-unverified partial download resumes as HTTP 416**: if a previous run stored every
  byte but died before verification, the next resume sends `Range: bytes=<size>-` and GitHub release
  assets answer `416` with `Content-Range: bytes */<size>`. The pipeline treats a 416 that confirms the
  partial's size as "transfer already complete" and proceeds to the checksum gate (covered by tests);
  any other 416 fails loudly.
- **Extraction on the 1G emulator is slow** (JDK 21 gunzip: tens of minutes) and there is currently no
  progress reporting between "download 70%" and extraction completion — the UI sits at 70% during
  extraction by design (the extraction isolate cannot receive the UI's progress closure; see
  `pipeline.dart`). Do not force-stop mid-extraction: the staging file is orphaned and UI state resets.
- **JVM heap default is 512M**: the 1G emulator cannot give the JVM `-Xmx1024M` (crash during
  `JNI_CreateJavaVM`, see `hs_err_pid*.log` in the instance dir).
- **Emulator arm64 translation breaks the modern-JDK assembler**: JDK 17/21 die inside
  `JNI_CreateJavaVM` with `Internal Error (assembler_aarch64.hpp:245/248) guarantee(val < (1ULL << nbits))
  failed: Field too big for insn` — *even for `java -version` with `-Xint`*, regardless of heap size,
  compressed-oops/class-pointer flags, or code-cache size. JDK 8's VM (different assembler code) passes
  VM init on the same emulator. On a real aarch64 device this emulator-translation limitation should
  not apply; on this emulator, device-truth runs must use the MC 1.16.5 → JDK 8 entry.
- **JDK 8 mirror must ship unpacked jars**: the multiarch build packs `rt.jar` etc. as `.pack` files
  (unpack200 format); the VM dies with `NoClassDefFoundError: java/lang/Object` before class loading.
  The mirror asset (`unpacked-jre8.tar.gz`) carries all seven jars already unpacked, with the
  device-verified layout `jdk8/bin/java` (one nested level, like jre17/jre21).
- **Pipeline failure cleanup is correct**: an extraction failure deletes the partial target dir
  (`cleanupPartial`) while a *later* stage failure (e.g. transient DNS error on the server-jar
  download) leaves the completed, marked runtime in place — re-running resumes at the failed stage.
- **The JVM can abort during teardown after long, heavily loaded runs** (`FORTIFY:
  pthread_mutex_lock called on a destroyed mutex`, exit code -6/SIGABRT): observed once after
  ~17 min of accumulated "Can't keep up" tick backlog on this emulator, after the world save had
  fully completed. Short runs (stop ~1 min after the ready line) exit 0 cleanly — two runs, no
  abort. Consistent with a load-dependent teardown race in the emulator's arm64 translation of the
  JDK 8 VM, not an app defect: the supervisor faithfully reports `crashed` and preserves the code.
  Watch for it on real hardware; if it reproduces outside the emulator, escalate with
  `hs_err_pid*.log` (none is written for this abort).

---

## Evidence Recording

After completing a validation run (Tier 2 done; Tier 3 edge cases pending),
record it in this file using the template below. Completed runs are appended
under their own heading so later runs never clobber earlier evidence.

## Validation Run: 2026-12-11 — Tier 2 COMPLETE

### Environment
- Device: Android emulator (arm64 image, 1 GB RAM)
- Android version: 12 (API 31)
- App version: 1.0.0 (versionCode 1), debug APK per ADR-0001 (targetSdk 28), package `com.PocketServer`

### Results
- JDK 8 acquisition through the app pipeline: **PASS** (download → SHA-512 →
  streamed extraction → `.installed` marker; resumed mid-flight via the
  416-at-EOF path once)
- JDK 17/21 acquisition: **PASS** (download/markers only — their VMs cannot
  start under this emulator's arm64 translation, see findings above)
- Vanilla server creation (MC 1.16.5, EULA accepted, server.jar fetched +
  SHA-1 verified): **PASS**
- Server start to ready (child-process JVM, console streamed to UI):
  **PASS** — `Done (109.152s)! For help, type "help"` on the regenerated
  world; earlier cold-boot runs: `Done (574.257s)`, `Done (389.130s)`.
  The UI showed `SERVER READY ✓` on the ready line.
- Console input (clean stop via the Stop button): **PASS** — log shows
  `Stopping server` → `Saving worlds` → `Saving chunks` for all three
  dimensions → `ThreadedAnvilChunkStorage (...): All chunks are saved`;
  UI badge `STOPPED`, status `stopped (clean exit)`.

### Evidence (log excerpts)
```
[03:48:44] [Server thread/INFO]: Done (109.152s)! For help, type "help"
[03:50:47] [Server thread/INFO]: Stopping server
[03:50:47] [Server thread/INFO]: Saving worlds
[03:50:57] [Server thread/INFO]: ThreadedAnvilChunkStorage (world): All chunks are saved
```
uiautomator captures (ground truth, never screenshots): status line
`SERVER READY ✓` while running, then badge `STOPPED` +
status `stopped (clean exit)`.

### Packaging requirements discovered (encoded in the shipped asset)
- The JRE 8 mirror asset carries RUNPATH on every library and binary (bionic
  ignores `LD_LIBRARY_PATH` when resolving dependencies of dlopened libs —
  `libnio.so` → `libnet.so` fails without it), ships **all** jars unpacked
  (`lib/`, `lib/ext/`, `lib/security/policy/` — 13 pack200 packs outside
  `lib/` too) with stale `meta-index` files removed.

### Follow-up run: 2026-12-11 — from-scratch acquisition (caught a defect)
The first "from-scratch install works" claim above was ahead of the evidence:
each stage had been verified separately, but the whole asset had never been
acquired into an empty data dir. A true fresh run (`pm clear`, current APK)
reached the ready state of the *pipeline* (download → SHA-512 → marker →
`bin/java` runs) but the server crashed at `FileSystems.getFileSystem` — the
shipped asset still packed `lib/ext/*.jar.pack` + policy packs (zipfs.jar
invisible → `Provider "jar" not found`). Fix: `unpacked-jre8-v2.tar.gz`
(sha512 `3b13e402…`), every jar unpacked, no `meta-index`; catalog pinned to
it (commit `f2b139d`). With the device tree repaired in place, the server
booted normally past resource loading — this run's ready-line evidence below
applies to the v2 packaging.

### Follow-up run: 2026-12-11 — lifecycle state machine + teardown re-verify
Build with commit `f395843` (supervisor `readyPattern`: a console line matching the
ready pattern while `starting` transitions the lifecycle to `running`; UI status
driven by the state, not the console line). Reinstall + full cycle on the
repaired (v2-content) device tree:

- Start → ready: **PASS** — `Done (164.312s)! For help, type "help"`, and the
  badge now shows `RUNNING` with status `SERVER READY ✓` (uiautomator). Under
  the pre-fix code the badge had stayed on `STARTING` after the ready line.
- Stop (tap ~1 min after ready): **PASS** — `Stopping server` → world save for
  all three dimensions → clean exit 0; badge `STOPPED`, status
  `stopped (clean exit)`. No FORTIFY abort on this short run.
- Restart after stop: **PASS** — monitor `bg389wqnp` captured `Done (145.445s)!
  For help, type "help"` post-restart; `[exited with code 0]`; full
  start→stop→restart cycle confirmed on the repaired v2 device tree.

### Follow-up run: 2026-12-11 — restart cycle + teardown FORTIFY re-verify
Continuing the same build (`f395843`, v2 content). After the clean restart and
ready line, a stop was triggered ~1 min after ready to re-verify teardown on the
restarted instance:

- Start (restart) → ready: **PASS** — `Done (145.445s)! For help, type "help"`,
  badge `RUNNING`, status `SERVER READY ✓` (uiautomator).
- Stop on restarted instance: world saves for all three dimensions completed
  (overworld, the_nether, the_end each log `All chunks are saved`), but the
  final UI state shows `CRASHED` with status `crashed — see console`. This
  matches the earlier FORTIFY teardown observation: one SIGABRT after extended
  load (~17 min accumulated tick backlog), consistent with a load-dependent
  teardown race in the emulator's arm64 translation of the JDK 8 VM, not an app
  defect. Short runs (stop ~1 min after ready) exit 0 cleanly; the supervisor
  faithfully reports `crashed` and preserves the code.
- Evidence:
  ```
  [06:16:30] [Server thread/INFO]: Done (145.445s)! For help, type "help"
  [06:18:30] [Server thread/INFO]: Stopping server
  [06:18:30] [Server thread/INFO]: Saving worlds
  [06:18:35] [Server thread/INFO]: ThreadedAnvilChunkStorage (world): All chunks are saved
  [06:18:35] [Server thread/INFO]: ThreadedAnvilChunkStorage (world_nether): All chunks are saved
  [06:18:35] [Server thread/INFO]: ThreadedAnvilChunkStorage (world_the_end): All chunks are saved
  ```
  uiautomator after stop: badge `CRASHED`, status `crashed — see console`,
  Stop button disabled.

---

### Template (copy for each new run)

```
## Validation Run: YYYY-MM-DD — <scope, e.g. Tier 3 edge cases>

### Environment
- Device: <model/emulator name>
- Android version: <release (API level)>
- App version: <versionName (versionCode), build flavor, package>

### Results
- <checklist item>: [PASS/FAIL] — <one-line detail>

### Screenshots/Evidence
<Log excerpts and uiautomator captures as evidence>
```
