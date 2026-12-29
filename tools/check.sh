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
echo "==> [1/3] Project import (compile + class_name cache)"
"$BIN" --headless --editor --quit --path "$ROOT"

echo
echo "==> [2/3] GDScript parse check (--check-only, per file)"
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
echo "==> [3/3] GUT tests"
if [ ! -f "$ROOT/addons/gut/gut_cmdln.gd" ]; then
	echo "FAIL: GUT is not vendored at addons/gut/ — tests cannot run." >&2
	exit 1
fi
if [ ! -d "$ROOT/tests" ]; then
	echo "FAIL: tests/ is missing — nothing to run." >&2
	exit 1
fi
if "$BIN" --headless --path "$ROOT" -s res://addons/gut/gut_cmdln.gd \
	-gdir=res://tests -ginclude_subdirs -gexit; then
	echo "PASS: GUT tests"
else
	echo "FAIL: GUT tests"
	exit 1
fi

echo
echo "PASS: all Overdraw checks (import, parse, tests)"
