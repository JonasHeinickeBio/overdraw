extends GutTest
## Drift guard for the README CLI reference against what the CLI really offers.
##
## The command table in README.md, and the `json` state keys it documents, used to
## be maintained by hand and drifted away from `cli_session.gd`'s HELP several times.
## This suite makes that drift fail the gate: it reads both files as text
## (`res://README.md`, `res://scripts/cli/cli_session.gd`) and compares what they promise.
##
## Four checks:
##  (a) every command word HELP prints is a row (or an alias) in the README table;
##  (b) every word the README table advertises exists in HELP — no ghost docs;
##  (c) the fenced `json` example's `state` keys are exactly what
##      `CliReport.snapshot()` returns, measured by calling the static;
##  (d) argument slots agree between HELP, the table and `ARG_MAX` — including how
##      many are optional, which is how `sim`'s `csv|jsonl` and `json`'s `on|off`
##      are documented at all (the arity the one-shot splitter uses is the arity a
##      reader has to be shown, or `cmd` mode mis-groups what they typed).
##
## Parsing is defensive: each helper returns an empty result instead of throwing
## when its shape is missing, and `test_both_sources_were_parsed` asserts the parse
## found what it should, so a reformat fails loudly instead of passing vacuously.


const Session := preload("res://scripts/cli/cli_session.gd")
const Report := preload("res://scripts/cli/report.gd")

const README_PATH := "res://README.md"
const CLI_PATH := "res://scripts/cli/cli_session.gd"

## Opening of the guarded table's header row.  Exactly one may exist in the README,
## or "which table is the command reference" becomes a guess.
const TABLE_HEADER := "| Command"
const HELP_MARKER := "const HELP := \"\"\""
const QUOTE_END := "\"\"\""
const JSON_FENCE := "```json"
const FENCE_END := "```"

var _readme := ""  ## README.md as committed
var _help_text := ""  ## the HELP literal, i.e. what `help` prints
var _help := {}  ## command -> {args: Array, aliases: Array, line: int}
var _table := {}  ## command -> {args: Array, aliases: Array, line: int}
var _state := {}  ## the `state` object of the README's fenced json example


func before_all() -> void:
	_readme = _slurp(README_PATH)
	_help_text = _help_literal(_slurp(CLI_PATH))
	_help = _help_entries(_help_text)
	_table = _table_rows(_readme)
	_state = _json_example_state(_readme)


# ---------------------------------------------------------------- parsing

func _slurp(path: String) -> String:
	## File contents, or "" when the path is not there.
	if not FileAccess.file_exists(path):
		return ""
	return FileAccess.get_file_as_string(path)


static func _help_literal(src: String) -> String:
	## The text of cli_session.gd's HELP constant, character for character.
	var at := src.find(HELP_MARKER)
	if at < 0:
		return ""
	var rest := src.substr(at + HELP_MARKER.length())
	var end := rest.find(QUOTE_END)
	if end < 0:
		return ""
	return rest.substr(0, end)


static func _is_slot(word: String) -> bool:
	## True for an argument placeholder (`<name>` or `[name]`), the notation both
	## sources use for a command's arguments.
	return word.begins_with("<") or word.begins_with("[")


static func _is_optional(word: String) -> bool:
	## True for a slot written `[...]`, i.e. one the caller may leave out.
	return word.begins_with("[")


static func _entry(words: PackedStringArray) -> Dictionary:
	## Split one command signature into its parts.  Reading stops at the first
	## token that is neither a `|` alias separator, the word after one, nor an
	## argument slot: that is where the description column starts.  Leading
	## backticks are trimmed so the same helper works on a README table cell.
	if words.is_empty():
		return {}
	var cmd := String(words[0]).strip_edges().trim_prefix("`").trim_suffix("`")
	var args: Array[String] = []
	var aliases: Array[String] = []
	var want_alias := false
	for i in range(1, words.size()):
		var w := String(words[i])
		if w == "|":
			want_alias = true
		elif want_alias:
			aliases.append(w.trim_prefix("`").trim_suffix("`"))
			want_alias = false
		elif _is_slot(w):
			args.append(w)
		else:
			break
	return {"cmd": cmd, "args": args, "aliases": aliases}


static func _help_entries(help_text: String) -> Dictionary:
	## HELP's command column, keyed by command word.  Only a two-space indent is a
	## command line; deeper indentation is the tail of a wrapped description, which
	## must not be read as a command (`action "Bot 2"` lives on one).
	var entries := {}
	if help_text.is_empty():
		return entries
	var n := 0
	for raw in help_text.split("\n"):
		n += 1
		var line := String(raw)
		if not line.begins_with("  ") or line.begins_with("   "):
			continue
		var entry := _entry(line.strip_edges().split(" ", false))
		if entry.is_empty():
			continue
		entry["line"] = n
		entries[entry.cmd] = entry
	return entries


static func _cells(row: String) -> PackedStringArray:
	## A pipe-separated row split into cells, honouring the `\|` escape both
	## sources use to write a pipe inside one cell (`json [on\|off]`).
	var out := PackedStringArray()
	var cell := ""
	var i := 0
	while i < row.length():
		var ch := row.substr(i, 1)
		if ch == "\\" and i + 1 < row.length() and row.substr(i + 1, 1) == "|":
			cell += "|"  # an escaped pipe is cell content, not a separator
			i += 2
			continue
		if ch == "|":
			out.append(cell.strip_edges())
			cell = ""
			i += 1
			continue
		cell += ch
		i += 1
	out.append(cell.strip_edges())
	return out


static func _table_rows(md: String) -> Dictionary:
	## The README's CLI command reference table, keyed by command word.
	var rows := {}
	if md.is_empty():
		return rows
	var lines := md.split("\n")
	var header := -1
	var hits := 0
	for i in range(lines.size()):
		if String(lines[i]).begins_with(TABLE_HEADER):
			hits += 1
			header = i
	if hits != 1:
		return rows  ## absent or ambiguous: refuse to guess which table is the reference
	for i in range(header + 2, lines.size()):  # +2 skips the header and its |---| rule
		var line := String(lines[i]).strip_edges()
		if not line.begins_with("|"):
			break  ## the blank line after the last row ends the table
		if line.ends_with("|"):
			line = line.substr(0, line.length() - 1)
		var cells := _cells(line.substr(1))
		if cells.size() < 2:
			continue
		var entry := _entry(cells[0].split(" ", false))
		if entry.is_empty():
			continue
		# The alias column is a comma-separated list of backtick-quoted words.
		var listed: Array[String] = []
		for piece in cells[1].split(","):
			var word := String(piece).strip_edges().trim_prefix("`").trim_suffix("`")
			if not word.is_empty():
				listed.append(word)
		entry["aliases"] = listed
		entry["line"] = i + 1
		rows[entry.cmd] = entry
	return rows


static func _json_example_state(md: String) -> Dictionary:
	## The `state` object of the README's fenced ```json example, or {} when the
	## block is missing or no longer parses.  It must stay a complete example: that
	## block *is* the documented shape of `json on` output.
	var body := ""
	var inside := false
	for raw in md.split("\n"):
		var line := String(raw).strip_edges()
		if not inside:
			inside = line == JSON_FENCE
			continue
		if line == FENCE_END:
			var parsed: Variant = JSON.parse_string(body)
			if parsed is Dictionary and (parsed as Dictionary).has("state"):
				var st: Variant = (parsed as Dictionary)["state"]
				return st if st is Dictionary else {}
			return {}
		body += line + "\n"
	return {}


func _words(entries: Dictionary) -> Array[String]:
	## Every word an entry set advertises: the command words and their aliases.
	var out: Array[String] = []
	for cmd in entries.keys():
		out.append(String(cmd))
		for a in (entries[cmd] as Dictionary).aliases:
			out.append(String(a))
	return out


static func _sorted(words: Array) -> Array:
	var out := words.duplicate()
	out.sort()
	return out


static func _missing(words: Array, pool: Array) -> Array:
	var out: Array = []
	for w in words:
		if not pool.has(w):
			out.append(w)
	return out


# ---------------------------------------------------------------- the parse itself

func test_both_sources_were_parsed() -> void:
	## Anti-vacuity gate: if either shape stopped parsing, every check below would
	## otherwise compare two empty sets and pass.  The sizes are floors, not exact
	## counts — commands may be added freely, they may not vanish unnoticed.
	assert_gt(_readme.length(), 1000, "README.md is readable at " + README_PATH)
	assert_ne(_help_text, "", CLI_PATH + " still declares HELP as a triple-quoted literal")
	assert_eq(_help_text, String(Session.HELP),
			"the HELP text parsed out of " + CLI_PATH + " is not the HELP constant help prints")
	assert_gte(_help.size(), 10, "HELP's command column parsed into entries (got %d)" % _help.size())
	assert_gte(_table.size(), 10, "the README table parsed into rows (got %d)" % _table.size())
	assert_eq(_sorted(_help.keys()), _sorted(_table.keys()),
			"HELP and the README table do not list the same command words")
	assert_true(not _state.is_empty(),
			"the README fenced json example is present and parses as JSON")


# ---------------------------------------------------------------- (a) and (b)

func test_readme_table_documents_every_help_command() -> void:
	## (a) A command the CLI's own help lists but the README does not is a feature
	## an agent never finds, because the README is what it was pointed at.
	var absent := _missing(_words(_help), _words(_table))
	var where := "none" if absent.is_empty() else _help_where(absent)
	assert_eq(absent, [], ("undocumented commands: HELP words %s have no README table row or "
			+ "alias (first one at %s)") % [absent, where])


func test_readme_table_invents_no_command_help_lacks() -> void:
	## (b) The mirror, and the dangerous direction: a table-only word is a ghost
	## command.  HELP is what `help` prints and `_handle` dispatches on, so a reader
	## following the README types a command that answers `unknown command`.
	var ghost := _missing(_words(_table), _words(_help))
	var where := "none" if ghost.is_empty() else _table_where(ghost)
	assert_eq(ghost, [], ("ghost docs: README words %s are not commands in HELP (first one at %s) "
			+ "— fix the README, or add the command to cli_session.gd") % [ghost, where])


# ---------------------------------------------------------------- (c)

func test_readme_json_state_keys_match_the_snapshot() -> void:
	## (c) The documented machine view must be exactly what `json on` emits.  The
	## expected keys are not restated here — they come from calling the static, so
	## this check cannot itself drift from the code it guards.
	var snap: Dictionary = Report.snapshot(_game())
	var documented := _state.keys()
	var real := snap.keys()
	assert_eq(_sorted(documented), _sorted(real),
			"the README json state keys drifted from CliReport.snapshot: "
			+ _key_diff(documented, real))
	# Same keys again, checked one by one, so a failure names the one line to edit.
	for key in real:
		assert_true(documented.has(key),
				"snapshot() returns state key '%s' but the README json example omits it" % key)
	for key in documented:
		assert_true(real.has(key),
				"the README json example documents state key '%s' that snapshot() does not return" % key)


# ---------------------------------------------------------------- (d)

func test_table_arity_matches_the_splitter_arg_max() -> void:
	## (d1) `ARG_MAX` is what the one-shot `cmd` splitter uses to decide how many
	## words belong to a command; the table is what a reader types from.  If they
	## disagree, the README documents a syntax the CLI then mis-groups.
	for cmd in Session.ARG_MAX.keys():
		var has_row := _table.has(cmd)
		assert_true(has_row, "ARG_MAX lists '%s' but the README table has no row for it" % cmd)
		if not has_row:
			continue
		var entry: Dictionary = _table[cmd]
		var args: Array = entry.args
		var arity := int(Session.ARG_MAX[cmd])
		var slots := "%s" % [args]
		assert_eq(args.size(), arity,
				"'%s' has ARG_MAX arity %d but the README table shows %d slot(s) %s at %s"
				% [cmd, arity, args.size(), slots, _at(entry)])


func test_optional_slots_match_between_help_and_the_table() -> void:
	## (d2) Optional arguments are the first thing docs lose: `sim`'s `csv|jsonl`
	## and `json`'s `on|off` each arrived as a trailing optional slot.  A command
	## must show as many slots — and as many `[...]` ones — in the table as in HELP,
	## and neither may promise more than the splitter will group.
	for cmd in _help.keys():
		var has_row := _table.has(cmd)
		assert_true(has_row, "HELP lists '%s' but the README table has no row for it" % cmd)
		if not has_row:
			continue
		var help_args: Array = (_help[cmd] as Dictionary).args
		var table_args: Array = (_table[cmd] as Dictionary).args
		var h := "%s" % [help_args]
		var t := "%s" % [table_args]
		var ho := _count_optional(help_args)
		var to := _count_optional(table_args)
		var where := _at(_table[cmd])
		assert_eq(table_args.size(), help_args.size(),
				"'%s' argument slots drifted: HELP %s vs README table %s at %s" % [cmd, h, t, where])
		assert_eq(to, ho, ("'%s' optional slots drifted: HELP marks %d of %s optional, the README "
				+ "table marks %d of %s optional at %s") % [cmd, ho, h, to, t, where])
		var arity := int(Session.ARG_MAX.get(cmd, 0))
		var too_many := "'%s' documents %d HELP argument(s) but ARG_MAX groups only %d"
		assert_lte(help_args.size(), arity,
				too_many % [cmd, help_args.size(), arity]
				+ ", so cmd mode cannot reach the last one")


# ---------------------------------------------------------------- messages

func _game() -> GameState:
	## A started game on a fixed non-zero seed (0 would reseed from the clock).
	var state := GameState.new()
	var names: Array[String] = ["Human 1", "Bot 1"]
	state.start_game(names, 501)
	return state


static func _count_optional(args: Array) -> int:
	var n := 0
	for a in args:
		if _is_optional(String(a)):
			n += 1
	return n


static func _at(entry: Dictionary) -> String:
	return "README.md:%d" % int(entry.line)


func _help_where(words: Array) -> String:
	## Where to look for the first drifted word, from the side that has it.
	for w in words:
		if _help.has(w):
			return "HELP line %d" % int((_help[w] as Dictionary).line)
		if _table.has(w):
			return _at(_table[w])
	return "an alias column"


func _table_where(words: Array) -> String:
	for w in words:
		if _table.has(w):
			return _at(_table[w])
	return "an alias column"


static func _key_diff(documented: Array, real: Array) -> String:
	## The drift described as the edit it needs, in whichever direction it went.
	## Only ever called when the two key sets differ, so one branch always fires.
	var parts: Array[String] = []
	var added := _missing(real, documented)
	if not added.is_empty():
		parts.append("add %s to the README json example" % [added])
	var dropped := _missing(documented, real)
	if not dropped.is_empty():
		parts.append(("drop %s from the README json example, or return it from "
				+ "CliReport.snapshot") % [dropped])
	return "; ".join(parts)
