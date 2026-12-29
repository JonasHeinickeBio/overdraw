#!/usr/bin/env bash
# Overdraw quality gate — the one command that answers "is this green?".
#
# No Python lives in this repo, so the usual ruff / mypy / pytest gates do not
# apply. Their Godot equivalents, in order:
#
#   1. import       godot --headless --editor --quit
#                   compiles every script and generates the class_name cache
#                   (.godot/global_script_class_cache.cfg) that the checks
#                   below, the CLI wrapper and the tests all depend on.
#   2. parse check  godot --headless --check-only --script <file>, once per
#                   .gd file. The import step *prints* parse errors but still
#                   exits 0, so it is not a gate by itself; --check-only exits
#                   non-zero on a parse error.
#   3. tests        GUT (vendored in addons/gut) over res://tests.
#                   The exit code alone lies on Godot, so this greps the log too.
#   4. GUI boot     godot --headless --quit-after 20 runs the real main scene:
#                   scenes/main.tscn plus the whole programmatic UI in
#                   scripts/ui/main.gd. Nothing else here touches that code.
#   5. UI drive     scripts/tools/ui_smoke.gd instantiates the same scene and
#                   calls the handlers the buttons are wired to (START, HIT,
#                   STAY, NEXT ROUND, action target, bot timer).
#
# Steps 4 and 5 gate on stderr, not just the exit code, because Godot exits 0
# even when a script blew up at runtime (proved below) — and they run under a
# timeout, because a script error that stops a SceneTree script before its
# quit() call leaves the engine running forever.
#
# Usage: tools/check.sh    (run it from anywhere; paths resolve themselves)
#        GODOT=/path/to/godot tools/check.sh
set -euo pipefail

SELF="${BASH_SOURCE[0]}"
if RESOLVED="$(readlink -f -- "$SELF" 2>/dev/null)" && [ -n "$RESOLVED" ]; then
	SELF="$RESOLVED"
fi
ROOT="$(cd -- "$(dirname -- "$SELF")/.." && pwd)"

BIN="${GODOT:-}"
if [ -z "$BIN" ]; then
	for candidate in godot godot4; do
		if FOUND="$(command -v "$candidate" 2>/dev/null)"; then
			BIN="$FOUND"
			break
		fi
	done
fi

if [ -z "$BIN" ] || [ ! -x "$BIN" ]; then
	echo "FAIL: no usable Godot 4.3+ binary (found: '${BIN:-none}')." >&2
	echo "      Set GODOT=/path/to/Godot_v4.3-stable_linux.x86_64 and re-run." >&2
	exit 1
fi

if [ ! -f "$ROOT/project.godot" ]; then
	echo "FAIL: $ROOT is not the Overdraw project root (no project.godot)." >&2
	exit 1
fi

echo "== Godot: $BIN ($("$BIN" --version 2>/dev/null || echo 'unknown version'))"

echo
echo "==> [1/5] Project import (compile + class_name cache)"
"$BIN" --headless --editor --quit --path "$ROOT"

echo
echo "==> [2/5] GDScript parse check (--check-only, per file)"
parse_fail=0
checked=0
while IFS= read -r -d '' file; do
	rel="res://${file#"$ROOT"/}"
	checked=$((checked + 1))
	if ! out="$("$BIN" --headless --check-only --path "$ROOT" --script "$rel" 2>&1)"; then
		printf 'FAIL: parse error in %s\n' "$rel"
		printf '%s\n' "$out" | grep -E 'Parse Error|SCRIPT ERROR' | head -5
		parse_fail=1
	fi
done < <(
	find "$ROOT/scripts" -name '*.gd' -print0 2>/dev/null
	[ -d "$ROOT/tests" ] && find "$ROOT/tests" -name '*.gd' -print0 2>/dev/null
	true
)
if [ "$parse_fail" -ne 0 ]; then
	echo "FAIL: parse check"
	exit 1
fi
echo "PASS: $checked script files parse cleanly"

echo
echo "==> [3/5] GUT tests"
if [ ! -f "$ROOT/addons/gut/gut_cmdln.gd" ]; then
	echo "FAIL: GUT is not vendored at addons/gut/ — tests cannot run." >&2
	exit 1
fi
if [ ! -d "$ROOT/tests" ]; then
	echo "FAIL: tests/ is missing — nothing to run." >&2
	exit 1
fi
# Engine and addon versions drift together (docs/BUILD.md): GUT 9.4.0 on Godot
# 4.6+ logs "SCRIPT ERROR: ... gut_loader.gd:35" once per run because 4.6 removed
# debug/gdscript/warnings/exclude_addons, and still exits 0 — a bare exit code
# would ride that through green. So capture the run (tee, not redirect: stage 3
# prints the test count) and gate on its contents as well. Nothing here is
# allowed through: the pinned 4.3 + vendored 9.4.0 baseline logs zero of these.
gut_log="$(mktemp "${TMPDIR:-/tmp}/overdraw-gut.XXXXXXXX")"
gut_status=0
"$BIN" --headless --path "$ROOT" -s res://addons/gut/gut_cmdln.gd \
	-gdir=res://tests -ginclude_subdirs -gexit 2>&1 | tee "$gut_log" || gut_status=$?
gut_errors="$(grep -E 'SCRIPT ERROR|USER ERROR|Parse Error' "$gut_log" || true)"
rm -f "$gut_log"
if [ "$gut_status" -ne 0 ]; then
	echo "FAIL: GUT tests (godot exited $gut_status)"
	exit 1
fi
if [ -n "$gut_errors" ]; then
	echo "FAIL: GUT tests (exit code was clean, but the run logged errors)"
	printf '%s\n' "$gut_errors" | sed 's/^/    | /'
	exit 1
fi
echo "PASS: GUT tests"

# ------------------------------------------------------------ GUI smoke (4/5)
#
# GUT only exercises scripts/core: the whole GUI layer (scripts/ui/main.gd, which
# builds every control in code from scenes/main.tscn) had no automated check at
# all. These two steps boot it headlessly.
#
# Known-clean baseline — what an *error-free* run prints on stderr here, from
# Godot 4.3.stable on this machine (byte-identical across runs of a step; the
# leading counts differ between the two steps because they track the UI built):
#
#   ERROR: 2 RID allocations of type 'PN13RendererDummy14TextureStorage12DummyTextureE' were leaked at exit.
#   ERROR: 1 RID allocations of type 'PN18TextServerAdvanced22ShapedTextDataAdvancedE' were leaked at exit.
#   ERROR: 1 RID allocations of type 'PN18TextServerAdvanced12FontAdvancedE' were leaked at exit.
#   WARNING: 1 RID of type "CanvasItem" was leaked.
#   WARNING: ObjectDB instances leaked at exit (run with --verbose for details).
#
# All five come from the engine's own teardown at exit (the dummy renderer/text
# server of a headless run counting the resources they allocated for our labels),
# not from Overdraw code: they appear on a bare boot of the project, they appear
# with the game logic never touched, and their wording is the engine's. Only the
# first three can trip the error grep below, so the filter is exactly that shape
# and nothing else — every other ERROR:, SCRIPT ERROR or Parse Error line fails
# the gate. The RID *count* is not asserted (it tracks how many card panels the
# UI drew, so it would change with the smoke's own script), but it is echoed on
# the PASS line so a jump is visible in the CI log.
#
# The exit code alone is not a gate: a runtime `Invalid call` in _ready() still
# exits 0, and a script error that skips a SceneTree script's quit() call hangs
# the run — hence the grep plus the timeout.
SMOKE_LEAK_BASELINE='^ERROR: [0-9]+ RID allocations of type .+ were leaked at exit\.$'
SMOKE_TIMEOUT="${SMOKE_TIMEOUT:-90}"
TIMEOUT_BIN="$(command -v timeout || true)"

gui_smoke() {
	# gui_smoke <label> <required-marker-or-empty> <godot args...>
	local label="$1" marker="$2"
	shift 2
	local log status=0
	log="$(mktemp "${TMPDIR:-/tmp}/overdraw-$label.XXXXXXXX")"
	local cmd=("$BIN" --headless --path "$ROOT" "$@")
	if [ -n "$TIMEOUT_BIN" ]; then
		cmd=("$TIMEOUT_BIN" -k 5 "$SMOKE_TIMEOUT" "${cmd[@]}")
	fi
	"${cmd[@]}" >"$log" 2>&1 || status=$?

	local unexpected leaks verdict
	unexpected="$(grep -Ev "$SMOKE_LEAK_BASELINE" "$log" \
		| grep -E 'ERROR:|SCRIPT ERROR|Parse Error' || true)"
	leaks="$(grep -Ec "$SMOKE_LEAK_BASELINE" "$log" || true)"
	verdict=""

	if [ "$status" -eq 124 ]; then
		verdict="hung: still running after the ${SMOKE_TIMEOUT}s timeout"
	elif [ "$status" -ne 0 ]; then
		verdict="godot exited $status"
	elif [ -n "$unexpected" ]; then
		verdict="error output on stderr"
	elif [ -n "$marker" ] && ! grep -qF "$marker" "$log"; then
		# The run was clean but silently did nothing: _ready() never ran, or the
		# driver quit before finishing its checks.
		verdict="never printed its '$marker' marker"
	fi

	if [ -n "$verdict" ]; then
		echo "FAIL: $label ($verdict)"
		# Whatever the reason, show what the run said minus the baseline noise:
		# a bare exit code is not enough to debug a headless Godot failure in CI.
		grep -Ev "$SMOKE_LEAK_BASELINE" "$log" | tail -20 | sed 's/^/    | /'
		rm -f "$log"
		return 1
	fi
	rm -f "$log"
	echo "PASS: $label (${leaks} baseline leak line(s) filtered)"
	return 0
}

echo
echo "==> [4/5] Headless GUI boot smoke (main scene, 20 frames)"
if ! gui_smoke "boot" "" --quit-after 20; then
	echo "FAIL: headless GUI boot"
	exit 1
fi

echo
echo "==> [5/5] Headless UI drive smoke (scripts/tools/ui_smoke.gd)"
if [ ! -f "$ROOT/scripts/tools/ui_smoke.gd" ]; then
	echo "FAIL: scripts/tools/ui_smoke.gd is missing — the UI has no driver." >&2
	exit 1
fi
if ! gui_smoke "ui-drive" "UI_SMOKE_OK" -s res://scripts/tools/ui_smoke.gd; then
	echo "FAIL: UI drive smoke"
	exit 1
fi

echo
echo "PASS: all Overdraw checks (import, parse, tests, GUI boot, GUI drive)"
