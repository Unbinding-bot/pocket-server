## Parent

Spec: PocketServer v1 — self-hosted Minecraft Java servers on an Android phone (#1)

## What to build

The server creation wizard (ADR-0008): pick Minecraft version → suggested runtime (auto-pin from the catalog) → server type (vanilla only in v1) → EULA acceptance → done. The wizard creates the instance with everything pinned and configured; start/stop/crash views work through the channel. This replaces the debug surfaces from the earlier tickets with the real product UI — the first full user path (install app → create server → play) needs no developer knowledge. Demoable: a non-technical user creates a vanilla server for a chosen Minecraft version in four taps and starts it.

## Acceptance criteria

- [ ] Wizard flow: MC version → suggested runtime (auto-pinned, changeable) → server type (vanilla only; the field exists for later types) → EULA acceptance → instance created.
- [ ] The suggested runtime comes from the version catalog; a version with no runtime installed offers to install it through the pipeline before creation completes.
- [ ] Created instances appear in the instance list with correct state; start/stop/crash views work through the channel.
- [ ] EULA step blocks completion until accepted; the written eula.txt is correct.
- [ ] Debug surfaces from earlier tickets are removed or demoted behind a developer flag — the product path is the default path.
- [ ] `dart analyze`/build/tests green; lifecycle seam tests extended to cover creation-time pinning.

## Blocked by

- #7 (foreground service hosts the supervisor)
