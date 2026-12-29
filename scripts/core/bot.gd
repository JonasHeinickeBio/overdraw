class_name Bot
extends RefCounted
## Push-your-luck AI for Overdraw. Pure logic — decides hit/stay and
## action targets from the public GameState, so it is fully testable.
##
## Decision model (expected value):
##   p  = bust probability of the next draw (duplicates left in deck / deck size)
##   g  = expected gain of a safe draw (mean value of numbers not yet held)
##   s  = round score at stake
##   EV = (1 - p) * g - p * s
## Hit when EV > threshold(profile). Additionally never risk a won game:
## if banking now would reach TARGET_SCORE and p is non-trivial, stay.

enum Profile { RECKLESS, BALANCED, CAUTIOUS }

const THRESHOLDS := {
	Profile.RECKLESS: -2.0,
	Profile.BALANCED: 0.0,
	Profile.CAUTIOUS: 3.0,
}
const PROTECT_BUST_P := 0.10  ## stay threshold when banking wins the game


var profile: Profile = Profile.BALANCED


static func from_profile(p: Profile) -> Bot:
	var b := Bot.new()
	b.profile = p
	return b


## Returns true if the bot wants to hit, false to stay.
func decide_hit(state: GameState, idx: int) -> bool:
	var p := state.players[idx]
	var bp := state.bust_probability(idx)
	var stake := state.projected_score(idx)

	# Protect a won game.
	if p.total_score + stake >= GameState.TARGET_SCORE and bp > PROTECT_BUST_P:
		return false

	var g := _expected_gain(state, idx)
	if g <= 0.0:
		return false  # every number held: any draw busts
	var ev := (1.0 - bp) * g - bp * stake
	return ev > THRESHOLDS[profile]


## Chooses a Squall/Anchor target: the active opponent with the highest
## projected round score. Returns -1 if no valid target exists.
static func choose_action_target(state: GameState, actor: int) -> int:
	var best := -1
	var best_score := -1
	for i in range(state.players.size()):
		if i == actor:
			continue
		var p := state.players[i]
		if not p.active or p.banked or p.busted:
			continue
		var s := state.projected_score(i)
		if s > best_score:
			best_score = s
			best = i
	return best


## Average value of number cards the player could still safely draw.
static func _expected_gain(state: GameState, idx: int) -> float:
	var counts := state.deck.remaining_number_counts()
	var held := state.players[idx].unique_numbers()
	var sum := 0
	var n := 0
	for value in counts:
		if held.has(value):
			continue
		sum += value * counts[value]
		n += counts[value]
	if n == 0:
		return 0.0
	return float(sum) / float(n)