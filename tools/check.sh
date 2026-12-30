#!/usr/bin/env bash
# Overdraw quality gate — the one command that answers "is this green?".
#
# The game is pure GDScript, so the usual ruff / mypy / pytest gates do not apply
# to it. Their equivalents here, in order:
#
#   1. import       godot --headless --editor --quit
#                   compiles every script and generates the class_name cache
#                   (.godot/global_script_class_cache.cfg) that the checks
#                   below, the CLI wrapper and the tests all depend on.
#   2. parse check  godot --headless --check-only --script <file>, once per
#                   .gd file. The import step *prints* parse errors but still
#                   exits 0, so it is not a gate by itself; --check-only exits
#                   non-zero on a parse error.
#   3. tests        GUT (vendored in addons/gut) over res://tests, under a
#                   timeout and gated on its output: an addon that fails to load
#                   exits 0 (9.4.0 on Godot 4.6+) or hangs (a newer GUT on an
#                   older engine), so the exit code alone proves nothing.
#   4. GUI boot     godot --headless --quit-after 20 runs the real main scene:
#                   scenes/main.tscn plus the whole programmatic UI in
#                   scripts/ui/main.gd. Nothing else here boots that scene the
#                   way the engine does.
#   5. UI drive     scripts/tools/ui_smoke.gd instantiates the same scene and
#                   calls the handlers the buttons are wired to (START, HIT,
#                   STAY, NEXT ROUND, action target, bot timer).
#   6. rulebook     tools/citecheck.py re-verifies every `file:line` citation in
#                   docs/RULES.md against the code it points at, by content and
#                   never by line arithmetic: a citation is a claim about what
#                   the code there says, and a change that only moves lines
#                   breaks it without failing any test above. Stdlib-only Python
#                   (the one script in this repo, no package, no venv) and no
#                   engine needed, so it runs last and costs under a second, and
#                   verbose, so the log shows each layer's coverage.
#
# Stages 3 to 6 gate on the run's output and not only on its exit code,
# because Godot exits 0 even when a script blew up at runtime (proved below) —
# and 3, 4 and 5 run under a timeout, because a script error that stops a
# SceneTree script before its quit() call leaves the engine running forever.
#
# Usage: tools/check.sh    (run it from anywhere; paths resolve themselves)
#        GODOT=/path/to/godot tools/check.sh
#        GUT_TIMEOUT=180 GUT_BUDGET_SECS=45 SMOKE_TIMEOUT=90 tools/check.sh   (seconds)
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
	echo "FAIL: no usable Godot 4.8 binary (found: '${BIN:-none}')." >&2
	echo "      Set GODOT=/path/to/Godot_v4.8-stable_linux.x86_64 and re-run." >&2
	exit 1
fi

if [ ! -f "$ROOT/project.godot" ]; then
	echo "FAIL: $ROOT is not the Overdraw project root (no project.godot)." >&2
	exit 1
fi

ENGINE_VERSION="$("$BIN" --version 2>/dev/null)" || ENGINE_VERSION="unknown version"
echo "== Godot: $BIN ($ENGINE_VERSION)"

# ------------------------------------------------------------- gate plumbing
#
# The three output-gated stages need the same three things: the wrapper to put a
# run's wall clock on, the shape of the noise every engine is allowed to print,
# and a way to ask which engine is actually running.
TIMEOUT_BIN="$(command -v timeout || true)"
GUT_TIMEOUT="${GUT_TIMEOUT:-180}"    # hang ceiling only; a green stage-3 run takes ~13s
SMOKE_TIMEOUT="${SMOKE_TIMEOUT:-90}"

# GUT_BUDGET_SECS — stage 3's runtime gate. GUT_TIMEOUT above only fires when the
# run never finishes (124), so it is blind to the slow-but-green creep — a fuzz
# seed that stops being bounded, an accidental O(n^2), a test that spins — which
# rides through for months and only shows up as a CI flake when it finally crosses
# the hang ceiling. This gate catches it while the run is still green, so a
# regression is a red check.sh at the commit that caused it, not a mystery timeout
# on an unrelated PR weeks later.
#
# Baseline (measured on this machine's pinned pair, Godot 4.8.stable + vendored GUT
# 9.7.1, 2026-12-30, timing the exact command stage 3 runs, three back-to-back
# runs): 12.4s / 12.3s / 12.7s — max 12.7s. The budget is that max with the same
# generous shape as the other timeouts (max + 30s, ~= 3.5x measured), so a cold CI
# runner or the suite legitimately gaining a handful of tests stays comfortably
# green and the gate trips only on a real regression, not on normal growth. It is
# an explicit budget, not a measured constant: raise it on a slow machine
# (GUT_BUDGET_SECS=120 tools/check.sh) rather than skipping the stage.
GUT_BUDGET_SECS="${GUT_BUDGET_SECS:-45}"

# Allowlist 1, for every output-gated stage: the engine's own exit-time
# resource-leak report. The GUI-smoke block below documents why it is allowed;
# stage 3 sees the same lines when GUT tears down the UI it instantiated. Only
# this exact shape, which is byte-stable across engines, and nothing else.
LEAK_BASELINE='^ERROR: [0-9]+ RID allocations of type .+ were leaked at exit\.$'

# engine_at_least <major> <minor> — ask the binary we are about to run. check.sh
# carries no pinned version of its own to compare against (the pin lives in
# .github/workflows/ci.yml), and `--version` prints either spelling of the
# version: "4.3.stable.official.77dcf97d8" or "4.6.3.stable.official.7d41c59c4".
# Output we cannot parse counts as the *older* engine, so an unknown version
# never buys itself the looser gate.
engine_at_least() {
	local major="${ENGINE_VERSION%%.*}" rest minor
	rest="${ENGINE_VERSION#*.}"
	minor="${rest%%.*}"
	case "${major}${minor}" in
		'' | *[!0-9]*) return 1 ;;
	esac
	if [ "$major" -gt "$1" ]; then
		return 0
	fi
	if [ "$major" -eq "$1" ] && [ "$minor" -ge "$2" ]; then
		return 0
	fi
	return 1
}

echo
echo "==> [1/6] Project import (compile + class_name cache)"
"$BIN" --headless --editor --quit --path "$ROOT"

echo
echo "==> [2/6] GDScript parse check (--check-only, per file)"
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
echo "==> [3/6] GUT tests"
if [ ! -f "$ROOT/addons/gut/gut_cmdln.gd" ]; then
	echo "FAIL: GUT is not vendored at addons/gut/ — tests cannot run." >&2
	exit 1
fi
if [ ! -d "$ROOT/tests" ]; then
	echo "FAIL: tests/ is missing — nothing to run." >&2
	exit 1
fi

# Allowlist 2, engine-conditional. Godot 4.6 removed the project setting
# debug/gdscript/warnings/exclude_addons, so vendored GUT 9.4.0's loader assigns
# the missing setting to a typed bool and the engine logs, once per run,
#
#   SCRIPT ERROR: Trying to assign value of type 'Nil' to a variable of type 'bool'.
#             at: _static_init (res://addons/gut/gut_loader.gd:35)
#
# and then still exits 0 with every test passing (measured on 4.6.3/4.7.2/4.8 — the
# wording and the location are byte-identical on all three, docs/BUILD.md). That line
# is an engine/addon version artifact and not our bug, so allow exactly it, and only on
# the engines that produce it: the same line on the pinned 4.3 means the addon really
# did fail to load, which is the whole reason this gate exists. Both halves are
# required — the message alone would also excuse one of our own scripts assigning Nil
# to a bool, and the location alone would excuse whatever code sits on line 35 after a
# re-vendor. Delete the entry when the planned engine bump lands GUT 9.7.1, which no
# longer reads that setting.
GUT_QUIRK='^SCRIPT ERROR: Trying to assign value of type .Nil. to a variable of type .bool.\..*at: .*gut_loader\.gd:35'
gut_allow="$LEAK_BASELINE"
if engine_at_least 4 6; then
	gut_allow="$gut_allow|$GUT_QUIRK"
fi

gut_log="$(mktemp "${TMPDIR:-/tmp}/overdraw-gut.XXXXXXXX")"
gut_cmd=("$BIN" --headless --path "$ROOT" -s res://addons/gut/gut_cmdln.gd
	-gdir=res://tests -ginclude_subdirs -gexit)
if [ -n "$TIMEOUT_BIN" ]; then
	gut_cmd=("$TIMEOUT_BIN" -k 5 "$GUT_TIMEOUT" "${gut_cmd[@]}")
fi
gut_status=0
# Wall clock of stage 3 alone, for the runtime budget below. SECONDS is a bash
# builtin, not `date`, so the measurement does not depend on the `timeout` binary
# existing at all: a run that finishes is timed on its own wall clock whether the
# invocation was wrapped in `timeout` (GNU and uutils both) or ran bare (no
# TIMEOUT_BIN, e.g. macOS). A run that never finishes is caught by GUT_TIMEOUT as
# a hang (status 124) before this number is ever compared, so the budget only
# ever sees runs that completed.
gut_start=$SECONDS
# tee, not a redirect: the live stream is GUT's own summary, and the test/assert
# counts in it are what a CI reader wants to see; the copy is what we gate on.
"${gut_cmd[@]}" 2>&1 | tee "$gut_log" || gut_status=$?
gut_elapsed=$(( SECONDS - gut_start ))

# Godot puts the *location* of a script error on the line after its message
# ("SCRIPT ERROR: <msg>" then "          at: fn (res://file.gd:35)"), which a
# line-at-a-time grep cannot pair with the message it belongs to. Fold each frame
# line onto its message first, so an allowlist entry can name the file and line
# instead of the engine's generic wording ("assign value of type 'Nil'...") that
# unrelated bugs in our own code would produce too.
gut_flat="$(awk '
	/^[ \t]*at: / { if (rec != "") { rec = rec " " $0; next } }
	{ if (rec != "") print rec; rec = $0 }
	END { if (rec != "") print rec }
' "$gut_log")"
# The PASS line echoes what the allowlists swallowed, so a jump in either count is
# visible in the CI log rather than silently tolerated. On an engine below 4.6 a
# non-zero quirk count can only ever accompany a FAIL — there the line is not allowed.
gut_leaks="$(grep -Ec "$LEAK_BASELINE" "$gut_log" || true)"
gut_skew="$(printf '%s\n' "$gut_flat" | grep -Ec "$GUT_QUIRK" || true)"
gut_errors="$(printf '%s\n' "$gut_flat" \
	| grep -Ev "$gut_allow" \
	| grep -E 'ERROR:|SCRIPT ERROR|Parse Error' || true)"

gut_verdict=""
if [ "$gut_status" -eq 124 ]; then
	gut_verdict="hung: still running after the ${GUT_TIMEOUT}s timeout"
elif [ "$gut_status" -ne 0 ]; then
	gut_verdict="godot exited $gut_status"
elif [ -n "$gut_errors" ]; then
	gut_verdict="exit code was clean, but the run logged errors"
fi
if [ -n "$gut_verdict" ]; then
	echo "FAIL: GUT tests ($gut_verdict)"
	if [ "$gut_status" -eq 124 ]; then
		echo "      A GUT that does not match the engine does not always fail fast:"
		echo "      a newer GUT on an older engine cannot even parse, and the run"
		echo "      hangs instead (measured: 9.5.0 on 4.4.1, 9.7.1 on 4.3). Check"
		echo "      the engine <-> GUT pairing table in AGENTS.md / docs/BUILD.md,"
		echo "      then re-run this stage by hand:"
		printf '      %s\n' "${gut_cmd[*]}"
	fi
	# The lines that failed the gate, verbatim, whatever the verdict was: a bare exit
	# code is not enough to debug a headless Godot failure in CI, and on a hang or a
	# non-zero exit the offending line is often far above the tail of the log.
	if [ -n "$gut_errors" ]; then
		printf '%s\n' "$gut_errors" | sed 's/^/    | /'
	fi
	printf '%s\n' "$gut_flat" | grep -Ev "$LEAK_BASELINE" | tail -10 | sed 's/^/    > /'
	rm -f "$gut_log"
	exit 1
fi

# Green so far (exit code clean, stderr clean).  Only now ask whether it was fast
# enough: this way a slow *failure* still reports its real cause above, and this
# gate fires solely on the slow-but-passing creep it exists to catch.  It is FAIL,
# not WARN — this is a gate, and the budget is generous (see GUT_BUDGET_SECS), so
# tripping it means a real regression, not CI jitter.
if [ "$gut_elapsed" -gt "$GUT_BUDGET_SECS" ]; then
	rm -f "$gut_log"
	echo "FAIL: GUT stage took ${gut_elapsed}s > budget ${GUT_BUDGET_SECS}s"
	echo "      The tests all passed; this is a runtime regression, not a test"
	echo "      failure. Baseline for this pair is ~13s (see GUT_BUDGET_SECS"
	echo "      above). Bisect the new slow test, or raise the budget on a slow"
	echo "      machine: GUT_BUDGET_SECS=120 tools/check.sh. To re-run stage 3:"
	printf '      %s\n' "${gut_cmd[*]}"
	exit 1
fi

rm -f "$gut_log"
echo "PASS: GUT tests in ${gut_elapsed}s (budget ${GUT_BUDGET_SECS}s; ${gut_leaks} RID-leak line(s), ${gut_skew} gut_loader.gd:35 line(s) filtered)"

# ------------------------------------------------------------ GUI smoke (4/5)
#
# GUT does reach the GUI layer now: tests/test_hotseat_ui.gd pins
# scripts/ui/main.gd's seat-naming contract and tests/test_ui_picking.gd
# instantiates scenes/main.tscn and pushes real mouse events through the engine's
# hit-test. What neither does is boot the project the way the engine does. That is
# what these two steps are for: stage 4 runs main.tscn as the project main_scene
# (every control main.gd builds in code, from _ready() through the bot timer), and
# stage 5 drives the whole handler sequence — START, HIT, STAY, NEXT ROUND, an
# action target — in one process. Nothing else here touches those paths.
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
	unexpected="$(grep -Ev "$LEAK_BASELINE" "$log" \
		| grep -E 'ERROR:|SCRIPT ERROR|Parse Error' || true)"
	leaks="$(grep -Ec "$LEAK_BASELINE" "$log" || true)"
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
		grep -Ev "$LEAK_BASELINE" "$log" | tail -20 | sed 's/^/    | /'
		rm -f "$log"
		return 1
	fi
	rm -f "$log"
	echo "PASS: $label (${leaks} baseline leak line(s) filtered)"
	return 0
}

echo
echo "==> [4/6] Headless GUI boot smoke (main scene, 20 frames)"
if ! gui_smoke "boot" "" --quit-after 20; then
	echo "FAIL: headless GUI boot"
	exit 1
fi

echo
echo "==> [5/6] Headless UI drive smoke (scripts/tools/ui_smoke.gd)"
if [ ! -f "$ROOT/scripts/tools/ui_smoke.gd" ]; then
	echo "FAIL: scripts/tools/ui_smoke.gd is missing — the UI has no driver." >&2
	exit 1
fi
if ! gui_smoke "ui-drive" "UI_SMOKE_OK" -s res://scripts/tools/ui_smoke.gd; then
	echo "FAIL: UI drive smoke"
	exit 1
fi

echo
echo "==> [6/6] docs/RULES.md citations (tools/citecheck.py)"
# Stage 6, the rulebook. An interpreter is the only thing this needs: prefer
# python3, accept anything that calls itself python, and fail loudly (rather than
# skipping) when the rulebook simply cannot be checked.
PY=""
for candidate in python3 python; do
	if FOUND="$(command -v "$candidate" 2>/dev/null)"; then
		PY="$FOUND"
		break
	fi
done
if [ -z "$PY" ]; then
	echo "FAIL: no python3 on PATH, so docs/RULES.md citations cannot be checked." >&2
	echo "      Every other stage here still runs; this one has no substitute." >&2
	exit 1
fi
# Output as well as exit code, same discipline as stages 3-5: a checker that
# found nothing to say about any citation would exit 0 just as happily as one
# that checked them all, so the PASS line has to be there to prove the work.
#
# -v so that output includes which layers actually ran.  The drift layer needs git
# history and reports itself off when the checkout has none, which is a halved gate
# that would otherwise print the same PASS line as the full one; the coverage line
# is what .github/workflows/ci.yml asserts on.
cite_out="$("$PY" "$ROOT/tools/citecheck.py" -v 2>&1)" && cite_rc=0 || cite_rc=$?
printf '%s\n' "$cite_out"
if [ "$cite_rc" -ne 0 ] || ! printf '%s' "$cite_out" | grep -q '^PASS: '; then
	echo "FAIL: docs/RULES.md citations are not current (citecheck exited $cite_rc)"
	echo "      Re-derive the cites listed above against the code they name, in the"
	echo "      same PR that moved it (see AGENTS.md, Common Pitfalls). If a rule has"
	echo "      genuinely stopped being implemented, the rulebook text is what needs"
	echo "      the fix. The note lines above are citecheck's own account of how each"
	echo "      cite was checked (this stage runs it with -v)."
	exit 1
fi

echo
echo "PASS: all Overdraw checks (import, parse, tests, GUI boot, GUI drive, rulebook cites)"
