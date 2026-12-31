extends GutTest
## Tests for the CLI command engine in res://scripts/cli/cli_session.gd.
##
## These exist because the command engine no longer needs a running engine loop.
## Before the extraction every command printed straight to stdout, so the only way
## to see what a command did was to start a `SceneTree` script (`-s`) and capture
## the process — which no GUT script can do.  `CliSession` returns the text instead
## of printing it, so this suite drives a whole game, one command line at a time,
## in-process: no SceneTree, no subprocess, no stdout capture.
##
## What is pinned here is the transcript contract both front ends print verbatim:
## `run_line` returns the human output of one command plus the `json on` machine
## line when that mode is on, joined with "\n" and with the FINAL newline dropped
## (the front end's single `print` puts it back, which is what makes the dev `-s`
## route and the exported native route byte-identical to the CLI that shipped
## before the extraction — proved by the OLD/NEW transcript diff in the PR).
##
## Every game uses a FIXED, non-zero seed (0 means "take the clock", which would
## make the run non-reproducible), and assertions are on the text a command made.

const Session := preload("res://scripts/cli/cli_session.gd")


# ---------------------------------------------------------------- run_line basics

func test_new_starts_a_game_and_prompts() -> void:
	var out := _session().run_line("new 1 2 42")
	assert_true(out.begins_with("Game started: Human 1, Bot 1, Bot 2"),
			"`new` names its seats 1-based, humans then bots (got: %s)" % out)
	assert_true(out.contains("-> "), "and ends with the turn prompt naming the actor: %s" % out)


func test_the_last_newline_belongs_to_the_printer() -> void:
	## Line-based commands return their lines joined with "\n" and nothing after,
	## so `print(run_line(x))` reproduces the old run of one `print` per line.
	for line in ["new 1 2 42", "status", "hit"]:
		var out := _session().run_line(line)
		assert_false(String(out).ends_with("\n"), "'%s' returns no trailing newline" % line)
		assert_gt(out.length(), 0, "'%s' returns something to print" % line)


func test_hit_and_stay_move_the_turn_along() -> void:
	var s := _session()
	var start := s.run_line("new 1 2 42")
	assert_true(start.contains("Human 1's turn"), "seat 0 acts first: %s" % start)
	var hit := s.run_line("hit")
	assert_true(hit.contains("drew") or hit.contains("exhausted"),
			"`hit` reports the card it drew: %s" % hit)
	assert_eq(s.state.current, 1, "the turn passed to the next seat")
	var stay := s.run_line("stay")
	assert_true(stay.contains("banks"), "`stay` banks a score: %s" % stay)


func test_status_lists_every_seat_and_marks_the_actor() -> void:
	var blocks := _drive(["status"])
	var status := blocks[1]
	assert_true(status.contains("--- Round 1 | phase: TURN |"), status)
	assert_true(status.contains(">> [0]"), "the acting seat is marked with >> : %s" % status)
	for seat in ["Human 1", "Bot 1", "Bot 2"]:
		assert_true(status.contains(seat), "status lists every seat (%s missing)" % seat)


func test_log_prints_the_engine_log_indented() -> void:
	var blocks := _drive(["log 3"])
	var log := blocks[1]
	assert_false(log.is_empty(), "a fresh game already has log lines to show: %s" % log)
	for line in log.split("\n"):
		assert_true(String(line).begins_with("  "),
				"log lines keep the two-space indent print(\"  \", …) gave them: %s" % line)


func test_autoall_plays_the_game_out_to_a_winner() -> void:
	## One command, a whole game: the loop that used to live inside the SceneTree
	## script is plain session code now, so a GUT test can finish a match.
	var blocks := _drive(["autoall"], 7)
	assert_true(blocks[1].contains("WINS with"), "autoall ends with the winner: %s" % blocks[1])


func test_the_same_seed_gives_the_same_transcript() -> void:
	## The determinism the sim and the CI gates lean on, checked through the CLI
	## layer rather than the engine: same seed + same commands = the same bytes.
	var runs := [_drive(["autoall"], 7), _drive(["autoall"], 7)]
	assert_eq(runs[0], runs[1], "two sessions, one seed, one transcript")
	assert_ne(_drive(["autoall"], 7), _drive(["autoall"], 8),
			"a different seed is a different game")


# ---------------------------------------------------------------- json mode

func test_json_output_is_off_by_default() -> void:
	var blocks := _drive(["status"])
	assert_false(blocks[1].contains('"cmd":'), "no machine line unless asked for")


func test_json_mode_appends_one_machine_line_per_command() -> void:
	var s := _session()
	s.run_line("new 1 2 42")
	s.run_line("json on")
	var out := s.run_line("hit")
	var lines := out.split("\n")
	var tail := String(lines[lines.size() - 1])
	assert_true(tail.begins_with("{"), "the JSON line comes last: %s" % out)
	var parsed: Variant = JSON.parse_string(tail)
	assert_true(parsed is Dictionary, "and it parses: %s" % tail)
	var obj: Dictionary = parsed
	assert_eq(obj["cmd"], "hit", "it names the command it describes")
	assert_true(bool(obj["ok"]), "a good command reports ok=true")
	assert_true(obj.has("state") and obj["state"] != null, "and carries the snapshot")


func test_json_mode_reports_a_failed_command() -> void:
	## `hit` with no game: the prose line and ok=false travel together, which is
	## all an agent driving the exported binary has to parse.
	var s := _session()
	s.run_line("json on")
	var out := s.run_line("hit")
	var lines := out.split("\n")
	var obj: Dictionary = JSON.parse_string(String(lines[lines.size() - 1]))
	assert_false(bool(obj["ok"]), "ok=false on the failed command")
	assert_eq(obj["error"], "no game — use 'new 1 2' first",
			"the error field repeats the prose line")


# ---------------------------------------------------------------- sim

func test_sim_reports_and_exports_in_one_block() -> void:
	## `sim` plays its own games inside one command line: human summary first,
	## then the bot tally, then the csv header and one row per game.
	var out := _session().run_line("sim 3 3 7 csv")
	var lines := out.split("\n")
	assert_true(String(lines[0]).begins_with("sim: 3 games (3 completed), 3 bots"),
			"summary leads the block: %s" % out)
	assert_true(String(lines[1]).begins_with("  Bot 1: "), "wins per bot next: %s" % lines[1])
	assert_eq(String(lines[4]), "seed,winner,rounds,score_0,score_1,score_2,profiles",
			"the csv header follows the tally: %s" % lines[4])
	assert_true(String(lines[5]).begins_with("7,"),
			"rows are seeded base, base+1, base+2 (got %s)" % lines[5])
	assert_eq(lines.size(), 1 + 3 + 1 + 3, "summary + 3 bots + header + 3 rows: %d lines" % lines.size())


func test_sim_usage_line_is_an_error() -> void:
	## Out-of-range arguments are a reportable failure, not a print: this is what
	## makes `++ --cmd "sim 0 3"` exit non-zero in the exported route.
	var s := _session()
	assert_eq(s.run_line("sim 0 3 7"),
			"usage: sim <games 1-10000> <bots 2-8> [seed 0 or positive]")
	assert_true(s.failed, "a rejected `sim` flags the session")


# ---------------------------------------------------------------- errors

func test_a_failed_command_does_not_stop_the_session() -> void:
	## An error is a printed line, not an exception: the game is untouched and the
	## next command still runs.
	var s := _session()
	s.run_line("new 1 2 42")
	var out := s.run_line("next")  # the round is nowhere near over
	assert_true(out.contains("round is not over"), out)
	assert_true(s.failed, "and it counts as a failure for the front end's exit status")
	assert_true(s.run_line("status").contains("--- Round 1"), "the session kept running")


func test_unknown_command_points_at_help_and_flags_the_session() -> void:
	var s := _session()
	assert_false(s.failed, "a clean session has not failed")
	assert_eq(s.run_line("bogus"), "unknown command 'bogus' — type 'help'")
	assert_true(s.failed, "an unknown word is an error, not silence")


func test_no_game_errors_use_the_two_published_messages() -> void:
	## The commands that want a table say so with the hint, the ones that only
	## need a game say `no game`.  Both wordings are contract (an agent greps for
	## them), so they are pinned here rather than in a subprocess transcript.
	for line in ["status", "hit", "stay", "h", "s"]:
		var s := _session()
		assert_eq(s.run_line(line), "no game — use 'new 1 2' first", "'%s' with no game" % line)
		assert_true(s.failed, "'%s' with no game failed" % line)
	for line in ["next", "log", "auto", "autoall"]:
		var s := _session()
		assert_eq(s.run_line(line), "no game", "'%s' with no game" % line)
		assert_true(s.failed, "'%s' with no game failed" % line)


func test_valid_commands_never_set_failed() -> void:
	var blocks := _drive(["status", "hit", "log 2", "help", "sim 2 3 9"])
	assert_eq(blocks.size(), 6, "every line produced a block")
	assert_false(_failed_after(["new 1 2 42", "status", "hit", "log 2", "help", "sim 2 3 9"]),
			"a clean run leaves the flag down")


# ---------------------------------------------------------------- quit / batch

func test_quit_requests_the_end_and_prints_nothing() -> void:
	var s := _session()
	assert_eq(s.run_line("quit"), "", "`quit` has no output of its own")
	assert_true(s.wants_quit(), "and it asks the front end to stop")
	assert_false(s.failed, "leaving is not an error")


func test_run_batch_stops_after_quit() -> void:
	## `cmd status quit status` must not run the third command: one block per line
	## up to and including the quit, then nothing.
	var s := _session()
	assert_eq(s.run_batch(["status", "quit", "status"]), ["no game — use 'new 1 2' first", ""])
	assert_true(s.wants_quit())


func test_aliases_are_the_same_commands() -> void:
	assert_eq(_drive(["hit"]), _drive(["h"]), "h is hit")
	var s := _session()
	s.run_line("exit")
	assert_true(s.wants_quit(), "exit quits")
	var stayed := _drive(["stay"])
	var alias := _drive(["s"])
	assert_eq(stayed, alias, "s is stay")


# ---------------------------------------------------------------- REPL text

func test_repl_commands_skips_blank_and_comment_lines() -> void:
	var kept := Session.repl_commands(PackedStringArray([
		"new 1 2 42", "", "   ", "# a note", "  # indented note  ", "hit",
	]))
	assert_eq(kept, ["new 1 2 42", "hit"], "blank and '#' lines never reach the engine")


func test_repl_echo_marks_the_line_being_run() -> void:
	## `> command` is what makes a piped session read back as a transcript, so it
	## is part of the published output the README's example session shows.
	assert_eq(Session.echo("hit"), "> hit")
	assert_eq(Session.echo('new 1 2 42'), "> new 1 2 42")


func test_banner_help_and_notices_are_shared_constants() -> void:
	## Both front ends print these verbatim, so a reword cannot drift one route
	## away from the other (and HELP's own README guard lives in
	## test_readme_commands.gd).
	assert_true(String(Session.BANNER).contains("O V E R D R A W"), Session.BANNER)
	assert_true(String(Session.BANNER).ends_with("\n"), "the banner's blank line is part of it")
	assert_eq(Session.STARTUP_NOTICES.size(), 2, "the ready hint is two lines")
	assert_true(String(Session.HELP).contains("autoall"), "HELP still documents autoall")


# ---------------------------------------------------------------- plumbing

func _session() -> Session:
	## A fresh session with no game started (the state every CLI process begins in).
	return Session.new()


func _drive(lines: Array[String], seed_val: int = 42) -> Array[String]:
	## Runs `lines` on one fresh session and returns the block each line produced.
	## `new` is prefixed unless the caller starts the game itself, so a test reads
	## as the commands a person would actually type.
	var cmds: Array[String] = ["new 1 2 %d" % seed_val]
	cmds.append_array(lines)
	return _session().run_batch(cmds)


func _failed_after(lines: Array[String]) -> bool:
	## Whether running `lines` on a fresh session leaves the failed flag set.
	var s := _session()
	s.run_batch(lines)
	return s.failed
