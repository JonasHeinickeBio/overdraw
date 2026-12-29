# Building a release binary

`.github/workflows/release.yml` exports a Linux x86_64 build on every `v*` tag
(and on a manual run, which produces only the artifact). It installs the same
Godot **4.3-stable** editor `ci.yml` tests against plus the matching 1.07 GB
`export_templates.tpz`, keeps the Linux templates in
`~/.local/share/godot/export_templates/4.3.stable/`, and runs
`godot --headless --export-release "Linux/X11" build/overdraw.x86_64`.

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
