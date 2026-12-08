## Parent

Spec: PocketServer v1 — self-hosted Minecraft Java servers on an Android phone (#1)

## What to build

Runtime matrix management and thin world backup (ADR-0003/0008). An installed-runtimes screen: each installed JDK major with its disk usage, deletable only when no instance pins it (guard tested). A world backup screen: one action zips the instance's world directory to shared storage; restore-by-copy is possible from the resulting archive. Demoable: install two runtimes, see their sizes, be refused deleting the pinned one, delete the unpinned one; back up a world after a play session and find the zip in shared storage.

## Acceptance criteria

- [ ] Installed-runtimes screen lists each installed JDK major with its on-disk size.
- [ ] Deleting a runtime pinned by any instance is refused with an informative message; deleting an unpinned runtime works and frees the space (both paths tested).
- [ ] Runtime disk usage updates after installs and deletions.
- [ ] World backup: one action zips the instance's world directory to shared storage, with a progress surface and a completion confirmation.
- [ ] The backup archive contains a restorable world directory (verified by test on a fixture world).
- [ ] `dart analyze`/build/tests green.

## Blocked by

- #8 (creation wizard)
