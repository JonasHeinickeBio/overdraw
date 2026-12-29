extends GutTest
## Tests for the one-shot `cmd` splitter in res://scripts/cli/cli.gd.
##
## `command_lines` is a static function on the CLI script, so these exercise the
## real grouping without starting a session: it takes the words the shell handed
## us after `cmd` and returns the command lines `_handle` will be fed.
##
## The rule under test: quoting carries no meaning, the words do.  Each command
## takes as many following words as its arity allows (ARG_MAX), and a command
## word only starts a new command once the current one is complete.  So
## `action drop` stays one command (`drop` is the target name) while `log help`
## is two (`log` takes numbers only).


const Cli := preload("res://scripts/cli/cli.gd")


# ---------------------------------------------------------------- helpers

func _split(args: Array) -> Array[String]:
	## command_lines() over a plain Array of argv words, so the expectations
	## below read like the command line they stand for.
	return Cli.command_lines(PackedStringArray(args))


func _words(args: Array) -> PackedStringArray:
	## Every word in `args`, flattened the way the shell would hand them over.
	var out := PackedStringArray()
	for arg in args:
		out.append_array(String(arg).split(" ", false))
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
	assert_eq(_split(["sim", "3", "games"]), ["sim 3", "games"],
		"a word that cannot be an int is not an argument either")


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


# ---------------------------------------------------------------- invariants

func test_no_word_is_lost_or_duplicated() -> void:
	for args in [
		["new", "1", "2", "42", "status"],
		["new 1 2 42 status hit"],
		["action", "drop"],
		["log", "help"],
		["sim", "3", "hit"],
		["dance", "now", "quit"],
		["oops"],
	]:
		## Whatever the grouping, the words out are the words in — nothing is
		## swallowed by a command that never saw it.
		assert_eq(_words(_split(args)), _words(args), "round trip for %s" % [args])


func test_the_arity_table_only_lists_real_commands() -> void:
	## A typo in ARG_MAX or NUMERIC_ARGS would make a command eat the next one,
	## so both tables have to stay in step with COMMAND_WORDS.
	for cmd in Cli.ARG_MAX:
		assert_true(Cli.COMMAND_WORDS.has(cmd), "ARG_MAX lists unknown command '%s'" % cmd)
	for cmd in Cli.NUMERIC_ARGS:
		assert_true(Cli.COMMAND_WORDS.has(cmd), "NUMERIC_ARGS lists unknown command '%s'" % cmd)


func test_every_command_word_starts_a_line_on_its_own() -> void:
	## A bare command word with nothing after it is always a complete command.
	for cmd in Cli.COMMAND_WORDS:
		assert_eq(_split([cmd]), [cmd])
