class_name UiSound
extends RefCounted
## Optional UI sound cues for Overdraw, synthesised procedurally at load.
##
## Every tone is built from sine waves into a `PackedFloat32Array` and packed into
## an `AudioStreamWAV` (16-bit PCM, 44.1 kHz mono) in `_init`, so the project ships
## no audio files and never touches the network. A raised-sine envelope wraps each
## note so there are no clicks at its start or end.
##
## Sound is MUTED by default (`muted = true`): `play()` returns immediately unless
## the owner has unmuted it, and an unknown tone name is ignored rather than an
## error. That keeps the UI free to fire a cue from any state-transition point —
## including the headless smoke driver, which has no audio device at all.

const RATE := 44100

## Tone names. Each maps to one generated `AudioStreamWAV`.
const DRAW := "draw"   ## HIT: a short tick
const BANK := "bank"   ## STAY: a rising two-tone
const BUST := "bust"   ## a duplicate: a descending buzz
const WIN := "win"     ## OVERDRAW and game-win: a rising arpeggio

## Off until the player turns "Sound" on in the menu (see main.gd).
var muted := true

var _streams := {}
var _player: AudioStreamPlayer = null


func _init() -> void:
	for tone in stream_names():
		_streams[tone] = generate(tone)


static func stream_names() -> PackedStringArray:
	return PackedStringArray([DRAW, BANK, BUST, WIN])


## The stream for `tone`, or `null` for an unknown name (defensive: the UI can fire
## a cue it no longer distinguishes without a crash). Deterministic: the same name
## always packs to the same bytes, so a test can pin the generator.
static func generate(tone: String) -> AudioStreamWAV:
	match tone:
		DRAW:
			return _wav(_note(440.0, 0.06, 0.35))
		BANK:
			return _wav(_concat([_note(523.25, 0.06, 0.32), _note(783.99, 0.06, 0.32)]))
		BUST:
			return _wav(_sweep(320.0, 110.0, 0.2, 0.4, 0.5))
		WIN:
			return _wav(_concat([_note(523.25, 0.1, 0.3), _note(659.25, 0.1, 0.3),
				_note(783.99, 0.1, 0.3), _note(1046.5, 0.1, 0.35)]))
		_:
			return null


func stream(tone: String) -> AudioStreamWAV:
	return _streams.get(tone)


## The node that actually emits audio, supplied and parented by the UI (see
## main.gd `_build_sound`). Kept separate so the generator above needs no tree.
func set_player(player: AudioStreamPlayer) -> void:
	_player = player


## Fire a cue. No-ops when muted, when no player is wired, or when `tone` was never
## generated — the three ways a UI transition can legitimately have no sound.
func play(tone: String) -> void:
	if muted or _player == null:
		return
	var s: AudioStreamWAV = _streams.get(tone)
	if s == null:
		return
	_player.stream = s
	_player.play()


# ---------------------------------------------------------------- synthesiser


## One windowed sine note. `buzz` adds a second harmonic for a rougher tone.
static func _note(freq: float, dur: float, amp: float, buzz := 0.0) -> PackedFloat32Array:
	return _render(dur, amp, buzz, freq, freq)


## A sine whose frequency slides linearly from `f0` to `f1` across `dur` seconds.
static func _sweep(f0: float, f1: float, dur: float, amp: float, buzz := 0.0) -> PackedFloat32Array:
	return _render(dur, amp, buzz, f0, f1)


static func _render(dur: float, amp: float, buzz: float, f0: float, f1: float) -> PackedFloat32Array:
	var n := int(round(dur * RATE))
	var out := PackedFloat32Array()
	out.resize(n)
	var phase := 0.0
	for i in range(n):
		var t := float(i) / float(n)
		# raised-sine envelope: 0 at both ends, so the note never clicks.
		var env := sin(PI * t)
		var s := sin(phase) + buzz * sin(2.0 * phase)
		out[i] = amp * env * s
		phase += TAU * lerpf(f0, f1, t) / float(RATE)
	return out


static func _concat(parts: Array) -> PackedFloat32Array:
	var total := 0
	for p in parts:
		total += (p as PackedFloat32Array).size()
	var out := PackedFloat32Array()
	out.resize(total)
	var o := 0
	for p in parts:
		for v in (p as PackedFloat32Array):
			out[o] = v
			o += 1
	return out


## Pack a float buffer (-1..1) as little-endian 16-bit PCM into a mono WAV stream.
static func _wav(samples: PackedFloat32Array) -> AudioStreamWAV:
	var data := PackedByteArray()
	data.resize(samples.size() * 2)
	for i in range(samples.size()):
		data.encode_s16(i * 2, int(round(clampf(samples[i], -1.0, 1.0) * 32767.0)))
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = RATE
	wav.stereo = false
	wav.loop_mode = AudioStreamWAV.LOOP_DISABLED
	wav.data = data
	return wav
