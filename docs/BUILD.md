# Building a release binary

`.github/workflows/release.yml` exports **two** builds on every `v*` tag (and on a
manual run, which produces only the artifacts): a Linux x86_64 binary and a
browser (HTML5/WASM) build. It installs the same Godot **4.8-stable** editor
`ci.yml` tests against plus the matching `export_templates.tpz`, keeps the
Linux **and Web** templates in `~/.local/share/godot/export_templates/4.8.stable/`,
and runs `godot --headless --export-release` once per preset.

`export_presets.cfg` stays gitignored (the editor rewrites it with machine-local
paths), so the workflow generates it and that heredoc is the single source of
truth. Extract it for a local build — Godot only accepts `;` comments in this
file, hence the filter:

```bash
awk '/; PRESET BEGIN/{f=1;next} /; PRESET END/{f=0} f' .github/workflows/release.yml \
  | sed 's/^          //' > export_presets.cfg
godot --headless --editor --quit --path .   # import first: the export needs .godot/
mkdir -p build && godot --headless --path . --export-release "Linux/X11" build/overdraw.x86_64
```

**Assets:** `overdraw.x86_64` (~76 MB on 4.8, `embed_pck=true` so the game data lives in
the binary — no separate `.pck`) and `overdraw.x86_64.sha256`. `tests/` and
`addons/gut/` are excluded from the export.

**Durable download URLs.** Both builds are also published under a fixed, version-free
path — `releases/latest/download/` redirects to the newest `v*` tag, so these links
never rot. Linux binary (which *is* the agent CLI): `overdraw.x86_64` and its
`overdraw.x86_64.sha256`; Web (HTML5) build: `overdraw-web.zip` and
`overdraw-web.zip.sha256`. Grab and run the binary in one line:

```bash
curl -fsSL -o overdraw https://github.com/JonasHeinickeBio/overdraw/releases/latest/download/overdraw.x86_64 && chmod +x overdraw
```

`overdraw-web.zip` (then `unzip`) is the browser build; verify any asset with its
`.sha256` (`sha256sum -c`).

**Running it** — no repo, no Godot install; `ldd` shows only libc/libm/libpthread,
so headless works with no display server:

```bash
chmod +x overdraw.x86_64 && ./overdraw.x86_64                                        # the game (needs a display)
./overdraw.x86_64 --headless --quit-after 5                                          # ...and it boots, with no display
sha256sum -c overdraw.x86_64.sha256
./overdraw.x86_64 --headless ++ --cmd "new 1 2 42" --cmd status                       # the agent CLI, natively
printf 'new 1 2 42\nautoall\n' | ./overdraw.x86_64 --headless ++ --cli                # ...or a whole piped session
```

The CLI lines need no Godot install — the binary *is* the CLI. `++` starts the
user-argument list (everything after it reaches `OS.get_cmdline_user_args()`),
`--headless` is required wherever there is no display because an export creates its
window before any script runs, and `--cmd <line>` takes one command line per flag
while `--cli` reads command lines from stdin. `--cmd=<line>`, a bare `--` in place
of `++`, and the unflagged `++ cmd new 1 2 42 status` spelling all work too; see
[README's CLI section](../README.md#cli-headless) for the command set, which is the
same one `./overdraw` runs. Output is byte-identical between the two routes, so a
script written against the wrapper works against the shipped asset unchanged. Exit
status is 0 only when every command succeeded; a rejected or unknown command exits
1 after printing why.

Two engine facts sit behind that, and neither is a build mistake. Godot **4.6**
demoted `-s, --script` in `godot --help`'s own availability legend from **R**
("available in editor builds, debug export templates and release export
templates") to **X** ("only available in editor builds, and export templates
compiled with `disable_path_overrides=false`") — measured across the
4.3/4.4.1/4.5.2/4.6.3/4.7.2/4.8 editors, the letter flips between 4.5.2 and 4.6.3 —
and official export templates are not compiled that way. An exported binary from
4.6 up ignores `-s` silently and runs `run/main_scene` instead. That is why the CLI
is now a mode of the main scene (`scripts/cli/cli_runner.gd`) rather than a script
the launcher is pointed at. On 4.3–4.5 `./overdraw.x86_64 --headless -s
res://scripts/cli/cli.gd -- cmd ...` did work, and before this native route existed
the only way to drive a 4.8 export was to hand the pack to an editor build with
`godot --headless --main-pack "$PWD/overdraw.x86_64" -s res://scripts/cli/cli.gd`,
which needs both the binary and an engine install.

That is the difference from the in-repo `./overdraw` wrapper, which is not a
build: it execs a Godot binary (`$GODOT`, else `godot`/`godot4`) against the
checkout. Use the exported binary where the engine is not installed, the wrapper
while developing. GitHub drops the exec bit on release downloads, hence `chmod`.

A run of the exported CLI ends with the engine's own exit-time resource-leak report
(`ERROR: 2 RID allocations of type … leaked at exit` and friends) on stdout. Those
lines are the engine's, not the CLI's, and a clean headless boot prints them too;
`tools/check.sh` and the release smoke step filter exactly that line shape.

## Web (HTML5) build

Same presets file, second preset:

```bash
mkdir -p export/web && godot --headless --path . --export-release "Web" export/web/index.html
```

The output is a **folder of static files**, all named after `export_path`, so it
is `index.html` + `index.js` (the engine loader) + `index.wasm` (~34 MB, the
engine) + `index.pck` (~70 KB, our game data) + the icon/splash PNGs. Godot has no
`embed_pck` for web (still true on 4.8) — the `.pck` stays a separate file.
`export/` is gitignored like `build/`.

CI zips that folder flat into `overdraw-web-<tag>.zip` (~8 MB — the wasm compresses
well, and it is the whole download) plus a side-by-side `.sha256`, and attaches it
to the same Release as the Linux pair, together with a byte-identical copy under
the durable name `overdraw-web.zip` (+ its own `.sha256`) so the
`releases/latest/download/` link above works for the web build too. Flat means
`unzip` gives you the files directly, which is what itch.io wants and what a Pages
`docs/` folder wants.

**Serving it.** A browser will not run the wasm from `file://` — serve the folder:

```bash
cd export/web && python3 -m http.server 8000     # then open http://localhost:8000
```

**The CLI is not in the web build, and cannot be.** A browser page gets no command
line and no stdin, so there is nothing for `scripts/cli/cli_runner.gd` to read;
`++ --cmd` is a native-export feature (Linux, Windows, macOS). The rules engine
underneath it is the same one the web game plays, so a driver that needs the CLI
against a browser build should drive the UI instead.

Any plain static host works (GitHub Pages, itch.io, `python3 -m http.server`).

**Why `variant/thread_support=false`.** Godot's default web build uses
SharedArrayBuffer + Web Threads, and browsers only hand that out to a page that
is *cross-origin isolated*, i.e. one served with `Cross-Origin-Opener-Policy:
same-origin` and `Cross-Origin-Embedder-Policy: require-corp`. Those headers are
not available on itch.io and need extra config on Pages, so the preset asks for
the single-threaded variant. That makes Godot pick the `web_nothreads_release`
template (the tpz carries both: `web_release.zip`, `web_nothreads_release.zip`,
plus the `_debug` and `web_dlink_*` ones), and the exported page then runs on
plain static hosting with no special headers. The tradeoff is that the game runs
its main loop on the browser's main thread; for a card game that is invisible.
The exported page is the thread-free variant iff
`grep 'GODOT_THREADS_ENABLED = false' index.html` matches — which is one of the
things the CI smoke test asserts.

**What the CI smoke tests check.** Four gates, all against the shipped zip. The
byte-level one: the checksum verifies side by side, the four files exist and are
non-empty, `index.wasm` starts with the wasm magic bytes `00 61 73 6d`,
`index.html` is the thread-free shell, and all four answer `200` when the
unzipped folder is served over HTTP. The browser one then boots those served
bytes in headless Chrome (chromedriver driven over the W3C HTTP API from the
stdlib, software WebGL2 via swiftshader) and greps the engine's own console
output for

```
Godot Engine v4.8.stable.official.6b1d9928d - https://godotengine.org
OpenGL API OpenGL ES 3.0 (WebGL 2.0 (OpenGL ES 3.0 Chromium)) - Compatibility - Using Device: WebKit - WebKit WebGL
```

The engine-version part of the first line is not a literal in the workflow: the
step greps `Godot Engine v${GODOT_VERSION}.`, so bumping the pin follows it for
free. plus the canvas carrying engine-assigned size attributes and the status overlay
being gone — i.e. the wasm instantiated, the `.pck` loaded and the main loop
ran. The same session then moves and clicks a real synthesized pointer and
diffs the frames: clicking START must swap the menu for the table, and clicking
empty menu space must change nothing (hovering START is reported as evidence that
the point is over a control, not gated on).

The two phone gates, added in PR #57, read the same zip at a handset's size: a
build that boots and answers the mouse at 1280x720 can still be unusable on a
phone, and nothing else in the job would notice. `Check the phone
contract in the packaged artifact` unzips the shipped `index.html` — "the FINAL
artifact, not the file the patcher just inspected" — and greps it for the meta/CSS
the shell patch writes: exactly one viewport meta locked to `width=device-width`,
`viewport-fit=cover` and `user-scalable=no`, one `overdraw-mobile` marker, and the
thread-free config line. This is the gate that catches an unpatched page. `Smoke
test web build in a phone-emulated browser` then lays that page out in real Chrome
at 390x844 with touch, and asserts the canvas fills the viewport and that a
synthesized touch tap on START moves the UI where a tap on empty space does not.
What neither phone gate can see is pinch-zoom and the notch: "headless Chromium's
mobile emulation cannot pinch-zoom a page and reports zero safe-area insets", so
pinch and safe-area behaviour rests on the meta/CSS contract the grep gate
enforces (its geometry measured by hand, README "On a phone") plus optional
on-device checks — a stated gap, not a faked pass.

**Clicking used to be broken, and is now gated.**
[#20](https://github.com/JonasHeinickeBio/overdraw/issues/20) swallowed every
mouse event in the web build (and, sharing the picking code, the windowed one):
a full-screen `MarginContainer` that `_ready()` left visible sat above `menu` in
the root's child order, and `Viewport::_gui_find_control_at_pos` returns the
first control that is visible, contains the point and is not
`MOUSE_FILTER_IGNORE` — a `Container` defaults to `MOUSE_FILTER_PASS`, which
still counts as the hit, so that layer won every pick and no menu control ever
saw an event. `scripts/ui/main.gd` now keeps that layer as its own node
(`table_root`) with `MOUSE_FILTER_IGNORE`, so hiding the table cannot leave an
invisible hit-test blocker behind. The regression guards are
`tests/test_ui_picking.gd` (real `InputEventMouseButton` through
`root.push_input` at the 1280x720 design size) and the frame-diff clicks in the
Chrome step above.

## Play in the browser (GitHub Pages)

**▶ <https://jonasheinickebio.github.io/overdraw/>** — the same web build the
Release assets carry, deployed by the `deploy` job of
`.github/workflows/release.yml` on every `v*` tag. It runs with `needs: export`,
so a build reaches that URL only after all four web smoke gates above are green,
and it ships the downloaded zip (checksum re-verified, root-flat unzip) rather
than a second export.

The site is configured with `build_type: workflow`: the artifact
`actions/upload-pages-artifact` uploads *is* the source, so no branch is ever
published (no `gh-pages`, no `/docs` folder) and a `workflow_dispatch` run of
the Release workflow leaves Pages alone. To check the route again:

```bash
gh api repos/JonasHeinickeBio/overdraw/pages --jq '{build_type, html_url}'
```

The served page needs nothing special, for the same reason any other static host
does: no COOP/COEP headers, because the build is the thread-free variant. Pages
answers `content-type: application/wasm` for `index.wasm`, which is what
`WebAssembly.compileStreaming` requires.

## Tested Godot versions

Engine-compatibility spike, 2026-12-29, against `main` at `ddbf751`. Each row is a
fresh `git archive` copy of the project driven by that engine's official linux
x86_64 editor build: `tools/check.sh` (import → parse-check → GUT → headless boot
→ headless UI drive) plus the one-shot CLI (`cmd new 0 3 7`, `cmd sim 10 3 7`,
`json` / `jsonl` spot-checks). Every row below is a **full `tools/check.sh` exit
0** — the whole gate, not a hand-picked step. The spike ran the six stable rows on
the then vendored GUT 9.4.0 and changed no project files; the 4.9-dev1 row is a
separate probe, run on the current GUT 9.7.1. It has since been acted on: as of
**v0.2.0 (2026-12-30)** the project pins **Godot 4.8-stable + GUT 9.7.1**
(`project.godot`, `ci.yml` and `release.yml` all moved together).

| Godot | Import | GUT | Tests | CLI | `check.sh` | Notes |
|-------|--------|-----|-------|-----|------------|-------|
| 4.3-stable | clean, no stderr | 9.4.0 | 135/135, 4751 asserts | all modes exit 0 | 5/5 pass | spike control row; import writes no sidecars |
| 4.4.1-stable | clean, no stderr | 9.4.0 | 135/135, 4751 | all modes exit 0 | 5/5 pass | first `.uid` sidecars: 88 new files, 12 tracked `.import` files rewritten |
| 4.5.2-stable | clean, no stderr | 9.4.0 | 135/135, 4751 | all modes exit 0 | 5/5 pass | 21 tracked `.import` files rewritten, now including `icon.svg.import` |
| 4.6.3-stable | clean, no stderr | 9.4.0 | 135/135, 4751 | all modes exit 0 | 5/5 pass | GUT 9.4.0 logs one `SCRIPT ERROR` at load (see below); GUT 9.6.1 here is 5/5 with a clean log |
| 4.7.2-stable | clean, no stderr | 9.4.0 | 135/135, 4751 | all modes exit 0 | 5/5 pass | same `SCRIPT ERROR`; same sidecar churn as 4.6.3; GUT 9.7.1 here is 5/5 with a clean log |
| **4.8-stable** (project on this version) | clean, no stderr | spike: 9.4.0 · **now: 9.7.1** | spike: 135/135, 4751 · **now: 156/156, 4917** | all modes exit 0 | 5/5 pass | spike row used 9.4.0 and logged one `SCRIPT ERROR`; the project now ships 4.8 + 9.7.1, re-measured 2026-12-30 (v0.2.0) with a clean log — 0 stderr gate lines |
| 4.9-dev1 | clean, no stderr | 9.7.1 (as vendored) | 184/184, 5019 asserts | all modes exit 0 | full gate green (6/6 stages) | dev snapshot `4.9.dev1.official.1d0a6fe97`, probed 2026-12-30 against `main` at `64e056b`; **not a pinned pairing** — the whole current gate is green and GUT 9.7.1 loads with 0 filtered error lines (no `gut_loader.gd:35` quirk); its only side effect is one-time: the first import adds `use_missing_glyph=false` to the 12 GUT font `.import` sidecars (no `.uid` churn), so `git status` is dirty until they are re-committed |

No game-code change was needed for any version, and no engine printed a
deprecation warning for anything in `scripts/`, `scenes/` or `tests/` — up to and
including 4.8. Game output is engine-independent too: `cmd sim 10 3 7`, its `jsonl`
export and the `json` snapshots came out byte-identical on all six builds, and the
4.8 bump did not change CLI output either (verified against the documented README
session for v0.2.0).

Two things the engine move had to settle, neither of them in the game code — both
now resolved in v0.2.0.

**GUT moves with the engine, not ahead of it.** Vendored 9.4.0 passed the suite on
every engine up to 4.8, but from 4.6 up it logged `SCRIPT ERROR: Trying to assign
value of type 'Nil' to a variable of type 'bool'` once per run at
`addons/gut/gut_loader.gd:35`: Godot 4.6 removed the
`debug/gdscript/warnings/exclude_addons` setting, so `ProjectSettings.get()`
returned `null` and GUT assigned it to a typed `bool`. The suite survived it, and
until PR #34 `check.sh` could not see it because stage 3 gated only on the exit
code. Pairings verified with the full gate on the spike tree: 4.5.2 + GUT 9.5.0,
4.6.3 + GUT 9.6.1 and 4.8 + GUT 9.7.1, each 5/5 with a clean log. Bumping the addon
alone was never an option — a newer GUT does not load on an older engine (9.5.0
fails to parse against 4.3 and 4.4.1, 9.7.1 against 4.3), which is the failure mode
`AGENTS.md` flags. v0.2.0 therefore moved the engine and the vendored addon in one
PR: **Godot 4.8 + GUT 9.7.1**, and the new loader (which uses 4.6+'s
per-directory include/exclude API) reads `exclude_addons` no longer, so the log is
clean — stage 3 on the shipped pairing filters **zero** lines. `tools/check.sh`
keeps its engine-conditional `gut_loader.gd:35` allowlist as a guard for a future
mismatched pairing (old GUT on a new engine); it only fires ≥ 4.6 and no longer on
this project's pinned pair.

**`*.uid` sidecars dirty the tree from 4.4 on.** The first import writes one
`<script>.gd.uid` per `.gd` file and rewrites tracked `.import` sidecars to add the
keys that engine's importers gained — 4.4 adds `keep_rounding_remainders` to the 12
GUT font files; 4.5 and later also add `compress/uastc_level`,
`compress/rdo_quality_loss` and `process/channel_remap/*` (plus, on 4.8,
`compress/high_quality_mode` and two `mipmaps/*` keys), to `icon.svg.import` and
the addon's own image/font sidecars. A second import changes nothing, so it is a
one-time diff per version. The v0.2.0 decision (board task `uid-sidecars-policy`)
is to **commit them**: the import side-effects and the vendored addon's own sidecars
are now in the tree, so a 4.8 `tools/check.sh` leaves `git status` clean and script
references keep stable UIDs across machines. `.gitignore` still covers only
`.godot/`; there is no `*.uid` ignore rule.

Now covered by v0.2.0 (was out of scope for the spike): the 4.8 export templates and
the whole release pipeline — the Linux binary and the Web/WASM build export on 4.8,
the headless-Chrome boot plus the synthesized-click gate pass (the engine-banner grep
derives from `GODOT_VERSION`, so it needed no code change), and Pages redeploys to
the new build. Still not covered: the Windows/macOS editors.
