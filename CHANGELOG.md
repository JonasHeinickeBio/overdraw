# Changelog

All notable changes to Overdraw are documented here.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/)
and the project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

Version sections are ordered newest first. **Dates are merge dates (UTC)** — the
date each release tag was cut at, taken from the merge commit the tag points at
(`v0.2.0` → `e1e0995`, `v0.1.2` → `ddbf751`, `v0.1.1` → `db05b72`, `v0.1.0` → `a8bb562`).
Each entry names the pull request that landed it; a `#NN` reference is a PR on
the [GitHub repository](https://github.com/JonasHeinickeBio/overdraw).

## [Unreleased]

Changes merged to `main` after the `v0.2.6` tag, not yet in a release.

## [0.2.6] - 2026-12-31

Tag `v0.2.6`; PRs #81–#84. Shipped as `overdraw.x86_64`, `overdraw.exe` and
`overdraw.console.exe`, each with its `.sha256`, plus `overdraw-web-v0.2.6.zip` and
the version-free `overdraw-web.zip` alias with its sidecar, exported with the
**Godot 4.8** release templates and published to GitHub Pages.

The headline is the first thing in this range a player sees rather than a builder:
an opt-in colourblind-safe card palette, with a corner shape per special kind so
colour is never the only cue, and the same build goes to the browser, so the Pages
link carries it too. The rest of the range is the house around the game. The three
release presets left the workflow heredoc and became a committed file, which makes a
local export the same command the release job runs and a preset change a reviewable
diff. One vocabulary now names a profile in every CLI slot that takes one, so the
letters that already worked in `sim` work in `profile` and `matchup` as well. And
`CONTRIBUTING.md` exists, writing down the six-stage gate, the byte-identity contract
behind the CLI transcripts, and the rule that a `CHANGELOG.md` rebase collision is
resolved by keeping all the bullets — the rule this very batch had to follow, since
all four of its PRs landed a bullet here.

### Added

- `CONTRIBUTING.md`, the human-facing route for a contributor who is not the
  maintainer: how to point at a Godot 4.8 binary and why the first
  `--headless --import` on a fresh clone is not optional, why GUT is vendored in
  `addons/gut/` instead of being a submodule (the addon major tracks the engine
  major), what each of the six `tools/check.sh` stages catches and that CI runs
  the same script, and the four contracts a change can break quietly — the
  engine stays pure and randomness stays in the engine, so a `file:line` move
  fails only the citation stage; a `docs/RULES.md` cite is a claim about the
  code and has to be re-derived in the PR that moved it; the CLI transcripts are
  a byte-identity contract, with the reference md5 `docs/RULES.md` publishes and
  the `sim`/`new`/`status` locks in `tests/test_cli_profiles.gd` behind it; and
  `CHANGELOG.md` is the one file every PR touches, so a rebase collision there
  is resolved by keeping all the bullets. The maintainers-only release path is
  fixed in prose too (the Release body comes from the tag's own changelog
  section; `releases/latest/download/` names never rot), and bug reports are
  asked for a one-command repro, which is what lets a maintainer re-run a report
  headlessly in a shipped binary with no engine installed. The long form stays
  in `AGENTS.md`, which the file links rather than copies. (#82)
- The card faces have an opt-in colourblind-safe palette. The menu gained a fifth
  control, **Colorblind** (`docs/RULES.md §13`), which selects `CARD_COLORS_CB`: five of
  the eight Okabe-Ito colours over the paper face a number card has always had, measured
  against the shipping set by pushing each face through the Vienot, Brettel & Mollon
  1999 dichromacy transforms — the closest pair of the six goes from 2.2 `delta-E`
  (deuteranopia, bonus against multiplier) to 24.9, and the same pair is 12.0 under
  protanopia today. Colour is no longer the only cue either: while the safe palette is
  in use each of the five special kinds is drawn with its own corner shape (`CardKindMark`
  — triangle, diamond, square, disc, cross), in the same ink as the text beside it. Ink
  is chosen per face so every one stays legible, the switch redraws a table already in
  play, and the setting is remembered like the other four. Off is the default and the
  shipped UI, node for node. (#84)

### Changed

- The three commands that name a profile now read one vocabulary. `profile 1 r` and
  `matchup r b 10` accept the `PROFILE_LETTERS` letter for the word it stands for, so
  the asymmetry where `sim 3 rb 41` was a game while `matchup r b 3 41 csv` was a
  usage error is gone; a *multi*-letter token stays `sim`'s table and is still refused
  as a profile. `sim`'s seats slot gained the form its two parts never reached glued:
  a seat count in front of a pattern that cycles across it, so `sim 12 5rb 7` lays out
  five seats `rbrbr` — a short pattern over a bigger table, which before needed the
  longhand spelling. `matchup`'s refusal prints the command's whole grammar, `[--runs]`
  and the export format included, rather than three of its six slots, and `sim` caps one
  command at 20000 seat-games (games × seats) because its two bounds are each per slot
  and their product — 10000 games of 8 seats — is four minutes of CPU inside one call.
  (#83)

### Continuous integration

- The export presets are now a committed file instead of a workflow heredoc.
  `export_presets.cfg` was gitignored and rewritten on every release run from a
  126-line `cat > … <<'CFG'` block, on the grounds that the editor puts
  machine-local paths in it — but the three `export_path` values it carries are
  all relative (`build/overdraw.x86_64`, `export/web/index.html`,
  `build/overdraw.exe`), so the file has no machine-local byte to hide. The
  committed file is that heredoc body extracted unchanged, minus the six
  `; PRESET BEGIN/END` lines whose only job was to let `docs/BUILD.md`'s
  awk-and-sed recipe cut it back out of the YAML: a local export is now the same
  command the release job runs, and a preset change is a diff of the preset. The
  step that wrote it became `Check export presets`, which fails the run before any
  of the three exports start if the file is missing or no longer carries the three
  names the export steps match on. The rewrite risk that does exist — opening the
  editor's Export tab, which the headless commands do not touch (md5 held across
  an import and three exports on 4.8) — is documented as "do not commit incidental
  editor churn" rather than wished away. (#81)

## [0.2.5] - 2026-12-31

Tag `v0.2.5`; PRs #75–#79. Shipped as `overdraw.x86_64`, `overdraw.exe` and
`overdraw.console.exe`, each with its `.sha256`, plus `overdraw-web-v0.2.5.zip` and
the version-free `overdraw-web.zip` alias with its sidecar, exported with the
**Godot 4.8** release templates and published to GitHub Pages.

The headline is that the release grew a second platform and stopped announcing
itself with boilerplate. The job that builds the Linux binary now exports a Windows
pair too, proves those bytes on a host that cannot run them — the embedded pack's
file table, entry by entry, against the Linux binary it just played — and then boots
the export under wine and plays the same fixed-seed session; and the GitHub Release
body became the tag's own changelog section instead of the constant usage text every
previous tag shipped. The CLI moved the same way: `sim` can name its seats with a
letters word, `matchup` gained the per-game export tail and a `--runs` ceiling lift,
and every exported row now names the profiles that ran it. The README's export
section became the schema it publishes, and the five screenshots were re-shot from
one build so the set shares a single render environment.

Two PRs in this range carry no bullets of their own, because both corrected prose
rather than changing behaviour. One scoped the screenshots' byte stability to the
render environment that produced it and fixed the #75 bullet below, which credited
the menu's **Sound** row to #72 when #33 shipped it (#78); the other settled the two
docs defects that re-capture had reported — the README's under-described menu
caption, and a rulebook hedge about a frame the re-shoot had already refreshed (#79).

### Added

- `sim` can name its seats instead of counting them. The second slot now takes a
  letters word as well as an integer — `sim 300 rrbc 7` runs reckless, reckless,
  balanced and cautious as seats 0-3 — so a profile multiset that the fixed
  reckless/balanced/cautious rotation cannot lay out (two reckless at one table, or
  no cautious at all) is one command rather than a shell loop over `profile`
  overrides. The seat count is the word's length and hits the same 2-8 guard, so a
  lone `r` is refused for being one seat, not for being a word. A letters batch says
  what it ran in its own report (`4 bots (rrbc)`), and a word that is not a profile
  spelling (`rbx`) is refused by `sim` with one usage line naming both forms rather
  than by the splitter, which would otherwise play a default three-bot table and
  then report an unknown command. (#77)
- `matchup` takes the per-game export tail `sim` always had, and a longer run. A
  trailing `csv` or `jsonl` prints one machine-readable line per game after the
  head-to-head report, so a 600-game comparison is a plottable distribution and not
  three reports of prose; `--runs` in front of the count raises the per-command
  ceiling from 200 games to at most 2000. The count stays the positional argument —
  the flag lifts a guard instead of adding a second number — and a positional count
  over 200 is refused with the flag named, since the range in the usage line no
  longer says what to do with the number typed. (#77)
- The release ships a Windows build. `.github/workflows/release.yml` now exports a
  third preset — `Windows Desktop`, x86_64, `embed_pck=true` — and attaches
  `overdraw.exe` plus `overdraw.console.exe`, each with its `.sha256`, next to the
  Linux pair and the web zip. The leg costs no extra download: the
  `export_templates.tpz` the job already fetches whole (1,351,038,273 bytes on 4.8)
  has carried the Windows templates all along, and only two of its twelve
  `windows_*` members are extracted. `overdraw.console.exe` is not decoration —
  the Godot Windows release template is a GUI-subsystem executable, so
  `overdraw.exe` prints nothing to a terminal and the CLI mode the native builds are
  also known for needs the console stub. A new `Verify Windows export` step proves
  the shipped bytes on the host that cannot run them: the PE header (machine,
  subsystem), the embedded pack's trailer, every entry re-hashed against the md5 its
  directory records, and the whole file table compared against the Linux binary this
  same job just booted and played — 34 entries, identical sizes and md5s, so the
  game inside the `.exe` is provably the game the Linux smoke ran. Then the job runs
  it: `Smoke test Windows build (wine)` installs wine64 when the image has none (25–57
  s of apt, 7–9 s for the prefix, measured on ubuntu-latest — which ships neither `wine`
  nor `wine64`, and where apt's `wine64` package installs only the former), boots the
  export, plays the same fixed-seed CLI session, and prints both platforms' round lines
  side by side; they are byte-identical. The step is fatal once a launcher exists, and
  only the install is allowed to fail soft, so a mirror outage costs the runtime proof
  and not the release. What CI still cannot observe is the windowed path on a real
  driver: wine is not Windows, and no human has reported a first run on one. (#76)

### Changed

- Every exported game row names who ran it. The `csv` table gained a trailing
  `profiles` column and the `jsonl` object a `profiles` key: one `r`/`b`/`c` letter
  per seat, the rotation an integer seat count played (`rbc` for three bots), the
  table a letters batch was given, the two sides for `matchup`. It is always present
  and always one letter per seat, so a reader of a stats file does not have to know
  which form of the command wrote it — and for `matchup` it is the only field that
  turns a `winner` index back into a side, because the sides change seats every
  game. Rows written before this change lack the field; anything new reads it. (#77)
- Release notes are now the changelog. The GitHub Release body used to be a constant
  written in the workflow: every tag shipped the same "how to run the assets" text
  and nothing about what had changed. A new `Fill release notes from the changelog`
  step takes the tag's own `## [X.Y.Z]` section out of `CHANGELOG.md` (which on a tag
  push is the released file — the checkout is the tag ref), fronts it with the
  durable download URLs, and sets it with `gh release edit --notes-file`, keeping the
  usage text as the footer it was before. It never fails a release: a section that
  cannot be found prints a warning and leaves the create-time body standing. On
  `workflow_dispatch`, where there is no release to edit, the same extraction runs as
  a dry pass and must succeed — that is the gate that keeps the awk honest on a
  branch. (#76)

### Documentation

- The README's export section became the schema it publishes: a table of every `csv`
  column and `jsonl` key with what each means, then four fenced blocks holding five
  sample commands, each block written by running the command printed above it (so
  re-typing the label reproduces the block, which is the only promise a reader can
  check). `docs/RULES.md` gains §11.3
  for the `sim` seats slot — why the letters word replaces the count instead of
  joining it, why the splitter stays wider than the parser there, and why `profiles`
  is uniform across both commands — and §11.2 now describes `--runs` and the export
  tail. Every `file:line` cite in the rulebook was re-derived by content against the
  file the same PR changed (69 moved, 8 re-pointed by hand). (#77)
- Re-captured all five README screenshots from the current build, so the set shares one
  render environment. The capture box no longer renders the way it did when the set was
  shot, and refreshing only the frames that show new work would leave the README mixing
  two renderings of the same screens. The menu is the one shot that does show new work:
  it now carries the **Sound** row, which #33 shipped and #72 only taught the menu to
  remember, and START sits below it. The other four re-render the scenes their
  captions already describe — the mid-round table, the Anchor target prompt, the win
  line over the final scoreboard, and the two-human pass-device gate. Captured with
  `scripts/tools/capture_shots.gd` under Xvfb, pointed at the driver's own settings
  file so the player's remembered menu stays untouched. Images only: no code changed,
  and the under-described menu caption was reported rather than edited, README being
  outside that PR's scope. (#75)

## [0.2.4] - 2026-12-30

Tag `v0.2.4`; PRs #72–#73. Shipped as `overdraw.x86_64` and
`overdraw-web-v0.2.4.zip`, each with a `.sha256`, plus the version-free
`overdraw-web.zip` alias and its sidecar, exported with the **Godot 4.8** release
templates and published to GitHub Pages.

The headline is that the game starts to remember its players, and the page the
release job ships started to say what it is. The menu writes its settings out when
START is pressed and reads them back on the next run, so replaying a seed is not a
retyping job, and the table now answers Space and Enter through the same handlers
the buttons use. The web shell gained the metadata a shared link should carry —
title and blurb, Open Graph and Twitter card tags, `theme-color`, a linked
`manifest.json` — behind a `Content-Security-Policy` meta that hashes the shell's
own boot script rather than admitting inline script wholesale. This is the first
tag cut after that step landed, so it is the first GitHub Pages deploy that serves
it.

### Added

- The web shell the release job ships to Pages now says what the game is, and
  limits what it will run. A new `Enhance web shell metadata` step writes the Open
  Graph and Twitter card tags, the page `description`, `theme-color`, a linked
  `manifest.json` and a `Content-Security-Policy` meta into the exported
  `index.html` — taking the title and blurb from `project.godot`, both colours from
  the constants in `scripts/ui/main.gd` that paint the game, and every icon size
  from that PNG's own IHDR, so nothing is typed into the workflow and a rename in
  the game goes red instead of quietly dating the site. The policy hashes the
  shell's own boot script rather than reaching for `'unsafe-inline'`, and three
  gates hold it: the packaged-artifact step re-hashes the shipped script, the
  desktop Chrome probe fails on any policy refusal across boot and both clicks, and
  then proves the policy is live by asking the page to run a script the probe just
  wrote. `docs/BUILD.md` gains "The web shell contract", including the measured
  ladder behind each source expression and the one thing not claimed: this build is
  not an installable PWA. (#73)
- The menu keeps its own settings. Seats, humans, seed and the Sound switch are
  written to `user://overdraw.cfg` when START is pressed and read back on the next
  run, so replaying a seed no longer means retyping it and a hotseat table does not
  have to be set up again every time. Nothing unusable is fatal: a file that is
  missing, corrupt or holding a value of the wrong type leaves the shipped defaults
  standing, and a value out of range clamps to what its control allows. It stays
  quiet in either case, because an engine error on stderr is a failed GUI stage. Only
  those four settings are kept — a game in progress still lives nowhere but the
  engine. `docs/RULES.md` §12.1. (#72)
- The table answers the keyboard. **Space** draws (HIT) and **Enter** does the one
  thing the screen is asking for — READY at a hotseat hand-off, NEXT ROUND at the end
  of a round, otherwise bank — and on the menu Enter is START while no game is
  running. Both keys go through the same handlers the buttons are wired to, so the
  pass-device gate of §9 guards a key press as well as a click. A press aimed at the
  seed field being typed into belongs to that field, and the table's own buttons are
  kept out of the focus chain, so the button you clicked cannot answer the next Enter
  with another draw. `docs/RULES.md` §12.2. (#72)

## [0.2.3] - 2026-12-30

Tag `v0.2.3`; PRs #64–#70. Shipped as `overdraw.x86_64` and
`overdraw-web-v0.2.3.zip`, each with a `.sha256`, plus the version-free
`overdraw-web.zip` alias and its sidecar, exported with the **Godot 4.8** release
templates and published to GitHub Pages.

The headline is that the download links the documentation advertises became true.
The web build now ships under a version-free durable name beside its tag-carrying
one, and a new CI job patrols the live URLs on every merge to `main`, so a
`releases/latest/download/` path that 404s turns the build red instead of quietly
serving a broken promise. The CLI reached the bot profiles for the first time —
`profile` and `matchup`, built on one seat-override seam so that every existing
`sim` transcript stays byte-for-byte identical — and the hotseat hand-off stopped
printing the cards it exists to hide.

### Added

- The headless CLI reaches the bot profiles. `profile <seat> <profile>` plays one
  seat of the game in hand with the chosen profile instead of the one `new` rotates
  onto it — addressed by index or by quoted name, effective from that seat's next
  decision, and cleared by the next `new` — and
  `matchup <profileA> <profileB> <games> [seed]` plays 1–200 two-player bot-only
  games and reports the head-to-head per side (wins, unfinished games, average
  rounds, average points per player, the seed used), alternating the dealer seat
  every game so the first-to-act edge cancels instead of following whichever
  profile was typed first. Both ride one seat-override seam in `_bot_for`, so `sim`
  and every existing transcript are byte-for-byte unchanged; `docs/RULES.md` §11
  documents the grammar, the five refusals and the parity rule. (#70)

### Fixed

- During a hotseat pass-and-play hand-off, the event-log panel and the one-line
  status no longer leak a hidden seat's hand: the panel re-paints every line from
  the engine's own text each frame, so a hidden player's draw renders as `a card`
  and the numbers that would name their hand are degraded while public running
  totals, bot lines and revealed seats stay verbatim, and the status line is
  cleared. Matching card faces is structural, never a digit swap, so an unrelated
  multi-digit number on the same line survives. The HIT and STAY handlers now also
  return early while the gate is up, so a scripted press cannot draw, log or bank
  for the next seat. Redaction is render-only — `state.log` is never mutated, so
  the headless CLI transcript is byte-for-byte unchanged. (#68)

- A `sim` or `matchup` run given a negative seed is refused rather than played. Both
  number their games `seed`, `seed+1`, …, and the engine reads a seed of `0` as
  "reseed from the wall clock", so a base below zero crossed that sentinel part-way
  through the batch: the report printed the base that was typed and no run typed with
  it reproduced the games behind the numbers. The base is now resolved once per run in
  `_seed_base`, and both usage lines name the accepted seeds (`0` for random,
  otherwise positive). (#70)

### Continuous integration

- The durable web URL `docs/BUILD.md` advertises is now real. The release
  workflow had only ever published the web build under its tag-carrying name,
  so `overdraw-web.zip` 404ed from `/releases/latest/download/` while the Linux
  pair (always named `overdraw.x86_64`) worked; the published `v0.2.2` release
  was backfilled with the alias — the tagged zip's bytes, checksum verified
  against the release's own `.sha256` companion first — so all four durable
  names answer and both `sha256sum -c` pairs pass from that change onward, not
  from the next tag. Forward, the export job builds the alias by `cp` of the
  tagged zip (never a second `zip` run, so the two names cannot drift) with its
  own bare-filename sidecar, the web smoke `cmp`s alias against tagged, and the
  Release step attaches both. A new `verify-latest-downloads` job patrols the
  live release: the four names must download under `curl -fL` — a 302 is not an
  answer, only the final status is — the pairs must verify side by side, the
  web zip must unpack to the flat four-file folder carrying the phone patch and
  the thread-free marker, and the downloaded binary must boot, drive its CLI
  with the export smoke's own flags, and replay a fixed-seed `sim` twice to
  byte-identical output once the `tools/check.sh` `LEAK_BASELINE` line shape is
  filtered. It runs on pushes to `main` (`release.yml` gained that trigger;
  `export` and `deploy` gate themselves off for it, so a merge pays ~2 minutes
  and no engine install) and on `workflow_dispatch` from any ref, which is how
  a change to the job proves itself before it merges. (#67)

### Documentation

- The release workflow's two phone-gate comments and one touch-gate failure string
  cited `issue #51`, but there is no such issue — #51 is a merged pull request for
  the citation gate, unrelated to phones. The phone-usable web shell is PR #54 (the
  work these gates guard) and the desktop-clicks history is issue #20 (closed by
  PR #27). Corrected the three `#51` references to PR #54. Comment- and wording-only:
  no step, YAML key or check changed, and the four correct `#20` references are
  untouched. Separately, `docs/BUILD.md`'s tested-versions intro still said the spike
  ran *every* row on the then-vendored GUT 9.4.0 even though the 4.9-dev1 row (added
  under PR #55) is a probe on the current GUT 9.7.1; scoped that sentence to the
  spike's six stable rows and flagged the 4.9-dev1 row as a separate probe, so the
  intro no longer contradicts the row it sits above. (#64)
- The iterating tip offered `-gselect=scoring` as an alternative to `-gdir` and
  `-gtest` for running part of the suite. It cannot be one: `-gselect` filters
  script names inside directories GUT was already told about, so that command line
  as written collects nothing and GutRunner aborts with "You do not have any
  directories configured" (measured on the pinned pair — exit 1, zero scripts).
  Reworded, and recorded the two discovery-scope facts an audit of every GUT
  invocation in the repo settled from the vendored source and by running it:
  `gut_cmdln` has no default test directory (`gut_config.gd`'s `dirs` default is
  `[]`; `GutRunner.run_tests` refuses to run instead of scanning the project, and
  `gut.gd` excludes `res://addons/gut` from any directory scan), and a command-line
  `-gdir` replaces a `.gutconfig.json` `dirs` entry rather than merging with it, so
  the pin in `tools/check.sh` scopes stage 3 whatever a config file says. Docs only
  — every GUT call site already pinned `res://tests`, so no gate changed. (#66)
- `docs/BUILD.md` documents the durable `releases/latest/download/` asset URLs — the
  Linux binary/CLI (`overdraw.x86_64` and its `.sha256`) and the Web build
  (`overdraw-web.zip` and its `.sha256`) — under a version-free path that always
  resolves to the newest `v*` tag, plus a one-line
  `curl -fsSL -o overdraw … && chmod +x overdraw` quickstart. The Linux pair already
  serves from that path on every release; the Web durable alias becomes live with the
  release-workflow change that adds it. Docs only. (#65)
- `AGENTS.md` records why the citation gate goes red for the wrong reason. Stage 6's
  drift layer re-checks every rulebook cite against the code at the newest commit
  touching `docs/RULES.md` rather than the working tree, so after moving code and
  re-deriving the cites, every cite below the change reads `STALE` until the
  rulebook itself is committed. The pitfall names that trigger, the discriminator
  (the `the code cited here is now at` why-line, which the quote and shape layers
  never print because they read the working tree), and the rule that the gate is
  only trustworthy after the docs commit. (#69)

## [0.2.2] - 2026-12-30

Tag `v0.2.2`; PRs #51–#62. Shipped as `overdraw.x86_64` and
`overdraw-web-v0.2.2.zip`, each with a `.sha256`, exported with the **Godot 4.8**
release templates.

The headline of this release is the browser build becoming phone-usable and
staying that way: the release workflow patches the exported web shell for the
phone viewport and then proves the contract on the packaged zip, in a desktop
browser and in a phone-emulated one. The other half is guardrails around the
documentation — the rulebook's `file:line` citations and the README CLI table are
now both checked against the code they describe, in the gate and in CI.

### Added

- `tools/citecheck.py`, a stdlib-only checker that re-verifies every `file:line`
  citation in `docs/RULES.md` against the code it points at, by content and never
  by line arithmetic: the range must delimit real code, the fragment or symbol the
  rulebook quotes next to it must be there, the bytes the same range held at the
  last revision the rulebook was re-derived at must still be there, and the
  document's own `§n` and file references must resolve. Wired into
  `tools/check.sh` as stage 6, so moving lines in a cited file now fails the gate
  instead of silently invalidating the rulebook. The 12 problems it reported on
  arrival are fixed in the same PR; none baselined. (#51)
- A second README guard, `tests/test_readme_cli.gd`, pinning the CLI command
  reference to the three surfaces that decide what the CLI actually runs —
  `COMMAND_WORDS`, the `match cmd:` arms of `_handle`, and `ARG_MAX` — in both
  directions, and proving the result at runtime by handing each documented word to
  `run_line` and checking a handler took it. The unknown-command marker gets a
  negative control so that check cannot pass vacuously, and a documented argument
  slot with no `ARG_MAX` entry now fails. It reads the table through
  `tests/test_readme_commands.gd`'s own parser, so the two guards cannot disagree
  about what the README advertises. (#56)

### Fixed

- The published Web build is now set up for phones. Godot 4.8's stock web shell
  left pinch and double-tap zoom, page pan and pull-to-refresh reachable in the
  middle of a game, because its viewport meta carries no `viewport-fit` or
  `user-scalable`, its `overscroll-behavior` is left `auto`, and its
  `touch-action` never reaches the canvas — the element a tap actually lands on,
  and a property that does not inherit. The export step now patches `index.html`
  before packaging: viewport locked to the device, root scroller pinned,
  `touch-action` and `user-select` on the canvas itself. The anchors are asserted
  before anything is touched, so a shell whose format changed fails the build
  instead of quietly shipping unpatched, and patching twice is a no-op. (#54)

### Continuous integration

- `fetch-depth: 0` on the CI checkout. Citecheck's drift layer compares each cited
  range against the code at the last rulebook revision, so with the default depth
  of 1 it has no history and announces itself off: stage 6 was running three of
  its four layers in CI, and the 126 cites with nothing quoted next to them were
  covered by range shape alone. The gate step now echoes the layer state and fails
  if the drift layer is off, so losing the history turns the build red rather than
  quietly halving the check. (#52)
- The CI gate step's comment now lists all six stages — it described five and
  predated the citation stage. (#52)
- The gate now reports its own citation coverage: stage 6 runs `citecheck.py` with
  `-v`, so the one command that answers "is this green?" shows which layers
  checked the rulebook and whether the drift layer had history to work with, and
  the FAIL hint points at the note lines it already printed instead of asking for
  a re-run. The CI step drops its own duplicate `citecheck -v` invocation and
  collapses to the bare gate piped through `tee` under `set -o pipefail`, keeping
  the assertion on the `drift layer on` line as the thing with teeth.
  `scripts/cli/report.gd`'s two header comments still pointed at `cli.gd` for the
  command engine that #49 moved to `cli_session.gd`; comment-only, so no rulebook
  anchor shifted. (#53)
- Two phone gates in the release export job, both read off the packaged artifact
  rather than the patcher's self-check: a grep asserting exactly one viewport meta
  with `viewport-fit=cover` and `user-scalable=no`, one mobile marker and a
  thread-free build in the shipped zip; and real Chrome under 390×844 mobile
  emulation with touch, where the canvas rect must fill the window and a W3C touch
  pointer on the menu's START point (the desktop gate's own point, lifted from its
  probe so the two cannot drift) must repaint the frame where a touch on empty
  space leaves it unchanged. Pinch-zoom and safe-area insets are out of headless
  Chromium's reach and are recorded as a gap rather than faked. (#57)

### Testing

- The scripted UI smoke walked the happy path of pass-and-play but never asked
  what a player is shown at the awkward moments. New hotseat steps do: START
  dealing behind the hand-off gate, READY pressed twice, a bust handing the device
  to the next human, an Anchor parking `ACTION_PENDING` on a human mid-turn, and a
  bot turn between two humans across the round boundary. Every new check reads the
  rendered table — which card faces exist, which note replaced them, which score
  lines are blank, which buttons respond — because the privacy gate lives in the
  front end: the engine state underneath is correct in all of those frames no
  matter what the UI paints. The completion marker now also names which tables the
  run drove, without hardcoding a count. (#62)

### Documentation

- `AGENTS.md` handed off to the post-#49 CLI layout: the command engine is
  `scripts/cli/cli_session.gd` (`CliSession`, which returns text instead of
  printing it) behind two printers — `cli.gd` for the dev `-s` route and
  `cli_runner.gd` for the native exported route — in Key Facts, the architecture
  tree, the `_cmd_new` seat-naming note, the `ARG_MAX`/`NUMERIC_ARGS`/`ARG_WORDS`
  arity note and the `json` emit note. (#52)
- The exported-binary pitfall narrowed accordingly: it keeps the 4.6 `-s →
  run/main_scene` history, the 1h11m CI cost and the `timeout` discipline, drops
  the `--main-pack` advice that #49 made obsolete, and documents what replaced it
  — `++ --cmd` / `++ --cli` on the shipped binary with no engine install, `++` as
  the start of `OS.get_cmdline_user_args()`, why `--headless` is mandatory without
  a display, the exported route's exit-1-on-failure against the wrapper's
  always-0 contract, and that a Web build has no CLI at all. (#52)
- `README.md` gained an "On a phone" section covering what the patched shell buys
  and what it does not: the table is designed at 1280×720 and keeps that aspect
  rather than stretching it, so held upright a phone gets the whole menu in a
  short band across the middle of the screen until it is rotated, and the rules
  are added by the release workflow's patch step, so a build you export yourself
  gets Godot's stock shell without them. (#54)
- `AGENTS.md`'s description of the CI gate replaced the stale pre-flight
  `citecheck -v` step with what the job runs now: `tools/check.sh` as a single
  `tee`'d gate under `set -o pipefail`, with stage 6 printing the layer coverage
  and the step asserting on it. `docs/BUILD.md`'s tested-versions matrix gained a
  Godot **4.9-dev1** row — the whole gate green and GUT 9.7.1 loading clean, the
  only one-time churn being `use_missing_glyph=false` added to the vendored font
  `.import` sidecars. (#55)
- The README's Testing prose claimed the gate was five stages while
  `tools/check.sh` runs six, leaving the citation stage out of the sentence that
  purports to be the whole gate; it now names all six, and credits both README
  guard suites rather than only `test_readme_commands.gd`. (#58)
- The README project-layout tree lumped the GUI boot and GUI drive stages into
  one "GUI smoke" line, and the PR template's verification checkbox listed three
  of the six stages. Both now say what the gate actually runs. (#59)
- `docs/RULES.md` closed three gaps: **§9 Passing the device** documents what the
  hotseat hand-off screen hides, and the fact that hand privacy is a front-end rule
  the engine cannot be told about; **§10 Naming a seat in the CLI** the quote-aware
  word grammar behind `action "Bot 2"` and where a bare name stops working; and
  **Appendix C Replaying a game** the recipe for reproducing one exactly — a fixed
  seed already re-deals identically in the CLI, the GUI and the tests, so what was
  missing was the documentation rather than a `replay` command, and only `autoall`
  and `sim` transcripts are complete records, because a seed does not replay a
  human's decisions. (#60)
- `docs/BUILD.md` still described the web smoke as two gates against the shipped
  zip. Recounted from the release workflow's own step names it is four — the
  byte-level check, the desktop headless-Chrome boot-and-click gate, and the two
  phone gates #57 added — with the packaged-artifact grep named as what catches an
  unpatched page and the headless gap left stated rather than smoothed over. The
  Pages section's inherited "both smoke gates above" is corrected to match. (#61)

## [0.2.1] - 2026-12-30

Tag `v0.2.1`; PRs #40, #42 and #44–#49. Shipped as
`overdraw.x86_64` and `overdraw-web-v0.2.1.zip`, each with a `.sha256`, exported
with the **Godot 4.8** release templates.

The headline of this release is the shipped binary becoming an agent target in
its own right: `./overdraw.x86_64 --headless ++ --cmd "new 1 2 42" --cmd autoall`
drives the rules engine from inside the export, which Godot 4.6+ made impossible
with the `-s/--script` route. Everything else here is guardrails — the README
CLI reference, the suite runtime, and the release notes themselves are now
machine-checked against the code.

### Added

- Machine-readable guard that fails `tools/check.sh` when the README CLI
  reference drifts from the CLI command table (`tests/test_readme_commands.gd`). (#44)
- Wall-clock runtime budget on the GUT stage of `tools/check.sh`, overridable
  via `GUT_BUDGET_SECS` (default 45 s), so slow-but-green creep is a red gate. (#45)
- Native exported-CLI mode: the release binary runs the headless agent CLI
  itself (`./overdraw.x86_64 --headless ++ --cmd "new 1 2 42" --cmd autoall`, or
  `++ --cli` with piped stdin), because Godot 4.6+ export templates ignore
  `-s/--script` and silently boot the main scene. The command engine moved out of
  `scripts/cli/cli.gd` into `CliSession` (`scripts/cli/cli_session.gd`), which
  returns its text instead of printing it, so both front ends print the same
  transcript and it is now testable in-process (`tests/test_cli_session.gd`,
  `tests/test_cli_runner.gd`). Closes #43. (#49)

### Continuous integration

- Release notes no longer advertise the `-s/--script` headless CLI invocation,
  which hangs on a Godot 4.6+ exported binary. (#42)

### Documentation

- `AGENTS.md`: commit the generated `.uid` sidecar with any new `.gd`, the
  exported-binary `--script` pitfall, and refreshed live suite counts; the
  `tools/check.sh` engine note in the pre-commit header moved 4.3+ → 4.8. (#40)
- Corrected the documented suite counts to the live 156 tests / 4917 asserts /
  13 scripts. (#46)
- `AGENTS.md` no longer hard-codes test/assert/smoke counts at all; it points at
  the live sources (`tools/check.sh` stages 3 and 5), because each committed count
  was already stale on arrival. (#47, superseding the count bumps of #46)
- `CHANGELOG.md` itself: this file, reconstructed from the merge commits on `main`,
  the release tags and the published release bodies and asset lists rather than
  from memory. (#48)

## [0.2.0] - 2026-12-30

Tag `v0.2.0` (`e1e0995`); PRs #28–#39 and #41. Shipped as `overdraw.x86_64` and
`overdraw-web-v0.2.0.zip`, each with a `.sha256`, exported with the **Godot 4.8**
release templates.

The headline of this release is the engine move **4.3 → 4.8** with the test
framework re-vendored **9.4.0 → 9.7.1** in one change (the two must move
together), plus the game becoming **playable in the browser from a link** via
GitHub Pages.

### Added

- Optional procedural UI sound cues — HIT draw tick, STAY bank, bust, and an
  overdraw/win fanfare — synthesised in GDScript with no licensed or committed
  audio, muted by default, with a menu **Sound** switch. (#33)
- The retired card pile is now surfaced in CLI output and as a top-level
  `retired` key in the `json` snapshot. (#31)
- The Web/WASM build is published to GitHub Pages on release tags, so the game
  is playable from a link. (#35)

### Changed

- Pinned engine moved from Godot **4.3-stable to 4.8-stable** (`ci.yml`,
  `release.yml`, `project.godot` config/features, and the docs/toolchain pins). (#38)
- Vendored GUT re-vendored from **9.4.0 to 9.7.1**, in the same change as the
  engine bump. (#38)
- Committed the Godot 4.8 import sidecars (`*.uid` files and rewritten `*.import`
  keys) so a 4.8 editor run leaves the tree clean. (#38)

### Fixed

- The menu's **How to play** now shows the rules in the visible menu layer; it
  previously wrote them into the hidden table layer, so the click changed nothing
  on screen. (#36)
- Bot turns now print the Squall `— discarded` marker for forced draws, matching
  the human action path. (#37)

### Continuous integration

- The headless-Chrome web smoke now proves a synthesised click lands (pixel-diff
  gate), not only that the page rendered. (#32)
- The GUT check stage is gated on its own log/stderr as well as its exit code, so
  a broken addon load can no longer ride through green. (#29)
- The GUT check stage is additionally gated on stderr under a hang timeout, with an
  engine-conditional allowlist. (#34)
- The exported pack is smoked through an editor binary and the step is capped:
  Godot demoted `--script` to editor-only in 4.6, so an exported 4.6+ binary
  silently ignored it and hung the job. (#41)

### Documentation

- Tested-Godot-versions table added to `docs/BUILD.md` (4.3 → 4.8 all green). (#28)
- Corrected stale `AGENTS.md` testing/status claims and re-captured the
  action-prompt screenshot. (#30)
- `docs/RULES.md` citations re-derived after the #37 and #38 file edits. (#39)

## [0.1.2] - 2026-12-29

Tag `v0.1.2` (`ddbf751`); PRs #25–#27. Shipped as `overdraw.x86_64` plus
`overdraw-web-v0.1.2.zip` (each with a `.sha256`), exported with the Godot 4.3
release templates.

### Fixed

- The table layer is hidden at its own root, so menu clicks land: previously the
  outer full-screen table layer stayed visible over the menu and swallowed every
  pick, leaving the shipped Web and windowed-desktop build unclickable. (#27)
- During `ACTION_PENDING` the acting seat is no longer repeated in the opponents
  row, so a hand is not drawn twice under the "Play X on:" prompt. (#27)

### Continuous integration

- The web build is booted in headless Chrome in the Release workflow, proving it
  actually runs in a browser rather than only checking archive bytes. (#26)

### Documentation

- `docs/RULES.md` citations re-verified against the current engine, and the
  retired-pile behaviour from #22 documented. (#25)

## [0.1.1] - 2026-12-29

Tag `v0.1.1` (`db05b72`); PRs #11–#16, #18, #19, #21–#24. Shipped as
`overdraw.x86_64` plus the first browser build `overdraw-web-v0.1.1.zip` (each with
a `.sha256`), exported with the Godot 4.3 release templates.

### Added

- Machine-readable JSON output in the CLI (`json [on|off]`), backed by a new
  pure `CliReport.snapshot`. (#11)
- Machine-readable per-game `sim` stats export (`csv` / `jsonl`). (#19)
- Local hotseat (pass-and-play) for 2–4 human players on one device. (#18)
- HTML5 (Web/WASM) build exported in the Release workflow, thread-free so it runs
  on plain static hosting. (#21)

### Changed

- Quote-aware argument parsing in the CLI so a seat name with a space is
  addressable, e.g. `action "Bot 2"`. (#15)

### Fixed

- `sim` now derives one seed base and offsets it per game, so a multi-game run no
  longer re-seeds from the clock and produces identical deals. (#11)
- Engine: cards that leave play are tracked in a `GameState.retired` pile, and a
  Squall forced draw that flips an action card is now discarded and logged instead
  of vanishing silently. (#22)
- UI: the round table rows are stacked for real in a `VBoxContainer`; previously
  all five rows piled into one band at the top of the window. (#23)

### Continuous integration

- Headless GUI smoke added to the quality gate (boot the main scene, then drive
  the button handlers), plus a bot-seat naming guard and a `workflow_dispatch`
  trigger. (#12)

### Testing

- Engine property/fuzz harness driving 186 bot-driven games per run and asserting
  the rule invariants after every engine call. (#14)

### Documentation

- Complete rules reference added at `docs/RULES.md`. (#13)
- README gameplay screenshots and a capture helper. (#16)
- The `docs/BUILD.md` web "known gap" note made structure-agnostic. (#24)

## [0.1.0] - 2026-12-29

Tag `v0.1.0` (`a8bb562`); PRs #1–#10. First tagged release; shipped as a single
`overdraw.x86_64` asset plus its `.sha256`, exported with the Godot 4.3 release
templates (no browser build yet).

### Added

- Core rules engine — cards, 94-card deck, per-seat players, the game-state phase
  machine, and the expected-value push-your-luck bots — as pure `RefCounted`
  scripts, deterministic given names and a seed. (#2)
- GUT test suite: deck, game-state, scoring and bot coverage (59 tests). (#3)
- Headless interactive CLI with a one-shot `cmd` mode, plus the `./overdraw`
  launcher script. (#4)
- Godot GUI frontend — start menu, round table, rules panel and game log built
  entirely in code. (#5)
- Vendored GUT 9.4.0 test framework at `addons/gut/` (source, not a submodule). (#1)

### Changed

- `cmd` one-shot arguments are grouped by command arity instead of re-split at
  every command word, so quoted and unquoted forms agree. (#8)

### Continuous integration

- README, `AGENTS.md`, pre-commit config, the `tools/check.sh` quality gate, and
  the `ci.yml` workflow. (#6)
- GitHub PR and issue templates. (#7)
- `release.yml`: exports a Linux x86_64 build on `v*` tags and attaches it plus a
  `sha256` to a GitHub Release. (#9)

### Fixed

- The shipped `sha256` asset now verifies where it is downloaded (hashed by bare
  filename, and checked in the smoke step). (#10)

[unreleased]: https://github.com/JonasHeinickeBio/overdraw/compare/v0.2.6...HEAD
[0.2.6]: https://github.com/JonasHeinickeBio/overdraw/releases/tag/v0.2.6
[0.2.5]: https://github.com/JonasHeinickeBio/overdraw/releases/tag/v0.2.5
[0.2.4]: https://github.com/JonasHeinickeBio/overdraw/releases/tag/v0.2.4
[0.2.3]: https://github.com/JonasHeinickeBio/overdraw/releases/tag/v0.2.3
[0.2.2]: https://github.com/JonasHeinickeBio/overdraw/releases/tag/v0.2.2
[0.2.1]: https://github.com/JonasHeinickeBio/overdraw/releases/tag/v0.2.1
[0.2.0]: https://github.com/JonasHeinickeBio/overdraw/releases/tag/v0.2.0
[0.1.2]: https://github.com/JonasHeinickeBio/overdraw/releases/tag/v0.1.2
[0.1.1]: https://github.com/JonasHeinickeBio/overdraw/releases/tag/v0.1.1
[0.1.0]: https://github.com/JonasHeinickeBio/overdraw/releases/tag/v0.1.0
