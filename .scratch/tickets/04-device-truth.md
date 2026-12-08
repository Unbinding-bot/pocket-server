## Parent

Spec: PocketServer v1 — self-hosted Minecraft Java servers on an Android phone (#1)

## What to build

**The tracer bullet.** A real Minecraft Java server runs on a real phone, end to end. One bionic JDK runtime is mirrored to the project's GitHub Releases; a vanilla server jar is acquired through the same acquisition pipeline (catalog entry for the server jar itself); EULA is accepted (written to the instance's eula.txt); the JVM launches as a child process — `execve` of the bionic `java` launcher, never dlopen; the console streams live into a minimal screen and an input field sends commands (`stop` shuts the server down cleanly). This is Tier 2 from ADR-0009, performed deliberately early: sideload → runtime download → create instance → start → console prints the server's ready line. Demoable: the owner runs the device-truth sequence and watches a friend-ready server boot on their phone.

## Acceptance criteria

- [ ] One bionic JDK release asset (Java 21 or 17) is mirrored to the project's GitHub Releases; the catalog references it; download verifies and installs through the pipeline on device.
- [ ] A vanilla server jar is a catalog entry acquired through the same pipeline into its instance directory.
- [ ] Instance directory follows the v1 layout: one app dir for runtimes, one for instances; the instance owns its working directory (world, config, jars).
- [ ] EULA acceptance writes eula.txt before first start; the server does not stall on it.
- [ ] The JVM starts as a child process via exec of the bionic `java` launcher; process stdout/stderr stream live to a minimal console screen.
- [ ] Command input from the console reaches the server's stdin; `stop` shuts down cleanly (world saved).
- [ ] Tier-2 device run performed by the owner from the (early) checklist: sideload → download → create → start → ready line observed. Evidence noted on this issue.
- [ ] Structural greps stay green; `dart analyze` 0 errors; build and tests green.

## Blocked by

- #4 (acquisition pipeline)
