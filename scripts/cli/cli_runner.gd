extends Node
## CLI inside a *running game* — the native route for an exported Overdraw binary.
##
## Why this node exists: Godot 4.6 demoted `-s/--script` in the engine's own
## `--help` legend from R (editor builds, debug export templates and release
## export templates) to X (editor builds, plus templates built with
## `disable_path_overrides=false`, which official templates are not).  Measured on
## 4.8: a shipped `overdraw.x86_64` ignores `-s res://scripts/cli/cli.gd` silently
## and boots `run/main_scene`.  So the main scene is the only place a downloaded
## binary can still be handed commands, and this node is what it runs there:
##
##   ./overdraw.x86_64 --headless ++ --cmd "new 1 2 42" --cmd autoall
##   printf 'new 1 2 42\nautoall\n' | ./overdraw.x86_64 --headless ++ --cli
##
## `scripts/ui/main.gd` adds this node instead of building the interface, and it
## drives the same `CliSession` the in-repo `./overdraw` wrapper drives, so the
## transcript is the same bytes either way (banner first, `> command` echo per line
## in a stdin session).  `++` is how an export template starts the user-argument
## list — `OS.get_cmdline_user_args()`; `--` still works on 4.8, and no separator
## at all does not: then the words are engine flags and never reach the game.
##
## Two choices here differ from the dev route on purpose, both so that a script can
## drive the shipped asset without reading its prose:
##   - `--headless` is required on a machine with no display (an export creates its
##     window before any script runs, so the CLI cannot unilaterally go headless);
##   - the process exit status is 1 when a command failed or nothing was given,
##     where `cli.gd` has always exited 0 — the published wrapper contract.
##
## A Web (HTML5) export cannot use this route: a browser build gets no command line
## and no stdin at all, so the CLI stays a native-build feature (docs/BUILD.md).

const FLAG_CLI := "--cli"  ## session mode: read command lines from stdin
const FLAG_CMD := "--cmd"  ## one-shot mode: the next token is a command line
const WORD_CMD := "cmd"  ## the dev route's unflagged word, accepted for parity

var _nothing_to_run := false  ## set when a session was asked for and stdin was empty


func _ready() -> void:
	## Runs the whole session, then ends the process with the session's status.
	## Everything is synchronous (`read_stdin` blocks until EOF) so there is no
	## frame loop to wait for: one `_ready` is the entire CLI run.
	var session := CliSession.new()
	print(CliSession.BANNER)
	var tokens := command_tokens(OS.get_cmdline_user_args())
	if tokens.is_empty():
		_stdin_session(session)
	else:
		for text in session.run_batch(CliSession.command_lines(tokens)):
			if text != "":
				print(text)
	get_tree().quit(1 if session.failed or _nothing_to_run else 0)


static func cli_requested() -> bool:
	## Whether THIS process was launched as the CLI.  The editor half of the test is
	## the important one: in an editor build `./overdraw` (`-s cli.gd`) is the
	## documented route, and `tools/check.sh`, the GUT suite and `ui_smoke.gd` all
	## boot this scene expecting the interface — so the CLI never takes over there.
	return not OS.has_feature("editor") and wants_cli(OS.get_cmdline_user_args())


static func wants_cli(args: PackedStringArray) -> bool:
	## The pure argument half, so the rule is testable without restarting the
	## engine: a CLI flag, the dev route's `cmd` word, or a leading command word
	## (`++ new 1 2 42`, the unflagged form an agent reaches for when it forgets the
	## flag) ask for the CLI.  Anything else — an unknown word, or an engine-looking
	## one such as `--fullscreen` — leaves the GUI alone.
	for token in args:
		var words := CliSession.split_words(String(token))
		if words.is_empty():
			continue
		var first := String(words[0]).to_lower()
		if first == FLAG_CLI or first == FLAG_CMD or first == WORD_CMD:
			return true
		if first.begins_with(FLAG_CMD + "="):
			return true  # `--cmd=status`, the spelling a scripted caller guesses
		if CliSession.COMMAND_WORDS.has(first):
			return true  # `++ new 1 2 42`, the unflagged form an agent reaches for
	return false


static func command_tokens(args: PackedStringArray) -> PackedStringArray:
	## The tokens that carry commands, with the CLI flags themselves dropped: the
	## leading `cmd` word (`++ cmd new 1 2 42 status`, exactly the dev route's
	## argument list) and every `--cmd` / `--cli` marker.  What is left goes through
	## `CliSession.command_lines`, so quoting styles behave the same as in `cmd`
	## mode.  An empty result means "no command line was given": session mode.
	var out := PackedStringArray()
	for i in range(args.size()):
		var token := String(args[i]).strip_edges()
		if token == FLAG_CLI or token == FLAG_CMD:
			continue
		if token.begins_with(FLAG_CMD + "="):
			out.append(token.trim_prefix(FLAG_CMD + "="))  # `--cmd=new 1 2 42`
			continue
		if i == 0 and token == WORD_CMD:
			continue
		out.append(args[i])
	return out


func _stdin_session(session: CliSession) -> void:
	## Session mode: the piped/redirected stdin loop, printed as a transcript.
	for notice in CliSession.STARTUP_NOTICES:
		print(notice)
	var commands := CliSession.repl_commands(CliSession.read_stdin())
	if commands.is_empty():
		## Nothing arrived.  Say so instead of exiting silently: this is the case
		## of a `++ --cli` whose stdin was never redirected, which otherwise reads
		## as a successful run that produced no output.
		printerr("no commands on stdin — pipe or redirect them, or use '", FLAG_CMD,
				" <command>'")
		_nothing_to_run = true
		return
	for line in commands:
		print(CliSession.echo(line))
		var text := session.run_line(line)
		if text != "":
			print(text)
		if session.wants_quit():
			break
