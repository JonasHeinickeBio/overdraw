# Building a release binary

`.github/workflows/release.yml` exports **three** builds on every `v*` tag (and on a
manual run, which produces only the artifacts): a Linux x86_64 binary, a Windows
x86_64 binary, and a browser (HTML5/WASM) build. It installs the same Godot
**4.8-stable** editor `ci.yml` tests against plus the matching
`export_templates.tpz`, keeps the Linux, Web and Windows-x86_64 templates in
`~/.local/share/godot/export_templates/4.8.stable/`, and runs
`godot --headless --export-release` once per preset.

`export_presets.cfg` is **committed**: it is the single source of truth for all
three presets, and the workflow exports straight from it (a `Check export presets`
step fails the job if the file, or one of the three preset names it looks up, has
gone missing). A local build is therefore the same command CI runs:

```bash
godot --headless --editor --quit --path .   # import first: the export needs .godot/
mkdir -p build && godot --headless --path . --export-release "Linux/X11" build/overdraw.x86_64
```

Committing it is safe because every `export_path` in the file is **relative**
(`build/overdraw.x86_64`, `export/web/index.html`, `build/overdraw.exe`): there is
no machine-local byte in it, a checkout exports what the release job exports, and a
preset change is a reviewable diff instead of a heredoc edit in a workflow file.

**The caveat that used to justify generating it:** opening *Project ▸ Export…* in
the Godot editor GUI can rewrite the file — the editor owns it and re-serialises
what it displays, including keys its own version knows about. The headless commands
above leave it byte-identical (measured on 4.8: import and all three
`--export-release` runs, md5 unchanged). If the Export tab did touch it, read the
`git diff` before committing anything: do not carry incidental editor churn into
the repo, and if the change is a real preset edit, export and run it locally before
committing it.

For the Windows preset locally, the same two `windows_release_x86_64*` template
members have to be in `~/.local/share/godot/export_templates/<ver>.stable/` —
either through the editor's *Export ▸ Resources…* ▸ "Manage Export Templates", or
by unzipping them out of the tpz the way the workflow does.

**Assets:** `overdraw.x86_64` (~76 MB on 4.8, `embed_pck=true` so the game data lives in
the binary — no separate `.pck`) and `overdraw.x86_64.sha256`; `overdraw.exe`
(~105 MB, same embedded pack) with `overdraw.console.exe`, each with its
`.sha256`; and the web zip, below. `tests/` and `addons/gut/` are excluded from
every export.

**Durable download URLs.** Every native build is also published under a fixed,
version-free path — `releases/latest/download/` redirects to the newest `v*` tag, so
these links never rot. Linux binary (which *is* the agent CLI): `overdraw.x86_64` and
its `overdraw.x86_64.sha256`; Windows: `overdraw.exe`, `overdraw.console.exe` and
their sidecars; Web (HTML5) build: `overdraw-web.zip` and `overdraw-web.zip.sha256`.
Grab and run the binary in one line:

```bash
curl -fsSL -o overdraw https://github.com/JonasHeinickeBio/overdraw/releases/latest/download/overdraw.x86_64 && chmod +x overdraw
```

`overdraw-web.zip` (then `unzip`) is the browser build; verify any asset with its
`.sha256` (`sha256sum -c`).

One caveat about that list, because the durable contract is only worth what its
gate is worth: the `verify-latest-downloads` job checks the **four** names
`overdraw.x86_64`, `overdraw.x86_64.sha256`, `overdraw-web.zip`,
`overdraw-web.zip.sha256` on every push to `main`, and it does not yet include the
Windows pair. It cannot — the job reads the release that is *live*, and no live
release has ever carried an `overdraw.exe`, so adding it would have gone red on the
merge that added it. The Windows names join that list in the release after the one
that first ships them, which is the point at which a missing or renamed
`overdraw.exe` becomes a broken promise worth failing a merge over.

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

## Windows build

Third preset, same engine, same import cache, same committed presets file:

```bash
mkdir -p build && godot --headless --path . --export-release "Windows Desktop" build/overdraw.exe
```

**The leg is cheap, and the job's own log is the receipt.** `export_templates.tpz`
for 4.8-stable is **1,351,038,273 bytes** and already contains every platform, so
Windows costs no extra download: the job was paying for all 1.35 GB before this change
existed, to extract the Linux and Web members and throw the rest away. Only two of the
twelve `windows_*` members are extracted — `windows_release_x86_64.exe` (104,544,768
bytes on disk, 37,350,836 of them inside the tpz) and
`windows_release_x86_64_console.exe` (193,225) — and the step that fetches the archive
and unpacks Linux + Web + Windows + `version.txt` prints its own numbers — 13 s for the
step, **5 s** of it the unzip, 746,361,651 bytes of templates installed for the three
platforms. Measured in the dispatch run of 2026-12-30 that shipped this shape, step
windows from the job log:

| Step | Time |
| --- | --- |
| Install Linux, Windows and Web export templates (1.35 GB fetch + unzip) | 13 s |
| Export Linux/X11 | 3 s |
| **Export Windows Desktop** | **3 s** |
| **Verify Windows export** (PE + pack, against the Linux binary) | <1 s |
| **Smoke test Windows build (wine)** — 25 s apt, 7 s prefix, boot, CLI session | **33 s** |
| Upload Windows artifact | 4 s |
| The whole `export` job: three builds, the wine run, five browser gates, uploads, notes dry pass | **116 s** |

For comparison, the same job's two-platform self on the `v0.2.4` tag took **89 s**,
against a `timeout-minutes: 30` ceiling. Almost all of the added twenty-seven seconds is
`apt` fetching wine, which buys the runtime proof below; the variance there is wide
(25 s in this run, 32 s in the one before it, 57 s in the run that first measured it, on
a 199 MB package set) and it is the only part of the leg that is not seconds. There is no cache in front of the tpz or
the templates, because the tpz is fetched whole on every run anyway and this workflow
configures no runner-side cache for it.

Cross-exporting from Linux needs no Windows toolchain: the templates are prebuilt,
`embed_pck` appends the pack to a copy of the template, and the version resource and
icon are rewritten in-process by the exporter. No mingw, no signing, and the export
itself needs no wine either — wine shows up only once the bytes exist.

**Two files, because one exe is not enough.** `overdraw.exe` is a GUI-subsystem
executable — that is what the official release template is — so a terminal that runs it
gets a game window and **no stdout**. This project's shipped native binary is also its
agent CLI, and `debug/export_console_wrapper=2` is what makes the export copy the
template's console-subsystem stub out next to it as `overdraw.console.exe` (Godot
inserts `.console` before the extension; the name is derived, not configurable). On
Windows, run **`overdraw.console.exe`** for CLI work (`overdraw.console.exe --headless
++ --cmd "new 1 2 42" --cmd status`) and either one for the game. The stub is 90,313
bytes after its own resources are rewritten; it launches the game, it does not contain
it.

**Unsigned, and that is a fact, not an oversight.** `codesign/enable=false`: there is
no Authenticode certificate in this pipeline, so Windows will show a SmartScreen
warning on first run. Code signing needs a key and a timestamp authority, which is a
purchase decision, not a workflow step.

### What CI proves about the Windows binary

Two gates, in this order. `Verify Windows export` proves the bytes:

| Check | Why it is worth anything |
| --- | --- |
| PE32+ header, machine `0x8664`, subsystem 2 (GUI) for `overdraw.exe` and 3 (console) for `overdraw.console.exe` | the file is what its name claims, and the console stub really is the terminal one |
| the embedded pack's own trailer (`u64 pack size` + `GDPC`) agrees with the file length | the pack is where the exporter says it is |
| every entry's bytes hash to the md5 its directory records | the payload is intact, not just the table describing it |
| no entry points outside the file | the pack cannot reference data that is not shipped |
| the pack's file table — paths, sizes, md5s — is **identical to the Linux binary's**, and contains `project.binary`, `scenes/main.tscn.remap`, `scripts/cli/cli.gdc`, `scripts/cli/cli_runner.gdc` | the game inside the `.exe` is the same game the Linux smoke step booted and played seconds earlier, in the same job |

Measured in that run: 34 pack entries carrying **113,617 bytes** of game data, identical
on both sides. The pack block is 116,308 bytes in `overdraw.exe` against 116,300 in the
Linux binary — the 8-byte difference is the pack's own directory alignment, not
content, which is why the gate compares file tables entry by entry instead of comparing
block sizes. The executable is **104,556,128 bytes** against the template's 104,544,768:
the pack is appended and the PE resources are rewritten in place, so a size
diff against the template says nothing about what shipped.

Then `Smoke test Windows build (wine)` **runs it** — installs wine64 into the job when
the image has none, boots the export, plays the same CLI session out of it, and prints
what it did (verbatim from the green dispatch of the shipped shape, 2026-12-30):

```
windows smoke: installed wine64 via apt in 25s
windows smoke: launcher /usr/bin/wine64 (wine-10.0 (Ubuntu 10.0~repack-12ubuntu1))
windows smoke: wine prefix ready in 7s
windows smoke: booted in 1s
windows smoke: CLI session played in 0s. Linux and Windows 'Round 1' lines, same seed:
  --- Round 1 | phase: TURN | deck: 91 left ---
  --- Round 1 | phase: TURN | deck: 91 left ---
windows smoke: overdraw.exe boots and plays a fixed-seed game under wine
```

Same exported binary, same `--headless` session the Linux smoke plays a few steps
earlier, same fixed seed — and the two round lines above are the two logs greps out of
`cli.log` and `win-cli.log`, printed next to each other because a divergence in the
*game*, not just in the exit code, is the thing worth seeing. They are identical. The
step is fatal from the moment a launcher exists: no engine banner, no round line, or a
non-zero exit fails the release. Godot's exit-time RID/ObjectDB leak report appears in
the wine log too (the same known baseline the Linux smoke filters, documented above)
and is not what this gate reads.

The measurement run that justified the gate printed, before any of it was a check:
`overdraw.exe --headless --quit-after 5 -> 0s (rc=0)` with
`banner: Godot Engine v4.8.stable.official.6b1d9928d`, and a CLI session of `0s (rc=0)`
carrying one `Round 1` line.

Two measured details worth knowing before changing that step. The runner image has
**neither** `wine` **nor** `wine64` (`command -v` finds nothing before the install), and
apt's `wine64` package installs `/usr/bin/wine64` while leaving plain `wine` to the
`wine` metapackage, which wants `wine32` and an i386 architecture the image does not
enable — so the step resolves `command -v wine || command -v wine64`, and a version of
this gate that looked only for `wine` would have printed "unproven" on a runner that
could run the asset. And the install is the whole cost: 25–57 s of apt, 7–9 s of prefix,
under a second per run. The prefix is ~1.2 GB on disk, ephemeral on a hosted runner and
nothing else.

The install is the only part that is allowed to be non-fatal: if the mirror is down, the
structural gate has already passed, so a failed `apt` prints a warning annotation and the
release ships with the runtime unproven *that time*. Everything after a launcher exists
is fatal.

### What CI does not prove about it

wine is not Windows. `--headless` runs Godot's dummy renderer, exactly as it does on
Linux, so the boot-and-play gate proves the executable loads, the engine starts, the
pack opens, and the rules engine plays a game through the CLI — it does not prove the
windowed path on a real desktop driver, shell behaviour, or anything about SmartScreen
and antivirus. The first human run of `overdraw.exe` on real Windows is still an
observation nobody has reported. What changed is where the uncertainty sits: the bytes
are proven, the binary is proven to execute a game session, and what remains unproven
is the part of Windows that wine does not implement.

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
`++ --cmd` is a native-export feature (Linux, Windows, macOS). On Windows it needs
the console stub — see `overdraw.console.exe` in the Windows section above. The rules
engine underneath it is the same one the web game plays, so a driver that needs the
CLI against a browser build should drive the UI instead.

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
byte-level one: the checksum verifies side by side, the seven files the page and
its manifest reference exist and are non-empty (`index.html`, `index.js`,
`index.wasm`, `index.pck`, `manifest.json` and the two icons), `index.wasm`
starts with the wasm magic bytes `00 61 73 6d`, `index.html` is the thread-free
shell, and all seven answer `200` when the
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

## The web shell contract

Godot writes the page; two steps of the release job then write into it, and the
gate that follows each one is what keeps a passing build honest. Both patchers
are idempotent (each returns early on its own marker) and both are run **twice**
in CI to prove that, because a step that double-injects on a re-run is a step
that will double-inject on a retry.

`Patch web shell for phones` locks the viewport and pins the scroll
([#57](https://github.com/JonasHeinickeBio/overdraw/pull/57)); its contract is
the grep gate described above. `Enhance web shell metadata` — which must run
*after* every other edit to the page, for a reason that appears below — adds what
the export does not:

| Written | Value | Where the value comes from |
| --- | --- | --- |
| `og:type` / `og:site_name` / `og:title` / `twitter:title` | `Overdraw` | `config/name` in `project.godot` |
| `description` / `og:description` / `twitter:description` | the game's own blurb | `config/description` in `project.godot` |
| `og:url`, `og:image`, `twitter:image` | the Pages URL + `index.apple-touch-icon.png` | the URL is a build input; the icon is the export's own file |
| `twitter:card` | `summary` | the largest square PNG the export ships is 180×180; `summary_large_image` wants 600×316, and asking for it would show a stretched splash instead of the game |
| `theme-color` | `#5bb87a` | the `HIT (draw)` button colour in `scripts/ui/main.gd` |
| `manifest.json` + `<link rel="manifest">` | `background_color` `#1b1e2b`, `theme_color` `#5bb87a`, icons `128x128` and `180x180` | `const BG` and the button colour in `scripts/ui/main.gd`; each `sizes` string is read back out of that PNG's IHDR chunk |
| a `Content-Security-Policy` meta | see below | the sha256 of the shell's own inline boot script, computed at build time |

Nothing in that table is typed into the workflow: the step `sed`s the five values
out of `project.godot` and `scripts/ui/main.gd` and hands them to the patcher as
`SHELL_TITLE`/`SHELL_DESC`/`SHELL_THEME`/`SHELL_BG`. That is the whole design —
a page that describes a green table it no longer has is worse than no page, and
an anchor that moves should fail the release rather than silently date the site.
The patcher refuses to run on an empty value ("that anchor has moved"), so a
rename in `main.gd` goes red in CI, which is the desired outcome.

The favicon needs no work and none was added: the export already ships exactly
one `rel="icon"` (the 128 PNG) and one `rel="apple-touch-icon"` (the 180 PNG),
and the step asserts each is still there **once**. Likewise the icon `sizes` are
read from the files, so a manifest cannot claim a size the folder does not have.

**What is deliberately not claimed:** this build is not installable as a PWA.
Chrome wants a `512x512` (or `maskable`) icon and a service worker before it
offers "add to home screen"; the export ships neither, and generating a 512 from
`icon.svg` would mean drawing an asset in CI that no artist made. The manifest is
still worth linking — it is what names the bookmark and paints the phone's splash
— but nobody should read its presence as installability.

### Content Security Policy, and why it travels as a `<meta>`

GitHub Pages serves this folder as static files and gives no way to set a
response header on them, so `<meta http-equiv>` is the only CSP available.
That is a real limit, not a detail: a meta policy cannot use `frame-ancestors`,
`sandbox`, `report-uri` or `upgrade-insecure-requests`, it only governs what the
parser has not already seen, and anything a server ought to enforce still has to
be enforced by a server. What it does buy is the one thing worth having here — an
inline script that is not the one the build wrote does not run.

The policy the step injects, with the hash filled in at build time:

```
default-src 'self';
script-src 'self' 'sha256-…' 'wasm-unsafe-eval';
style-src 'self' 'unsafe-inline';
img-src 'self' data: blob:;
connect-src 'self' blob: data:;
worker-src 'self' blob:
```

Every source expression there was measured against the exported 4.8 shell in
Chrome for Testing 159, not inferred from the spec. The boot script is hashed
rather than the policy opened with `'unsafe-inline'`, which is why this step runs
last: the hash has to be taken over the bytes that will actually ship.

| Expression | Load-bearing? | What happens when it is removed |
| --- | --- | --- |
| `'sha256-…'` in `script-src` | yes | the page never boots; Chrome prints `Executing inline script violates … 'script-src 'self' 'wasm-unsafe-eval'. Either the 'unsafe-inline' keyword, a hash ('sha256-…'), or a nonce ('nonce-…') is required` |
| `'wasm-unsafe-eval'` | yes | the page never boots (the wasm compile is refused) |
| `'unsafe-inline'` in `style-src` | yes | refused, and the phone rules go with it: the shell carries its CSS in one inline `<style>` that `Patch web shell for phones` appends to, so no stable hash of it exists; `Applying inline style violates …` and position/overflow revert |
| `blob:` in `img-src` | yes | `Loading the image 'blob:…' violates …` — the engine builds its cursor and window-icon PNGs as blobs and reads one back as an `<img>` |
| `data:` in `img-src` / `connect-src`, `blob:` in `connect-src`, all of `worker-src` | no, for the boot path | the game still boots clean. Kept because they cost nothing and the audio worklet and blob URLs are on the interactive path, which the click gates do not exercise |

Two gates keep this honest, both against the packaged zip.
`Check the phone contract in the packaged artifact` re-hashes the boot script as
it ships and fails if the policy's hash no longer matches it — which catches
anything that edits the page after the metadata step, and which is exactly the
failure mode that would brick a release. And the desktop Chrome step, after its
clicks, first fails on any `Content Security Policy` console line (the policy
must not block the game) and then asks the live page to run a script *it* just
wrote: that script matches no hash, so a browser applying the policy does not run
it. Measured on the same Chrome and chromedriver the runner uses: with the policy
in place the probe prints `CSPENFORCE injected inline script ran=not-run` and the
step passes; with the meta line deleted from the packaged page the same probe
prints `ran=RAN` and the step goes red. A CSP that had quietly stopped being
applied — a dropped tag, a policy pushed below the parser's reach — therefore
fails the release instead of shipping a false sense of one.

On a host that can set headers (a CDN, itch.io with the right configuration, an
origin of your own), prefer the same string as a `Content-Security-Policy`
response header, which the browser enforces on the whole document rather than
from wherever the tag appears in it. The `Web (HTML5) build` section above
explains why the thread-free export needs no COOP/COEP headers at all, so this
is the only header real hosting would want to add.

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

## Release notes come from the changelog

The body of a GitHub Release is generated, not typed. `Fill release notes from the
changelog` takes the section for the tag being built — `## [X.Y.Z]` up to the next
`## [` heading (or up to the `[X.Y.Z]: url` reference lines the file ends with),
trailing blank lines trimmed — out of the `CHANGELOG.md` **in that tag's own
checkout**, fronts it with the durable download URLs, and sets it with
`gh release edit --notes-file`. The per-asset "what is this file, how do I run it"
text stays, as the footer of that body and as the fallback: `Attach to GitHub
Release` creates the release with it, so if the extraction finds nothing the release
keeps a body that is accurate rather than one that is specific and wrong. That
failure is a `::warning::` annotation and a green job, deliberately — the assets are
already uploaded by then, and a release with stale prose beats a red pipeline over a
heading that moved.

Two things fall out of this shape and are worth knowing before editing either file:

- **Cutting the release section is what writes the release notes.** A tag whose
  `CHANGELOG.md` has the change only under `## [Unreleased]` gets an
  `[X.Y.Z]`-shaped body saying nothing, so the version section has to exist in the
  tagged commit — which it does, because the tag is cut on the commit that writes it.
- **The extraction is gated where there is nothing to gate.** On `workflow_dispatch`
  there is no release to edit, so the same awk runs over `main`'s changelog as a dry
  pass whose output is printed and whose failure is fatal. That is the only way to
  test a tag-only step on a branch, and it is what proves the extractor on a PR
  before the PR can merge.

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
the new build. Also now covered, and by the release job rather than by a spike: the
Windows x86_64 export, which the release job now also runs under wine (see the Windows
build section). Still not covered: macOS exports, and the windowed path of the Windows
one — the pipeline proves the bytes and proves a headless game session, not the first
click of a real desktop driver.
