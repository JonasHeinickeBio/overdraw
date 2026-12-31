extends GutTest
## Tests for the one-shot `cmd` splitter in res://scripts/cli/cli_session.gd.
##
## `command_lines` is a static function on the CLI script, so these exercise the
## real grouping without starting a session: it takes the words the shell handed
## us after `cmd` and returns the command lines `_handle` will be fed.
##
## The rule under test: where one command ends is decided by the words, not by
## what the shell did to them.  Each command takes as many following words as its
## arity allows (ARG_MAX, narrowed by NUMERIC_ARGS and ARG_WORDS), and a command
## word only starts a new command once the current one is complete.  So `action
## drop` stays one command (`drop` is the target name) while `log help` is two
## (`log` takes numbers only) and a bare `json` never eats the next command.
##
## The other half is `split_words`, which turns a command line into the words
## `_handle` dispatches on: a double-quoted span is one word with the quotes
## dropped, which is how a seat name containing a space (`Bot 2`) gets through.


const Session := preload("res://scripts/cli/cli_session.gd")

## Command lines as a person or agent would type them, used below to check that
## the two steps of the one-shot path (flatten + group, then split again) hand
## `_handle` exactly the words it would get from the same line typed in the REPL.
const HUMAN_LINES := [
	"new 1 2 42", "status", "hit", "action 0", "action drop", "drop", "next",
	"auto", "autoall", "sim 3 2 5", "log 5", "json", "json on", "help", "quit",
	"5", "dance now", 'action "Bot 2"', 'new "1" 2 42', "action Bot", 'action ""',
]


# ---------------------------------------------------------------- helpers

func _split(args: Array) -> Array[String]:
	## command_lines() over a plain Array of argv words, so the expectations
	## below read like the command line they stand for.
	return Session.command_lines(PackedStringArray(args))


func _parts(line: String) -> PackedStringArray:
	## The words `_handle` dispatches on.
	return Session.split_words(line)


func _words(args: Array) -> PackedStringArray:
	## Every argument in `args`, flattened the way the CLI flattens the shell's
	## arguments: quoted spans stay one word, so the round trip below compares
	## arguments rather than space-separated tokens.
	var out := PackedStringArray()
	for arg in args:
		out.append_array(Session.split_words(String(arg)))
	return out


# ---------------------------------------------------------------- quoting styles

func test_quoted_groups_and_bare_words_agree() -> void:
	var quoted := _split(["new 1 2 42", "status"])
	var unquoted := _split(["new", "1", "2", "42", "status"])
	var one_token := _split(["new 1 2 42 status"])
	var expected := ["new 1 2 42", "status"]
	assert_eq(quoted, expected, "each quoted group is one command")
	assert_eq(unquoted, expected, "the same commands, unquoted")
	assert_eq(one_token, expected, "and quoted together in a single argument")


func test_both_quoting_styles_survive_a_whole_session() -> void:
	var quoted := _split(["new 1 2 42", "hit", "action 0", "stay"])
	var unquoted := _split(["new", "1", "2", "42", "hit", "action", "0", "stay"])
	assert_eq(quoted, unquoted, "quoting changes nothing about where commands start")


func test_case_of_the_words_is_passed_through() -> void:
	## `_handle` lower-cases the command word itself; the splitter only needs to
	## recognise it, not rewrite it.
	assert_eq(_split(["NEW", "1", "2", "Status"]), ["NEW 1 2", "Status"])


# ---------------------------------------------------------------- arguments that are command words

func test_action_takes_a_command_word_as_its_target() -> void:
	## The bug this guards: `drop` is both a target name and a command.
	assert_eq(_split(["action", "drop"]), ["action drop"])
	assert_eq(_split(["new", "1", "2", "7", "hit", "action", "drop"]),
		["new 1 2 7", "hit", "action drop"],
		"a full one-shot session keeps the target with its command")


func test_action_takes_exactly_one_word() -> void:
	assert_eq(_split(["action", "0", "status"]), ["action 0", "status"],
		"the slot is used up by the first argument")
	assert_eq(_split(["hit", "action", "drop", "next"]), ["hit", "action drop", "next"],
		"and only the first word")


func test_log_takes_numbers_only() -> void:
	## `log` has one argument slot, but it must be an integer, so `help` is free
	## to be the next command.  `_cmd_log` could not use a word either way.
	assert_eq(_split(["log", "help"]), ["log", "help"])
	assert_eq(_split(["log", "3", "status"]), ["log 3", "status"])
	assert_eq(_split(["log"]), ["log"], "log with no argument is a complete command")


func test_numeric_commands_stop_at_any_command_word() -> void:
	assert_eq(_split(["new", "1", "2", "status"]), ["new 1 2", "status"],
		"new fills its slots from left to right, then hands over")
	assert_eq(_split(["sim", "3", "hit"]), ["sim 3", "hit"])
	assert_eq(_split(["new", "1", "games"]), ["new 1", "games"],
		"a word that cannot be an int is not an argument either")
	assert_eq(_split(["sim", "3", "games"]), ["sim 3 games"],
		"except in `sim`'s profile-slot, where a short word is a profile attempt for "
		+ "the command to refuse with one usage error")


func test_zero_arity_commands_never_swallow_a_word() -> void:
	for cmd in ["status", "hit", "h", "stay", "s", "next", "drop", "auto",
		"autoall", "help", "quit", "q", "exit"]:
		assert_eq(_split([cmd, "next"]), [cmd, "next"],
			"'%s' takes no argument, so 'next' is its own command" % cmd)


# ---------------------------------------------------------------- empty input

func test_no_arguments_yield_no_commands() -> void:
	assert_eq(_split([]), [], "`cmd` on its own runs nothing")
	assert_eq(_split(["", "  "]), [], "blank arguments from the shell are dropped")
	assert_eq(_split(["", "status", "", "hit", " "]), ["status", "hit"],
		"and never reach _handle as an empty line")


# ---------------------------------------------------------------- unknown commands

func test_unknown_command_passes_through_untouched() -> void:
	## Semantics: an unrecognised word opens a line that keeps every following
	## word up to the next command word, so `_handle` reports it once —
	## "unknown command 'dance'" — and the session continues.
	assert_eq(_split(["dance", "like", "this", "status"]), ["dance like this", "status"])
	assert_eq(_split(["new", "1", "2", "42", "oops"]), ["new 1 2 42", "oops"])


func test_words_before_the_first_command_stay_together() -> void:
	assert_eq(_split(["5", "6", "hit"]), ["5 6", "hit"],
		"a leading run of non-commands is one unknown command")


func test_words_beyond_the_arity_start_a_new_line() -> void:
	assert_eq(_split(["new", "1", "2", "42", "5"]), ["new 1 2 42", "5"],
		"the extra number is not silently folded into `new`")


# ---------------------------------------------------------------- quoted arguments

func test_a_quoted_span_is_one_word() -> void:
	## The whole point of `split_words`: a seat name with a space in it arrives as
	## a single argument, quotes removed, which is what `_cmd_action` compares
	## against `state.players[i].name`.
	assert_eq(_parts('action "Bot 2"'), PackedStringArray(["action", "Bot 2"]))
	assert_eq(_parts('new "1" 2 42'), PackedStringArray(["new", "1", "2", "42"]))
	assert_eq(_parts('"Bot 2"'), PackedStringArray(["Bot 2"]))
	assert_eq(_parts('action   "Bot  2"'), PackedStringArray(["action", "Bot  2"]),
		"runs of spaces separate words; spaces inside quotes do not")


func test_unquoted_words_split_exactly_as_before() -> void:
	## Regression guard for every form that worked before quoting existed: with no
	## quotes in the line, `split_words` is the plain whitespace split.
	for line in HUMAN_LINES:
		if '"' in line:
			continue
		assert_eq(_parts(line), PackedStringArray(line.split(" ", false)),
			"'%s' splits as it always did" % line)


func test_an_unbalanced_quote_runs_to_the_end_of_the_line() -> void:
	## Nobody wants a crash or a dropped argument from a forgotten closing quote:
	## the span simply ends at the end of the line.
	assert_eq(_parts('action "Bot 2'), PackedStringArray(["action", "Bot 2"]))


func test_the_arity_splitter_hands_a_quoted_name_to_one_command() -> void:
	## One-shot mode: a quoted span inside an argument is one word, so it fills
	## `action`'s single slot and the line `_handle` gets still splits into the
	## name as one argument.  A word that contains a space goes back out quoted.
	assert_eq(_split(['action "Bot 2"']), ['action "Bot 2"'])
	assert_eq(_parts('action "Bot 2"'), PackedStringArray(["action", "Bot 2"]))
	assert_eq(_split(['action "Bot 2"', "status"]), ['action "Bot 2"', "status"],
		"the next command still starts on its own line")
	assert_eq(_split(['hit', 'action "Bot 2"']), ["hit", 'action "Bot 2"'])
	assert_eq(_split(["action", "Bot", "2"]), ["action Bot", "2"],
		"unquoted, a name stays one word: the extra word is its own line")


# ---------------------------------------------------------------- json arguments

func test_json_only_eats_on_or_off() -> void:
	## The footgun: `json` has one argument slot, and anything in that slot used to
	## be swallowed, so `cmd new 1 2 7 json status` ran `json status` — a usage
	## error, and no status.  Only the two setting words continue the command.
	assert_eq(_split(["json", "on", "status"]), ["json on", "status"])
	assert_eq(_split(["json", "off", "hit"]), ["json off", "hit"])
	assert_eq(_split(["json", "ON"]), ["json ON"], "the words are matched case-insensitively")
	assert_eq(_split(["json", "status"]), ["json", "status"],
		"a bare toggle leaves the next command alone")
	assert_eq(_split(["json", "hit"]), ["json", "hit"],
		"even when the next word could be a game command")
	assert_eq(_split(["new", "1", "2", "7", "json", "status", "hit"]),
		["new 1 2 7", "json", "status", "hit"], "the whole one-shot form")


# ---------------------------------------------------------------- sim export argument

func test_sim_takes_an_optional_trailing_export_word() -> void:
	## `sim` has three integer slots plus one optional export word (see
	## EXPORT_WORDS), so an unquoted `cmd sim 5 3 7 csv` is one command and the
	## format is its 4th argument — the same words `_cmd_sim` reads in the REPL.
	assert_eq(_split(["sim", "5", "3", "7", "csv"]), ["sim 5 3 7 csv"])
	assert_eq(_split(["sim", "5", "3", "7", "jsonl"]), ["sim 5 3 7 jsonl"])
	assert_eq(_split(["sim 5 3 7 csv"]), ["sim 5 3 7 csv"],
		"a quoted whole line groups the same way")
	assert_eq(_split(["sim", "3", "csv"]), ["sim 3 csv"],
		"the export word fills the trailing slot even without all the integers")


func test_sim_export_slot_does_not_swallow_the_next_command() -> void:
	## Only csv/jsonl continue `sim`; a real command word still starts the next
	## command once the format has been given (or is absent), so sessions chain.
	assert_eq(_split(["sim", "3", "3", "7", "csv", "status"]),
		["sim 3 3 7 csv", "status"])
	assert_eq(_split(["sim", "3", "hit"]), ["sim 3", "hit"],
		"unchanged: a command word is not an export format")


# ---------------------------------------------------------------- sim profile-slot

func test_sim_takes_a_profile_letters_token_in_its_seats_slot() -> void:
	## `sim` names its seats by profile in the same slot that takes the seat count,
	## so an unquoted `cmd sim 300 rrbc 7 csv` is one command.  No command word is
	## spelled only of PROFILE_LETTERS characters, which is what makes a letters
	## token safe to group without knowing which slot it landed in.
	assert_eq(_split(["sim", "300", "rrbc", "7", "csv"]), ["sim 300 rrbc 7 csv"])
	assert_eq(_split(["sim", "3", "rb", "7"]), ["sim 3 rb 7"])
	assert_eq(_split(["sim 12 rbc 7"]), ["sim 12 rbc 7"],
		"a quoted whole line groups the same way")
	assert_eq(_split(["sim", "3", "rbcr", "7", "status"]), ["sim 3 rbcr 7", "status"],
		"the slots still run out: a command word after them starts the next command")


func test_a_bad_profile_token_belongs_to_sim_and_not_to_a_new_command() -> void:
	## `rbx` names no profile, but grouping it with `sim` is what lets the command
	## refuse the whole line with one usage error; left to the splitter it would play
	## a default three-bot game and then report an unknown command, two answers when
	## the reader typed one command.
	assert_eq(_split(["sim", "3", "rbx", "7"]), ["sim 3 rbx 7"])
	assert_eq(_split(["sim", "3", "turbo"]), ["sim 3 turbo"],
		"a profile word spelled out is a profile-slot typo, not a command")
	assert_eq(_split(["sim", "3", "hit"]), ["sim 3", "hit"],
		"a real command word is still never swallowed")
	assert_eq(_split(["sim", "3", "rbcr", "7", "csv", "status"]),
		["sim 3 rbcr 7 csv", "status"], "and a filled command still chains")


# ---------------------------------------------------------------- matchup flag + tail

func test_matchup_takes_the_runs_flag_and_the_export_word() -> void:
	## `--runs` sits in front of the count and `csv`/`jsonl` trails it, so six words
	## belong to the command (see ARG_MAX); the seventh, if it is a command word, is
	## the next command.
	assert_eq(_split(["matchup", "reckless", "cautious", "--runs", "600", "42", "csv"]),
		["matchup reckless cautious --runs 600 42 csv"])
	assert_eq(_split(["matchup", "balanced", "reckless", "3", "42", "jsonl"]),
		["matchup balanced reckless 3 42 jsonl"], "the export tail without the flag")
	assert_eq(_split(["matchup", "reckless", "cautious", "3", "42", "status"]),
		["matchup reckless cautious 3 42", "status"],
		"unchanged: the words still run out at a command word")
	assert_eq(_split(["matchup", "reckless", "cautious", "3", "42", "csv", "status"]),
		["matchup reckless cautious 3 42 csv", "status"])


func test_matchup_takes_profile_letters_in_either_profile_slot() -> void:
	## The letters belong in `ARG_WORDS` for the same reason the profile words do:
	## `_cmd_matchup` can only refuse a token that reaches it.  Grouping `r` here is
	## safe because no command word is spelled `r`, `b` or `c`, so the six slots still
	## run out at the next real command.
	assert_eq(_split(["matchup", "r", "b", "3", "41", "csv"]),
		["matchup r b 3 41 csv"], "a whole letters line is one command")
	assert_eq(_split(["matchup", "r", "balanced", "2", "7"]),
		["matchup r balanced 2 7"], "mixed spellings group the same way")
	assert_eq(_split(["matchup", "reckless", "b", "--runs", "600", "42"]),
		["matchup reckless b --runs 600 42"], "the flag is unaffected by the spelling")
	assert_eq(_split(["matchup", "r", "b", "3", "42", "status"]),
		["matchup r b 3 42", "status"], "and a command word still starts the next command")
	assert_eq(_split(["matchup", "rb", "b", "3"]), ["matchup", "rb b 3"],
			"a two-letter token is not an accepted word: the command ends there, and what"
			+ " follows is the bogus command `_handle` reports once")


func test_a_glued_seats_token_stays_with_sim() -> void:
	## `5rb` is the one seats token that starts with a digit, which makes it not an
	## identifier and so invisible to the plain `_is_profile_token` test.  Grouping it
	## (and a typo of the same shape) is what lets `_cmd_sim` answer with the one usage
	## line the reader needs, instead of playing a default table and then reporting an
	## unknown command.
	assert_eq(_split(["sim", "12", "5rb", "7"]), ["sim 12 5rb 7"])
	assert_eq(_split(["sim", "300", "6rb", "7", "csv"]), ["sim 300 6rb 7 csv"],
		"the export word still trails a glued seats token")
	assert_eq(_split(["sim", "3", "5rbx", "7"]), ["sim 3 5rbx 7"], "including the typo form")
	assert_eq(_split(["sim", "3", "5rb", "hit"]), ["sim 3 5rb", "hit"],
		"a real command word is never swallowed, digits or no digits")


# ---------------------------------------------------------------- invariants

func test_the_two_splitting_steps_agree_on_every_command_line() -> void:
	## The one-shot path flattens the words and groups them; `_handle` then splits
	## each line again.  Running both steps over a typed line has to hand out the
	## same words the REPL would dispatch, quotes included.
	for line in HUMAN_LINES:
		var words := PackedStringArray()
		for out in _split([line]):
			words.append_array(_parts(out))
		assert_eq(words, _parts(line), "line '%s'" % line)


func test_no_word_is_lost_or_duplicated() -> void:
	for args in [
		["new", "1", "2", "42", "status"],
		["new 1 2 42 status hit"],
		["action", "drop"],
		["log", "help"],
		["sim", "3", "hit"],
		["dance", "now", "quit"],
		['action "Bot 2"', "status"],
		["json", "status"],
		["oops"],
	]:
		## Whatever the grouping, the words out are the words in — nothing is
		## swallowed by a command that never saw it.
		assert_eq(_words(_split(args)), _words(args), "round trip for %s" % [args])


func test_the_arity_table_only_lists_real_commands() -> void:
	## A typo in ARG_MAX, NUMERIC_ARGS or ARG_WORDS would make a command eat the
	## next one, so every table has to stay in step with COMMAND_WORDS.
	for cmd in Session.ARG_MAX:
		assert_true(Session.COMMAND_WORDS.has(cmd), "ARG_MAX lists unknown command '%s'" % cmd)
	for cmd in Session.NUMERIC_ARGS:
		assert_true(Session.COMMAND_WORDS.has(cmd), "NUMERIC_ARGS lists unknown command '%s'" % cmd)
	for cmd in Session.ARG_WORDS:
		assert_true(Session.COMMAND_WORDS.has(cmd), "ARG_WORDS lists unknown command '%s'" % cmd)
		assert_true(Session.ARG_MAX.has(cmd), "ARG_WORDS constrains a command with no slot")


func test_every_command_word_starts_a_line_on_its_own() -> void:
	## A bare command word with nothing after it is always a complete command.
	for cmd in Session.COMMAND_WORDS:
		assert_eq(_split([cmd]), [cmd])
