extends GutTest
## Drift guard for the README CLI command table against the command surface the
## CLI really accepts, as defined by `cli_session.gd`.
##
## Sister suite to `tests/test_readme_commands.gd`, which compares the table
## against the `HELP` text that `help` prints: its words and aliases, each
## command's argument slots, and the keys of the fenced `json` example.  What
## that leaves unguarded is the engine's own command surface — the lists that
## decide what the CLI will actually run, rather than what it says it runs:
##
##  * `COMMAND_WORDS`: the words the one-shot `cmd` splitter treats as command
##    boundaries.  A documented command missing from it gets swallowed into the
##    arguments of the command before it; a word in it that is not a command
##    splits lines the README says are one command.
##  * `_handle`'s `match cmd:` arms: the words that reach a handler at all.  A
##    word with no arm answers `unknown command`, in every printer, however well
##    the README documents it.
##  * `ARG_MAX`: how many following words the splitter groups under a command.
##
## So this suite asserts that the documented words and those three surfaces are
## the same set, in both directions, and then proves the result at runtime by
## handing each word to `run_line` and asking whether a handler took it.  A
## command written in one of the four places and not the others fails the gate:
## README row only (a ghost a reader types and gets nothing for), `COMMAND_WORDS`
## only (undocumented, and invisible to an agent pointed at the README), or a
## handler with no splitter word (works when typed, mis-groups in `cmd` mode).
##
## HELP itself is deliberately not re-parsed here — the sister suite owns that
## pair, and a third opinion on the same two sets would only create a way for the
## gate to disagree with itself.  The table is read through the sister suite's own
## parser (preloaded below) rather than a second one, so the two guards cannot
## ever conclude different things about what the README advertises.
##
## Everything here is text comparison plus one short fixed-seed command per word:
## no randomness, no node, no display, well under a second.


const Session := preload("res://scripts/cli/cli_session.gd")
const ReadmeGuard := preload("res://tests/test_readme_commands.gd")

const README_PATH := "res://README.md"
const CLI_PATH := "res://scripts/cli/cli_session.gd"

## The prose `_handle`'s default arm emits for a word it does not dispatch, and so
## the marker this suite reads as "no handler took that word".  Pinned by a
## negative control, so a rewrite of that message fails here rather than turning
## the runtime check into a no-op.
const UNKNOWN_MARKER := "unknown command"

## Marker for the arms of `_handle`'s dispatcher, and the indentation one sits at:
## two tabs for an arm, three for the arm's body, one for whatever follows the
## `match` block.
const HANDLE_MARKER := "func _handle("
const MATCH_MARKER := "match cmd:"
const ARM_INDENT := "\t\t"

## Fixed non-zero seed: 0 means "take the clock", which nothing in the gate may do.
const SEED := 431

var _table := {}  ## README command table, keyed by command word (sister parser)
var _dispatch := {}  ## word -> line in cli_session.gd, for each `match cmd:` arm
var _engine := []  ## COMMAND_WORDS as an array, sorted


func before_all() -> void:
	_table = ReadmeGuard._table_rows(_slurp(README_PATH))
	_dispatch = _dispatch_arms(_slurp(CLI_PATH))
	_engine = _sorted(Session.COMMAND_WORDS)


# ---------------------------------------------------------------- parsing

func _slurp(path: String) -> String:
	## File contents, or "" when the path is not there.
	if not FileAccess.file_exists(path):
		return ""
	return FileAccess.get_file_as_string(path)


static func _quoted(text: String) -> Array[String]:
	## The contents of every double-quoted span in `text`, in order.  Used on a
	## `match` arm line, where those spans are exactly the words that arm accepts.
	var out: Array[String] = []
	var pieces := text.split("\"")
	for i in range(1, pieces.size(), 2):
		out.append(String(pieces[i]))
	return out


static func _dispatch_arms(src: String) -> Dictionary:
	## The command words `_handle` dispatches on, mapped to the line they appear
	## on.  Reading stops at the `_:` default arm or the first dedent, so the only
	## lines that can ever be mistaken for an arm are the real ones.  Empty when
	## the dispatcher is no longer a `match` on a lower-cased word: that is a
	## reformat, not a drift, and `test_the_engine_surfaces_were_all_parsed` says
	## so instead of comparing against an empty set.
	var arms := {}
	var from := src.find(HANDLE_MARKER)
	if from < 0:
		return arms
	var at := src.find(MATCH_MARKER, from)
	if at < 0:
		return arms
	var lines := src.substr(at).split("\n")
	var n := src.substr(0, at).split("\n").size()  # 1-based line of the `match` itself
	for raw in lines.slice(1):
		n += 1
		var line := String(raw)
		if not line.begins_with(ARM_INDENT):
			break  # the match block ended
		var arm := line.substr(ARM_INDENT.length())
		if arm.begins_with("_"):
			break  # the default arm: everything after it is not a command
		if arm.begins_with("\t") or arm.begins_with("#"):
			continue  # an arm's body, or a comment: never a command word
		for word in _quoted(arm):
			arms[word] = n
	return arms


func _table_words() -> Array[String]:
	## Every word the README table advertises: the command words and their aliases.
	## This is the set a reader can type, so it is the set the engine has to accept.
	var out: Array[String] = []
	for cmd in _table.keys():
		out.append(String(cmd))
		for a in (_table[cmd] as Dictionary).aliases:
			out.append(String(a))
	return _sorted(out)


static func _slots(entry: Dictionary) -> Array:
	## The argument slots a table row shows, e.g. `[<humans>, <bots>, [seed]]`.
	## Backticks are trimmed off the ends (the sister parser leaves them on, and
	## only the count matters to what is asserted here, but a failure message has
	## to read like the README line it is naming).
	var out: Array = []
	for a in entry.args:
		var slot := String(a)
		if ReadmeGuard._is_slot(slot):
			out.append(slot.trim_prefix("`").trim_suffix("`"))
	return out


static func _missing(words: Array, pool: Array) -> Array:
	var out: Array = []
	for w in words:
		if not pool.has(w):
			out.append(w)
	return _sorted(out)


static func _sorted(words: Array) -> Array:
	var out := words.duplicate()
	out.sort()
	return out


static func _listed(words: Array) -> String:
	## A drift set, spelled out: the assert messages have to name the exact words,
	## because "the README and the CLI disagree" is not something to act on.
	return "%s" % [words]


# ---------------------------------------------------------------- the parse itself

func test_the_engine_surfaces_were_all_parsed() -> void:
	## Anti-vacuity gate.  Every check below compares a set derived from a file, so
	## a reformat that makes one parse to nothing would otherwise pass by
	## comparing two empty sets.  The counts are floors, not exact: commands may
	## be added freely, they may not vanish unnoticed.
	assert_gte(_table.size(), 10, ("the README table parsed into rows (got %d) — check the single "
			+ "'| Command' header the guard anchors on") % _table.size())
	assert_gte(_dispatch.size(), 15, ("%s still dispatches with a `match cmd:` whose arms are "
			+ "quoted words at two tabs (parsed %d arms). If the dispatcher became a table, "
			+ "derive the command words here instead.") % [CLI_PATH, _dispatch.size()])
	assert_gte(_engine.size(), 15,
			"COMMAND_WORDS lists the splitter's words (got %d)" % _engine.size())


# ---------------------------------------------------------------- (a) COMMAND_WORDS <-> table

func test_every_splitter_word_is_documented() -> void:
	## The README is what an agent reads before it drives the CLI.  A word in
	## COMMAND_WORDS with no table row is a command nobody can discover, which is
	## how `json` shipped undocumented once already.
	var absent := _missing(_engine, _table_words())
	assert_eq(absent, [], ("engine words %s are in COMMAND_WORDS but have no README table row or "
			+ "alias — document them, or drop the word") % _listed(absent))


func test_the_table_documents_only_real_splitter_words() -> void:
	## The mirror, and the dangerous direction: a table word the splitter does not
	## know is a ghost.  It still runs when typed (the printer hands one line
	## straight to `_handle`), so `./overdraw cmd new 1 2 42 ghost` does not fail —
	## it runs `new 1 2 42` and then `ghost` in whatever order the grouping allows.
	var ghosts := _missing(_table_words(), _engine)
	assert_eq(ghosts, [], ("README words %s are not in COMMAND_WORDS, so the cmd splitter will not "
			+ "start a command at them (fix the table, or add the word to cli_session.gd)")
			% _listed(ghosts))


# ---------------------------------------------------------------- (b) dispatch <-> COMMAND_WORDS

func test_the_dispatcher_handles_every_splitter_word() -> void:
	## A COMMAND_WORDS word with no handler is a splitter boundary that 404s: the
	## unquoted `cmd` line breaks at it, and then reports `unknown command`.
	var unhandled := _missing(_engine, _dispatch.keys())
	assert_eq(unhandled, [],
			"COMMAND_WORDS words %s have no `match cmd:` arm in %s, so they answer '%s'"
					% [_listed(unhandled), CLI_PATH, UNKNOWN_MARKER])


func test_the_dispatcher_invents_no_splitter_word() -> void:
	## The mirror: an arm nobody listed in COMMAND_WORDS is a command that works
	## when typed but is glued to the previous command in `cmd` mode, because the
	## splitter only breaks lines at listed words.
	var extra := _missing(_dispatch.keys(), _engine)
	assert_eq(extra, [], ("`match cmd:` arms %s are missing from COMMAND_WORDS (first one at %s), so "
			+ "the cmd splitter will not start a command at them")
			% [_listed(extra), _arm_where(extra)])


# ---------------------------------------------------------------- (c) ARG_MAX <-> the table

func test_arg_max_only_lists_documented_commands() -> void:
	## `ARG_MAX` is read by word lookup from the splitter, so a key that is not a
	## documented command word is either a typo or an alias carrying an arity the
	## command already declares — dead config that also stops the guard below from
	## seeing the real entry.
	var keys := _sorted(Session.ARG_MAX.keys())
	var stray := _missing(keys, _table_words())
	assert_eq(stray, [],
			"ARG_MAX keys %s are not command words in the README table" % _listed(stray))


func test_every_documented_command_with_slots_has_an_arg_max_entry() -> void:
	## A row that shows argument slots but has no ARG_MAX entry documents arguments
	## the splitter will never group: `cmd new 1 2 42 status` would hand `1` to
	## `new` and start a command at `2`.  The sister suite checks the other
	## direction (each ARG_MAX entry's slot count), so together the two pin the
	## table and ARG_MAX to each other.
	var ungrouped: Array = []
	for cmd in _table.keys():
		var entry: Dictionary = _table[cmd]
		if _slots(entry).is_empty():
			continue
		if not Session.ARG_MAX.has(cmd):
			ungrouped.append("%s (%s at README.md:%d)" % [cmd, _slots(entry), int(entry.line)])
	assert_eq(ungrouped, [], ("README rows %s show argument slots but ARG_MAX has no entry, so cmd "
			+ "mode cannot group their arguments") % _listed(ungrouped))


# ---------------------------------------------------------------- (d) runtime proof

func test_every_engine_word_reaches_a_handler() -> void:
	## The static checks above read source text.  This one asks the dispatcher:
	## every word the engine lists and the README documents has to be accepted by
	## `run_line` on a started game, i.e. not answered with the unknown-command
	## prose.  Each word gets its own session so no command can disturb the next,
	## and the fixed seed keeps a failure reproducible from the CI log.
	for word in _engine:
		var s := Session.new()
		s.run_line("new 1 2 %d" % SEED)
		var out := s.run_line(String(word))
		assert_false(out.contains(UNKNOWN_MARKER),
				"'%s' is in COMMAND_WORDS and the README table, but the dispatcher answered: %s"
						% [word, out])


func test_the_unknown_command_marker_is_the_real_one() -> void:
	## Negative control for the check above: a word nothing dispatches has to
	## produce the marker this suite reads.  If `_handle`'s message changes, the
	## runtime check would pass everything silently — this fails instead.
	var out := Session.new().run_line("definitely-not-a-command")
	assert_true(out.contains(UNKNOWN_MARKER),
			"an undispatched word should answer '%s'; got: %s" % [UNKNOWN_MARKER, out])


# ---------------------------------------------------------------- messages

func _arm_where(words: Array) -> String:
	## Where to look for the first word that only the dispatcher has.
	for w in words:
		if _dispatch.has(w):
			return "%s:%d" % [CLI_PATH, int(_dispatch[w])]
	return "a `match cmd:` arm"
