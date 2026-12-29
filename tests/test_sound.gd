extends GutTest
## Pure tests for the procedural tone generator in `scripts/ui/sound.gd`.
##
## These exercise the generator only — every tone is built from `UiSound.generate`,
## a static function that needs no scene tree, no `AudioStreamPlayer` and no audio
## device, so they run in the ordinary headless GUT pass. The wiring of the tones
## into the live UI (mute-by-default, and firing a cue through a real player) is
## covered by `scripts/tools/ui_smoke.gd`, which drives the same handler code the
## buttons call.


func test_stream_names_are_the_four_tones() -> void:
	assert_eq(",".join(UiSound.stream_names()), "draw,bank,bust,win",
		"the generator exposes exactly the wired cue names")


func test_every_named_tone_generates_a_stream() -> void:
	for tone in UiSound.stream_names():
		var s := UiSound.generate(tone)
		assert_not_null(s, "tone '%s' generates a stream" % tone)
		if s == null:
			continue
		assert_eq(s.mix_rate, UiSound.RATE, "tone '%s' is at the sample rate" % tone)
		assert_false(s.stereo, "tone '%s' is mono" % tone)
		assert_eq(s.format, AudioStreamWAV.FORMAT_16_BITS, "tone '%s' is 16-bit PCM" % tone)


func test_duration_is_in_the_named_range() -> void:
	# Each tone is a short cue: long enough to read, too short to get in the way.
	for tone in UiSound.stream_names():
		var s := UiSound.generate(tone)
		assert_gt(s.get_length(), 0.04, "tone '%s' is audible, not a click" % tone)
		assert_lt(s.get_length(), 0.5, "tone '%s' stays short" % tone)


func test_sample_count_matches_the_duration() -> void:
	# 16-bit PCM, one channel: two bytes per frame, frames = seconds * rate.
	var s := UiSound.generate(UiSound.DRAW)
	var frames := s.data.size() / 2
	assert_eq(frames, int(round(s.get_length() * UiSound.RATE)),
		"byte length is consistent with the reported duration")


func test_samples_are_non_silent_and_in_range() -> void:
	for tone in UiSound.stream_names():
		var peak := _peak(UiSound.generate(tone))
		assert_gt(peak, 0.0, "tone '%s' actually has samples (not silence)" % tone)
		assert_lte(peak, 1.0, "tone '%s' does not clip past full scale" % tone)


func test_generation_is_deterministic() -> void:
	# No RNG anywhere: the same name must always pack to the same bytes, so the
	# generator is reproducible and cheap to cache.
	for tone in UiSound.stream_names():
		var a := UiSound.generate(tone)
		var b := UiSound.generate(tone)
		assert_true(a.data == b.data, "tone '%s' is byte-for-byte reproducible" % tone)


func test_unknown_tone_is_null_without_error() -> void:
	assert_null(UiSound.generate("no-such-tone"), "an unknown name returns null")
	assert_null(UiSound.generate(""), "the empty name returns null")


func test_sound_starts_muted() -> void:
	## Sound is opt-in: a fresh helper must not play, and `play()` before any player
	## is wired is a silent no-op rather than a crash.
	var snd := UiSound.new()
	assert_true(snd.muted, "a new UiSound is muted by default")
	snd.play(UiSound.DRAW)
	snd.play("no-such-tone")
	assert_true(true, "playing while muted/no-player never crashes")


func test_instance_streams_match_the_generator() -> void:
	var snd := UiSound.new()
	for tone in UiSound.stream_names():
		var inst: AudioStreamWAV = snd.stream(tone)
		assert_not_null(inst, "the instance exposes a stream for '%s'" % tone)
		assert_true(inst.data == UiSound.generate(tone).data,
			"the instance stream for '%s' equals the static generator" % tone)
	assert_null(snd.stream("no-such-tone"), "the instance returns null for an unknown tone")


# ---------------------------------------------------------------- helpers


static func _peak(s: AudioStreamWAV) -> float:
	## The loudest sample in a 16-bit PCM stream, as a -1..1 float magnitude.
	var data: PackedByteArray = s.data
	var hi := 0
	for i in range(0, data.size() - 1, 2):
		var v := absi(data.decode_s16(i))
		if v > hi:
			hi = v
	return float(hi) / 32767.0
