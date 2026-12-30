# Building a release binary

`.github/workflows/release.yml` exports **two** builds on every `v*` tag (and on a
manual run, which produces only the artifacts): a Linux x86_64 binary and a
browser (HTML5/WASM) build. It installs the same Godot **4.3-stable** editor
`ci.yml` tests against plus the matching 1.07 GB `export_templates.tpz`, keeps the
Linux **and Web** templates in `~/.local/share/godot/export_templates/4.3.stable/`,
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

**Assets:** `overdraw.x86_64` (~66 MB, `embed_pck=true` so the game data lives in
the binary — no separate `.pck`) and `overdraw.x86_64.sha256`. `tests/` and
`addons/gut/` are excluded from the export.

**Running it** — no repo, no Godot install; `ldd` shows only libc/libm/libpthread,
so headless works with no display server:

```bash
chmod +x overdraw.x86_64 && ./overdraw.x86_64                                        # the game (needs a display)
./overdraw.x86_64 --headless -s res://scripts/cli/cli.gd -- cmd "new 1 2 42" status   # the agent CLI
sha256sum -c overdraw.x86_64.sha256
```

That is the difference from the in-repo `./overdraw` wrapper, which is not a
build: it execs a Godot binary (`$GODOT`, else `godot`/`godot4`) against the
checkout. Use the exported binary where the engine is not installed, the wrapper
while developing. GitHub drops the exec bit on release downloads, hence `chmod`.

## Web (HTML5) build

Same presets file, second preset:

```bash
mkdir -p export/web && godot --headless --path . --export-release "Web" export/web/index.html
```

The output is a **folder of static files**, all named after `export_path`, so it
is `index.html` + `index.js` (the engine loader) + `index.wasm` (~34 MB, the
engine) + `index.pck` (~70 KB, our game data) + the icon/splash PNGs. Godot 4.3
has no `embed_pck` for web — the `.pck` stays a separate file. `export/` is
gitignored like `build/`.

CI zips that folder flat into `overdraw-web-<tag>.zip` (~8 MB — the wasm compresses
well, and it is the whole download) plus a side-by-side `.sha256`, and attaches it
to the same Release as the Linux pair. Flat means `unzip` gives you the files
directly, which is what itch.io wants and what a Pages `docs/` folder wants.

**Serving it.** A browser will not run the wasm from `file://` — serve the folder:

```bash
cd export/web && python3 -m http.server 8000     # then open http://localhost:8000
```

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

**What the CI smoke tests check.** Two gates, both against the shipped zip. The
byte-level one: the checksum verifies side by side, the four files exist and are
non-empty, `index.wasm` starts with the wasm magic bytes `00 61 73 6d`,
`index.html` is the thread-free shell, and all four answer `200` when the
unzipped folder is served over HTTP. The browser one then boots those served
bytes in headless Chrome (chromedriver driven over the W3C HTTP API from the
stdlib, software WebGL2 via swiftshader) and greps the engine's own console
output for

```
Godot Engine v4.3.stable.official.77dcf97d8 - https://godotengine.org
OpenGL API OpenGL ES 3.0 (WebGL 2.0 (OpenGL ES 3.0 Chromium)) - Compatibility - Using Device: WebKit - WebKit WebGL
```

plus the canvas carrying engine-assigned size attributes and the status overlay
being gone — i.e. the wasm instantiated, the `.pck` loaded and the main loop
ran. The same session then moves and clicks a real synthesized pointer and
diffs the frames: clicking START must swap the menu for the table, and clicking
empty menu space must change nothing (hovering START is reported as evidence that
the point is over a control, not gated on).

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
so a build reaches that URL only after both smoke gates above are green, and it
ships the downloaded zip (checksum re-verified, root-flat unzip) rather than a
second export.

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
0** — the whole gate, not a hand-picked step. Nothing here changes the project:
`project.godot`, `ci.yml` and `release.yml` still pin 4.3.

| Godot | Import | GUT | Tests | CLI | `check.sh` | Notes |
|-------|--------|-----|-------|-----|------------|-------|
| 4.3-stable (CI baseline) | clean, no stderr | 9.4.0 (vendored) | 135/135, 4751 asserts | all modes exit 0 | 5/5 pass | control row; import writes no sidecars |
| 4.4.1-stable | clean, no stderr | 9.4.0 | 135/135, 4751 | all modes exit 0 | 5/5 pass | first `.uid` sidecars: 88 new files, 12 tracked `.import` files rewritten |
| 4.5.2-stable | clean, no stderr | 9.4.0 | 135/135, 4751 | all modes exit 0 | 5/5 pass | 21 tracked `.import` files rewritten, now including `icon.svg.import` |
| 4.6.3-stable | clean, no stderr | 9.4.0 | 135/135, 4751 | all modes exit 0 | 5/5 pass | GUT 9.4.0 logs one `SCRIPT ERROR` at load (see below); GUT 9.6.1 here is 5/5 with a clean log |
| 4.7.2-stable | clean, no stderr | 9.4.0 | 135/135, 4751 | all modes exit 0 | 5/5 pass | same `SCRIPT ERROR`; same sidecar churn as 4.6.3; GUT 9.7.1 here is 5/5 with a clean log |
| 4.8-stable (latest as of 2026-12) | clean, no stderr | 9.4.0 | 135/135, 4751 | all modes exit 0 | 5/5 pass | same `SCRIPT ERROR`; GUT 9.7.1 here is 5/5 with a clean log |

No game-code change was needed for any version, and no engine printed a
deprecation warning for anything in `scripts/`, `scenes/` or `tests/` — up to and
including 4.8. Game output is engine-independent too: `cmd sim 10 3 7`, its `jsonl`
export and the `json` snapshots came out byte-identical on all six builds.

Two things to settle when the engine moves, neither of them in the game code.

**GUT moves with the engine, not ahead of it.** Vendored 9.4.0 still passes the
suite everywhere, but from 4.6 up it logs `SCRIPT ERROR: Trying to assign value of
type 'Nil' to a variable of type 'bool'` once per run at
`addons/gut/gut_loader.gd:35`: Godot 4.6 removed the
`debug/gdscript/warnings/exclude_addons` setting, so `ProjectSettings.get()`
returns `null` and GUT assigns it to a typed `bool`. The suite survives it, and
`check.sh` cannot see it because step 3 gates on the exit code and not on stderr —
worth tightening while this is being sorted out. Pairings verified with the full
gate on this same tree: 4.5.2 + GUT 9.5.0, 4.6.3 + GUT 9.6.1 and 4.8 + GUT 9.7.1,
each 5/5 with a clean log. Bumping the addon alone is not an option — a newer GUT
does not load on an older engine (9.5.0 fails to parse against 4.3 and 4.4.1,
9.7.1 against 4.3), which is the failure mode `AGENTS.md` already flags.

**`*.uid` sidecars dirty the tree from 4.4 on.** The first import writes one
`<script>.gd.uid` per `.gd` file (88 of them: scripts, tests and the vendored
addon) and rewrites tracked `.import` sidecars to add the keys that engine's
importers gained — 4.4 adds `keep_rounding_remainders` to the 12 GUT font files;
4.5 and later also add `compress/uastc_level`, `compress/rdo_quality_loss` and
`process/channel_remap/*` to 21 files, `icon.svg.import` among them. A second
import changes nothing, so it is a one-time diff per version — but `.gitignore`
covers only `.godot/`, so on a 4.4+ runner every `tools/check.sh` leaves
`git status` dirty. Decide in the upgrade PR: commit the sidecars (what Godot
intends, and it keeps script UIDs stable across machines) or ignore `*.uid` and
accept that script references stay path-based.

Not covered by this spike: export templates and the release pipeline on 4.4+
(`release.yml` pins both the editor and the `export_templates.tpz` to 4.3, and the
web smoke asserts the 4.3 engine banner), and the Windows/macOS editors.
