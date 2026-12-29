<!--
Thanks for the PR. Keep it short — one logical part per PR (engine + its tests
together, UI-only changes separate). Delete this comment before submitting.
-->

## What

<!-- One or two sentences: the change, concretely. -->

## Why

<!-- The problem it solves, or the behaviour it unlocks. Link an issue if there is one (`Fixes #12`). -->

## Verification

- [ ] `tools/check.sh` green (import → parse check → GUT)
- [ ] New or changed behaviour covered by a test
- [ ] No AI attribution in commits — no `Co-Authored-By:` trailers, no "Generated with …" lines
- [ ] No secrets, telemetry, or new third-party addons added

<!-- How did you actually check it? A command and its output beats a promise.
     e.g. `./overdraw cmd new 1 2 42 status hit stay` or `godot --path .` -->
