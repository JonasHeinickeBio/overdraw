extends SceneTree
## Headless CLI frontend for Overdraw — the dev route, run from a checkout.
##
## Usage:
##   ./overdraw                      # interactive REPL (terminal or pipe)
##   ./overdraw cmd <command>...     # one-shot: run the commands, then exit
##   printf "new 1 2 42\nhit\n..." | ./overdraw
##
## Everything the CLI can *do* lives in `scripts/cli/cli_session.gd` (`CliSession`:
## the command table, the one-shot splitter, the game and the bot drivers).  This
## file is only the printer for that engine: it reads argv and stdin, hands each
## command line to the session, and `print`s the text it gets back — one print per
## command, byte-identical to the per-line prints this script used to make.
##
## The reason for the split is the exported binary.  Since Godot 4.6 `-s/--script`
## is marked X (editor builds and path-override-enabled templates only), so a
## shipped `overdraw.x86_64` ignores it and boots `run/main_scene`: this route
## cannot reach it any more.  `scripts/cli/cli_runner.gd` is the second printer,
## which the main scene installs in place of the GUI when a shipped build is given
## CLI arguments.  Both drive the same `CliSession`, so the same commands, the same
## transcript and the same rules engine (`scripts/core`) back either one.
##
## Runs the exact same pure rules engine (scripts/core) as the Godot UI,
## so anything an agent does here is verified game logic.

var _session := CliSession.new()


func _initialize() -> void:
	print(CliSession.BANNER)
	var args := OS.get_cmdline_user_args()
	if args.size() > 0 and args[0] == "cmd":
		for out in _session.run_batch(CliSession.command_lines(PackedStringArray(args.slice(1)))):
			if out != "":
				print(out)
		quit()
		return
	for notice in CliSession.STARTUP_NOTICES:
		print(notice)
	var lines := CliSession.read_stdin()
	if lines.is_empty():
		push_error("no commands on stdin — pipe or redirect them, or use 'cmd' mode")
		quit()
		return
	for line in CliSession.repl_commands(lines):
		print(CliSession.echo(line))
		var out := _session.run_line(line)
		if out != "":
			print(out)
		if _session.wants_quit():
			break
	quit()
