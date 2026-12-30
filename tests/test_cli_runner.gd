extends GutTest
## Tests for the exported binary's CLI entry point, cli_runner.gd.
##
## The native route has exactly one risky line: the argument rule that decides
## whether the main scene builds the game or hands over to the CLI.  Get it too
## broad and a GUI launch (or `tools/check.sh`, which boots this very scene under an
## editor build) turns into a headless session; get it too narrow and the shipped
## binary has no CLI at all.  Both halves are pinned here — the pure argument rule
## `wants_cli`, and the editor-build gate that must keep the GUI gates intact.
##
## The argument list is passed in rather than read from `OS`, so these run in the
## suite's own process; the end-to-end form (`./overdraw.x86_64 --headless ++
## --cmd "new 1 2 42"`) is proved by the release workflow's Linux smoke step, which
## now runs the native route instead of the old `--main-pack` workaround.

const Runner := preload("res://scripts/cli/cli_runner.gd")


# ---------------------------------------------------------------- the argument rule

func test_the_documented_forms_ask_for_the_cli() -> void:
	for args in [
		["--cli"],
		["--cmd", "status"],
		["--cmd", "new 1 2 42", "--cmd", "autoall"],
		["--cmd=status"],
		["cmd", "new", "1", "2", "42", "status"],  # the dev wrapper's spelling
		["new", "1", "2", "42"],  # a bare command word: the form an agent forgets
		["status"],
		['action "Bot 2"'],
	]:
		assert_true(Runner.wants_cli(PackedStringArray(args)),
				"++ %s is a CLI invocation" % [args])


func test_a_gui_launch_never_asks_for_the_cli() -> void:
	for args in [
		[],
		["--fullscreen"],
		["--resolution", "1280x720"],
		["--", "++"],
		["play"],
		["--cli-tips"],  # a flag that merely starts with the CLI flag
		["", "  "],
	]:
		assert_false(Runner.wants_cli(PackedStringArray(args)),
				"++ %s is not a CLI invocation — the GUI must still build" % [args])


func test_command_tokens_drop_the_flags_and_keep_the_commands() -> void:
	## What survives is handed to `CliSession.command_lines`, so the tokens have to
	## be exactly the command words with the CLI markers removed.
	assert_eq(Runner.command_tokens(PackedStringArray(["--cmd", "new 1 2 42", "--cmd", "autoall"])),
			PackedStringArray(["new 1 2 42", "autoall"]), "each --cmd carries one line")
	assert_eq(Runner.command_tokens(PackedStringArray(["--cmd=status"])),
			PackedStringArray(["status"]), "--cmd=<line> is the same thing")
	assert_eq(Runner.command_tokens(PackedStringArray(["cmd", "new", "1", "2", "42"])),
			PackedStringArray(["new", "1", "2", "42"]), "a leading `cmd` is the marker")
	assert_eq(Runner.command_tokens(PackedStringArray(["new", "cmd", "status"])),
			PackedStringArray(["new", "cmd", "status"]),
			"only a LEADING `cmd` is the marker — a later one is somebody's argument")
	assert_eq(Runner.command_tokens(PackedStringArray(["--cli"])), PackedStringArray(),
			"--cli alone means: read stdin instead")


func test_the_one_shot_grouping_matches_the_dev_route() -> void:
	## `++ cmd new 1 2 42 status` has to produce the same two command lines as
	## `./overdraw cmd new 1 2 42 status`, because both feed the same splitter.
	var Session := preload("res://scripts/cli/cli_session.gd")
	var native := Session.command_lines(
			Runner.command_tokens(PackedStringArray(["cmd", "new", "1", "2", "42", "status"])))
	var dev := Session.command_lines(
			PackedStringArray(["new", "1", "2", "42", "status"]))
	assert_eq(native, dev, "same words in, same commands out: %s" % [native])


# ---------------------------------------------------------------- the editor gate

func test_the_suite_process_is_an_editor_build() -> void:
	## The gate below only means something if this is true, and it is the fact the
	## whole design leans on: GUT, ui_smoke and the GUI boot stage all run the
	## standard editor binary, where `-s` still works and must keep working.
	assert_true(OS.has_feature("editor"),
			"GUT runs on the editor binary (features: %s)" % _feature_note())


func test_an_editor_build_never_hands_the_main_scene_to_the_cli() -> void:
	## Even with CLI arguments in hand — which is exactly how `--main-pack` and the
	## old smoke steps used the editor binary — an editor build must build the GUI.
	assert_false(Runner.cli_requested(),
			"an editor build keeps the interface; the CLI there is `godot -s`")


# ---------------------------------------------------------------- plumbing

func _feature_note() -> String:
	## The feature flags a reader needs to judge the assertion above.
	var seen: Array[String] = []
	for name in ["editor", "template_debug", "template_release"]:
		if OS.has_feature(name):
			seen.append(name)
	return ", ".join(seen) if not seen.is_empty() else "none"
