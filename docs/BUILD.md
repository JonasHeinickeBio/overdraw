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

**What the CI smoke test checks** (no browser on the runner): the checksum
verifies side by side, the four files exist and are non-empty, `index.wasm`
starts with the wasm magic bytes `00 61 73 6d`, `index.html` is the thread-free
shell, and all four answer `200` when the unzipped folder is served over HTTP. A
real engine boot is verified out of band: loading the served folder in headless
Chromium prints

```
Godot Engine v4.3.stable.official.77dcf97d8 - https://godotengine.org
OpenGL API OpenGL ES 3.0 (WebGL 2.0 (OpenGL ES 3.0 Chromium)) - Compatibility - Using Device: WebKit - WebKit WebGL
```

and the status overlay disappears, which is what `engine.startGame()` resolving
looks like — i.e. the wasm instantiated, the `.pck` loaded and the main loop ran.

**Known gap:** the exported page boots and draws the menu but does not react to
mouse clicks — tracked in [#20](https://github.com/JonasHeinickeBio/overdraw/issues/20).
It is not the web build; the bug is in `scripts/ui/main.gd`, which this pipeline
only packages. `_build_table()` ends with `table = margin`, so `_ready()`'s
`table.visible = false` hides the inner `MarginContainer` and leaves the **outer**
full-screen `VBoxContainer` (root child index 2, so it is picked above the menu)
visible. `Viewport::_gui_find_control_at_pos` returns the first control that is
visible, contains the point and is not `MOUSE_FILTER_IGNORE`. A `Container`
defaults to `MOUSE_FILTER_PASS` ("all containers should let mouse events pass by
default" — but PASS still counts as the hit control; only IGNORE is skipped), so
that full-rect container wins every pick and no menu control ever sees an event.
Measured in the browser: a click
inside START's own rect leaves the hover empty and the canvas unchanged; adding
one line — `(table.get_parent() as Control).mouse_filter = MOUSE_FILTER_IGNORE`
in `_ready()` — makes START, HIT and STAY work through real mouse events. The
proper fix is structural and belongs to `ui-table-layout`: stop reparenting
`table` to the margin so that hiding it hides the whole table screen, which also
repairs the table's layout (the same line is why the five rows render in one band
at the top of the window). The desktop window builds this same tree, so it is
affected the same way; a headless run cannot show that, because the dummy window
is 64x64 and events outside it are dropped before picking.
