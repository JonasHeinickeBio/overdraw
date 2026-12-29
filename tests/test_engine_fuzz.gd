extends GutTest
## Property/fuzz tests for the pure rules engine — bot-driven games played to
## completion over a fixed seed corpus, with the invariants checked after every
## single engine call.
## Covers res://scripts/core/game_state.gd driven by res://scripts/core/bot.gd
## (and deck.gd / player.gd / card.gd through it).
##
## Why this file exists
##   test_game_state.gd pins the engine with stacked decks and hand-built rows.
##   That finds known-rule bugs but never finds the sequences nobody thought of.
##   Here the seats are driven by the real Bot, so the corpus wanders into long
##   turns, chains of Squall draws, actions drawn while an action is pending,
##   parachute saves followed by a second parachute, and games that run 5-12
##   rounds.  Every assertion below is a property that must hold on every game
##   in the corpus, not an expected value for one scripted game.
##
## Corpus and runtime
##   MAIN_GAMES small-table games (2-4 seats, seat count cycles) plus
##   BIG_SEAT_GAMES games at each of 6 and 8 seats; the profile rotation is
##   offset by the game index, so every profile sits at every seat over the
##   corpus.  Seeds are fixed and non-zero (seed 0 is "take the clock" in
##   start_game), and every failure message leads with its seed, so a failure is
##   reproducible from the CI log alone.  Measured with this corpus: 186 games,
##   ~1 550 rounds, ~13 500 hits and ~3 200 stays, every game inside 5-12 rounds
##   and the busiest one reaching 255 engine calls against the step guard.  The
##   file costs 4-5 s of GUT time here when the box is quiet and 8-10 s with the
##   CPU loaded by other workers, against a 15 s budget.  Corpus size
##   is the tradeoff: Overdraw, the property with the fewest samples, fires only
##   ~10 times per run, so halving MAIN_GAMES would risk a corpus that silently
##   stops testing it.  The expensive deck-wide scan therefore runs at round
##   boundaries and the cheap per-draw checks run on every step.
##
## Engine gaps this harness bumped into
##   1. FIXED (PR 20, discard tracking): there was no discard pile, so five doors
##      swallowed cards (an opening Anchor/Squall, a Parachute's duplicate, the
##      busting card, a busted row, and an action a Squall target turned up) and
##      exact conservation was unobservable.  GameState.retired now closes every
##      door and test_every_card_is_accounted_for_after_every_engine_call
##      asserts it.
##   2. FIXED (same PR): that last door was a rules inconsistency as well as an
##      accounting one — README says drawing Anchor or Squall "pauses the turn
##      until you choose a target", but a target forced to draw one by a Squall
##      never got that pause.  It still does not (the pending slot is single-seat
##      and the target is not on turn, so turn order stays sacred), but now the
##      card is retired and logged instead of vanishing, and the Squall result
##      entry carries discarded_action = true.
##   3. hit() reports added=true for a Parachute although round_cards does not
##      grow (the card is held in its own flag, and is retired when drawn).
##      Legal, but a frontend printing "you added X" against the row length would
##      be surprised; the draw-result test here treats held-parachute as added.
##      Deferred: cli.gd/ui prints depend on the current shape.
##   4. The exhausted-deck path is unreachable under bot play: 0 draws from an
##      empty deck in ~1 550 rounds, because Bot._expected_gain returns 0 on an
##      empty deck and every profile then stays.  The card = null branch stays
##      covered only by the stacked-deck tests in test_game_state.gd.
##
## Deck conservation: what is asserted
##     * deck.size() stays within 0..94 and never grows inside a round;
##     * after EVERY engine call, deck + rows + retired == 94 exactly, so a card
##       that leaves the deck and reaches neither a row nor the pile is caught at
##       the step that lost it (GameState.retired, added for this);
##     * at every round boundary, each card kind/value is present in exactly its
##       real supply across rows + retired + deck (number N in N copies, 0 once,
##       3 actions of each kind, 2x+2, 1x+6, 1x+10, 2x double) — the equality is
##       only possible because of the retired pile; the old bound was "≤ supply";
##     * no seat row ever holds a duplicate number, which is the same fact the
##       bust rule exists to enforce.
##
## Parachute: the naive invariant is wrong
##   "parachute_held never goes true again after a save in the same round" would
##   be false in a legal game: the deck holds three Parachutes, and the corpus
##   does see a seat re-hold after a save (6 times).  The real rule — a held
##   parachute cannot be spent twice — is asserted as a per-draw transition model
##   instead: every draw's expected held flag is computed from the card and the
##   reported flags and compared to the engine's, a spend is rejected when no
##   parachute was held, and cumulative spends never exceed cumulative grants
##   (opening parachute included).
##
## How this file was shown not to be vacuous
##   Every property test here reads a tag list, so a broken matcher could make it
##   pass without testing anything.  The harness was therefore mutation-checked:
##   seven deliberate engine breakages were run against it outside the repo and
##   each one was caught, by the tag you would expect — parachute not spent →
##   [para]; draw() not consuming the card → [deck]; bust() not clearing the row
##   → [loss]; a busted seat scored → [loss] + [score]; Overdraw firing at six
##   uniques → [overdraw]; the winner forced to seat 0 → [win]; a deck that grows
##   mid-round → [deck] + [supply].  The unmutated engine passes with zero
##   problems, and the failure paths were exercised with hand-broken state so
##   every message formats.
##   Seven more were run once the retired pile existed, all DETECTED: an opening
##   Anchor/Squall, an opening Parachute, a drawn action awaiting its target, the
##   busting duplicate and the busted row — each not retired → [cards] + [supply];
##   a Parachute retired twice (the failure mode of retiring it at the wrong door,
##   when spent rather than when drawn) → [cards] + [supply]; and a forced-draw
##   action that stops reporting discarded_action → [draw].

const TOTAL_CARDS := 94
const SEED_BASE := 1000          # fixed, non-zero, never derived from the clock
const SEED_STRIDE := 7
const MAIN_GAMES := 170          # 2-4 seat games, seat count cycles 2,3,4
const BIG_SEAT_GAMES := 8        # per seat count at 6 and at 8 seats
const ROUND_GUARD := 500         # rounds before a game is called stuck (a real
                                   # corpus game ends in 5-12)
const STEP_GUARD := 4000         # engine calls per game, same purpose
const PROFILES := [Bot.Profile.RECKLESS, Bot.Profile.BALANCED, Bot.Profile.CAUTIOUS]
const BONUS_SUPPLY := {2: 2, 6: 1, 10: 1}

var _games: Array = []
var _stats := {}
var _ctx := "seed ?"          # leads every problem message so it stands alone
var _counting := true          # false while replaying: keeps the counters pure


func before_all() -> void:
	## The corpus is played once for the whole file: every test then asserts on
	## the recorded games, so the runtime is one corpus rather than one per test.
	for i in range(MAIN_GAMES):
		_games.append(_run_game(SEED_BASE + i * SEED_STRIDE, 2 + (i % 3), i % 3))
	for j in range(BIG_SEAT_GAMES):
		_games.append(_run_game(SEED_BASE + 90000 + j * 11, 6, j % 3))
		_games.append(_run_game(SEED_BASE + 95000 + j * 11, 8, j % 3))


# ---------------------------------------------------------------- properties

func test_every_game_terminates_in_game_over() -> void:
	_assert_no_tag("[term]")
	for g in _games:
		var why := _describe(g)
		assert_true(bool(g["terminated"]), "%s reached GAME_OVER" % why)
		assert_lte(int(g["rounds"]), ROUND_GUARD,
			"%s ended inside the round guard (%d rounds)" % [why, int(g["rounds"])])
		assert_lte(int(g["steps"]), STEP_GUARD,
			"%s ended inside the step guard (%d engine calls)" % [why, int(g["steps"])])
		var w := int(g["winner"])
		assert_gte(w, 0, "%s names a winner seat" % why)
		assert_lt(w, int(g["seats"]), "%s winner seat %d is on the table" % [why, w])
		assert_eq((g["totals"] as String).split(",").size(), int(g["seats"]),
			"%s scored every seat" % why)


func test_total_score_never_decreases_and_never_goes_negative() -> void:
	_assert_no_tag("[score]")


func test_banked_round_scores_are_never_negative() -> void:
	_assert_no_tag("[bank]")


func test_bust_losers_gain_nothing_and_lose_their_row() -> void:
	_assert_no_tag("[loss]")


func test_winner_crossed_the_target_and_is_the_highest_score() -> void:
	_assert_no_tag("[win]")


func test_deck_stays_within_bounds_and_is_never_drawn_past_empty() -> void:
	_assert_no_tag("[deck]")


func test_every_card_is_accounted_for_after_every_engine_call() -> void:
	## deck + rows + retired == 94, checked after every single engine call.
	## This is the door the retired pile exists to close: before it, a card could
	## leave the deck and be unobservable (see this file's header).
	_assert_no_tag("[cards]")


func test_per_kind_card_supply_is_exact() -> void:
	_assert_no_tag("[supply]")


func test_overdraw_flag_needs_seven_unique_numbers() -> void:
	_assert_no_tag("[overdraw]")


func test_a_held_parachute_cannot_be_double_spent() -> void:
	_assert_no_tag("[para]")


func test_seat_flags_phase_and_current_seat_stay_consistent() -> void:
	_assert_no_tag("[flag]")


func test_draw_results_describe_what_happened() -> void:
	_assert_no_tag("[draw]")


# ---------------------------------------------------------------- corpus coverage
## A fuzz file that never hits the interesting branches proves nothing, so the
## minimums below pin the corpus itself.  They are derived from the fixed seeds,
## so they are deterministic, and each is set far below what the corpus actually
## produces so normal edits do not make them flaky.

func test_corpus_actually_busts_seats() -> void:
	assert_gte(_count("busts"), 50, "the corpus must exercise duplicate-number busts")
	assert_gte(_count("round_losers"), 50, "and score them as round losers")


func test_corpus_actually_reaches_overdraw() -> void:
	assert_gte(_count("overdraws"), 3, "Overdraw is the rarest property in the"
		+ " corpus (~10 per run), so the run must still see several of them")


func test_corpus_actually_plays_both_action_cards() -> void:
	assert_gte(_count("anchor_played"), 5, "Anchor gets played on an opponent")
	assert_gte(_count("squall_played"), 5, "Squall gets played on an opponent")
	assert_gte(_count("squall_forced_draws"), 20, "Squall forces draws")
	assert_gte(_count("action_discarded"), 1,
		"a pending action with no legal target is dropped")
	assert_gte(_count("squall_forced_action_draw"), 1,
		"a Squall target also turns up action cards")
	# Engine gap 2 used to mean this branch destroyed the card in silence; the
	# corpus must still reach it, or the discard-with-log path is untested.
	assert_gte(_count("squall_action_discarded"), 1,
		"and every one of them is retired with a log line (~56 per run)")


func test_corpus_actually_spends_parachutes() -> void:
	assert_gte(_count("parachute_saves"), 5, "a held Parachute eats a duplicate")
	assert_gte(_count("rehold_after_save_same_round"), 1,
		"and a seat re-holds one later in the same round, so the strict "
		+ "\"never true again after a save\" rule would be wrong")
	assert_gte(_count("parachute_wasted_grant"), 1,
		"including a Parachute drawn while one is already held")


func test_corpus_discards_opening_actions_and_deals_opening_parachutes() -> void:
	assert_gte(_count("opening_action_discarded"), 5,
		"an opening Anchor/Squall is thrown away by the deal")
	assert_gte(_count("opening_parachute_held"), 5,
		"an opening Parachute is kept")


func test_corpus_spans_real_games_not_single_round_walkovers() -> void:
	assert_eq(_count("games"), _games.size(), "every corpus game is counted once")
	assert_gte(_count("rounds"), _games.size() * 4, "games last several rounds")
	for g in _games:
		assert_gte(int(g["rounds"]), 2, "%s needed more than one round to reach 200"
				% _describe(g))
	# More than one seat ever wins: the profiles and the dealer rotation both bite.
	assert_gte(_count("wins_seat_0"), 5, "seat 0 wins sometimes")
	assert_gte(_count("wins_seat_1"), 5, "and so does seat 1")
	assert_gte(_stats.keys().size(), 15, "the counters above cover the whole rule set")


func test_same_seed_replays_the_same_game() -> void:
	## The corpus driver has no randomness of its own, so a fixed seed plus a
	## fixed seat/profile layout must reproduce the whole game trace.
	for i in range(8):
		var seed_val := SEED_BASE + 40000 + i * 13
		var seats := 2 + (i % 3)
		var a := _run_game(seed_val, seats, i % 3, true)
		var b := _run_game(seed_val, seats, i % 3, true)
		assert_eq(str(b["trace"]), str(a["trace"]),
			"seed %d (%d seats) replays identically; first divergence at %s"
			% [seed_val, seats, _first_divergence(a, b)])
		assert_eq(int(a["rounds"]), int(b["rounds"]), "seed %d round count" % seed_val)


# ---------------------------------------------------------------- the corpus runner

func _run_game(seed_val: int, seats: int, offset: int, want_trace := false) -> Dictionary:
	var problems: Array[String] = []
	var rec := {"seed": seed_val, "seats": seats, "offset": offset, "problems": [],
		"rounds": 0, "terminated": false, "trace": []}
	var names: Array[String] = []
	for i in range(seats):
		names.append("P%d" % (i + 1))
	var bots: Array[Bot] = []
	for i in range(seats):
		bots.append(Bot.from_profile(PROFILES[(i + offset) % 3]))
	var s := GameState.new()
	s.start_game(names, seed_val)
	_ctx = "seed %d (%d seats)" % [seed_val, seats]
	# Replays (want_trace) exist only to prove determinism: they must not inflate
	# the corpus counters the coverage tests assert on.
	_counting = not want_trace
	_track("games")
	_track("seats_%d" % seats)

	var grants := _zero_ints(seats)     # parachutes this seat picked up this round
	var spends := _zero_ints(seats)     # parachutes this seat paid out this round
	var saved := _zero_bools(seats)     # seat has already been saved this round
	var bank_score := _zero_ints(seats)  # score the seat locked in when it left
	var totals_before := _zero_ints(seats)
	var last_total := _zero_ints(seats)
	var last_deck := TOTAL_CARDS
	_reset_round(s, seats, grants, spends, saved, bank_score, totals_before, last_total)

	var steps := 0
	while s.phase != GameState.Phase.GAME_OVER:
		steps += 1
		if steps > STEP_GUARD:
			_add(problems, "term", "step budget %d exhausted at round %d"
					% [STEP_GUARD, s.round_number])
			return _finish(rec, problems, s, steps)
		if s.round_number > ROUND_GUARD:
			_add(problems, "term", "still playing after %d rounds" % ROUND_GUARD)
			return _finish(rec, problems, s, steps)
		match s.phase:
			GameState.Phase.TURN:
				var idx := s.current
				var held_before: bool = s.players[idx].parachute_held
				if bots[idx].decide_hit(s, idx):
					var r: Dictionary = s.hit()
					var expect := _check_draw(s, idx, r, held_before, problems,
							grants, spends, saved, true)
					_check_held(s, idx, expect, problems)
					_track("hits")
				else:
					bank_score[idx] = s.projected_score(idx)
					s.stay()
					_track("stays")
			GameState.Phase.ACTION_PENDING:
				var actor := s.current
				var t := Bot.choose_action_target(s, actor)
				var kind := s.pending_action.kind
				if t >= 0:
					var pre_bank := s.players[t].round_score()
					# All three of these have to be read before the call:
					# use_action_on resolves every forced Squall draw at once, so
					# the pre-state is gone by the time it returns.
					var pre_held: bool = s.players[t].parachute_held
					var pre_deck := s.deck.size()
					var res: Dictionary = s.use_action_on(t)
					var entries: Array = res["results"]
					if kind == Card.Kind.SQUALL:
						_track("squall_played")
						_track("squall_forced_draws", entries.size())
						_check_squall_result(t, res, entries, pre_deck, problems)
						var chain := pre_held
						var busted_at := -1
						for ei in range(entries.size()):
							var entry: Dictionary = entries[ei]
							chain = _check_draw(s, t, entry, chain, problems,
									grants, spends, saved, ei == entries.size() - 1)
							var forced: Card = entry["card"]
							var flipped := forced != null and (forced.kind == Card.Kind.ANCHOR
									or forced.kind == Card.Kind.SQUALL)
							var reported := bool(entry.get("discarded_action", false))
							if flipped != reported:
								var fname := "?" if forced == null else forced.display_name()
								_add(problems, "draw", "seat %d: forced %s discarded=%s, engine said %s"
										% [t, fname, flipped, reported])
							if flipped:
								_track("squall_forced_action_draw")
								# Engine gap 2 is closed: the card is retired and
								# reported, the target never holds it as pending.
								_track("squall_action_discarded")
								if not s.retired.has(forced):
									_add(problems, "cards", "seat %d: discarded %s is not in retired"
											% [t, forced.display_name()])
							if bool(entry["busted"]) and busted_at < 0:
								busted_at = ei
						# Three draws, and fewer only because the bust or an empty
						# deck stopped it: an early stop with the target still in
						# play and cards to draw is a Squall that misfires.
						var want: int = min(3, pre_deck)
						if busted_at >= 0:
							want = min(want, busted_at + 1)
						if entries.size() != want:
							var why := "Squall forced %d draws, expected %d (deck had %d, first bust at %d)"
							_add(problems, "draw", why % [entries.size(), want,
									pre_deck, busted_at])
						_check_held(s, t, chain, problems)
					else:
						_track("anchor_played")
						bank_score[t] = pre_bank
						if s.players[t].round_score() != pre_bank:
							var after := s.players[t].round_score()
							_add(problems, "bank", "anchoring seat %d moved its row from %d to %d"
									% [t, pre_bank, after])
						if not s.players[t].banked or s.players[t].active:
							_add(problems, "flag", "anchored seat %d is not banked-and-out" % t)
				else:
					_track("action_discarded")
					var dropped: Card = s.pending_action
					s.discard_action()
					# A dropped action is not merely un-pending: the card is in
					# the pile that keeps the deck conserved.
					if not s.retired.has(dropped):
						_add(problems, "cards",
								"seat %d dropped %s, which is not in retired"
								% [actor, dropped.display_name()])
			GameState.Phase.ROUND_END:
				_check_round_end(s, bank_score, totals_before, last_total, problems)
				# Snapshot BEFORE next_round(), so a reset that clobbered a banked
				# total cannot hide behind a snapshot taken after it.
				for i in range(seats):
					last_total[i] = s.players[i].total_score
				s.next_round()
				_track("rounds")
				for i in range(seats):
					if s.players[i].total_score != last_total[i]:
						var moved := "next_round moved seat %d's banked total from %d to %d"
						_add(problems, "score", moved % [i, last_total[i],
								s.players[i].total_score])
				# Fresh deck, fresh rows; totals only ever move on this boundary.
				_reset_round(s, seats, grants, spends, saved, bank_score,
						totals_before, last_total)
				last_deck = TOTAL_CARDS
			GameState.Phase.WAITING:
				_add(problems, "term", "round %d is stuck in WAITING" % s.round_number)
				return _finish(rec, problems, s, steps)
		_check_step(s, last_total, last_deck, problems)
		if want_trace:
			(rec["trace"] as Array).append(_trace_line(s))
		if s.phase != GameState.Phase.GAME_OVER and s.phase != GameState.Phase.ROUND_END:
			last_deck = s.deck.size()
			for i in range(seats):
				last_total[i] = s.players[i].total_score
	if s.phase != GameState.Phase.GAME_OVER:
		_add(problems, "term", "loop left the machine in phase %d" % s.phase)
		return _finish(rec, problems, s, steps)
	_check_round_end(s, bank_score, totals_before, last_total, problems)
	_track("rounds")
	_track("wins_seat_%d" % s.winner)
	_track("winner_profile_%d" % ((s.winner + offset) % 3))
	return _finish(rec, problems, s, steps, true)


func _finish(rec: Dictionary, problems: Array[String], s: GameState, steps: int,
		terminated := false) -> Dictionary:
	rec["problems"] = problems
	rec["terminated"] = terminated
	rec["rounds"] = s.round_number
	rec["steps"] = steps
	rec["winner"] = s.winner
	rec["totals"] = _totals(s)
	return rec


func _totals(s: GameState) -> String:
	var out: Array[String] = []
	for p in s.players:
		out.append(str(p.total_score))
	return ",".join(out)


func _trace_line(s: GameState) -> String:
	## Everything public state exposes at this step: phase, current seat, deck
	## size and pending action, then per seat its total, what it lost, its row
	## card by card (kind*100+value) and its round flags.  A coarser trace would
	## let two different deals compare equal: {1,6} and {2,5} bank the same.
	var parts: Array[String] = [str(s.phase), str(s.current), str(s.deck.size()),
			str(_key(s.pending_action) if s.pending_action != null else -1)]
	for p in s.players:
		var ids := ""
		for c in p.round_cards:
			ids += ";%d" % _key(c)
		var flags := ""
		if p.parachute_held:
			flags += "p"
		if p.overdraw:
			flags += "o"
		if p.banked:
			flags += "k"
		if p.busted:
			flags += "b"
		if p.active:
			flags += "a"
		parts.append("%d/%d/%s/%s" % [p.total_score, p.lost, ids, flags])
	return "|".join(parts)


## Opening deal + fresh-deck bookkeeping.  A held Parachute straight after the
## deal is one grant for the seat; an empty row there means the opening card was
## an Anchor or Squall, which the engine throws away.
func _reset_round(s: GameState, seats: int, grants: Array[int], spends: Array[int],
		saved: Array[bool], bank_score: Array[int], totals_before: Array[int],
		last_total: Array[int]) -> void:
	for i in range(seats):
		grants[i] = 0
		spends[i] = 0
		saved[i] = false
		bank_score[i] = 0
		var p: PlayerState = s.players[i]
		totals_before[i] = p.total_score
		last_total[i] = p.total_score
		if p.parachute_held:
			grants[i] = 1
			_track("opening_parachute_held")
		elif p.round_cards.size() == 0:
			_track("opening_action_discarded")


## Verifies one resolved draw against the engine's own result dict and returns
## the parachute_held value the seat must have afterwards.  `final` is false for
## forced Squall draws that are not the last one, where the row is expected to
## change again before the state can be observed.
func _check_draw(s: GameState, idx: int, r: Dictionary, held: bool,
		problems: Array[String], grants: Array[int], spends: Array[int],
		saved: Array[bool], final: bool) -> bool:
	var p: PlayerState = s.players[idx]
	var c: Card = r["card"]
	if c == null:
		# The documented exhausted-deck result: nothing happened at all.
		if r["added"] or r["busted"] or r["survived_parachute"] or r["overdraw"]:
			_add(problems, "draw", "seat %d: an exhausted draw reported an effect" % idx)
		return held
	var action_card := c.kind == Card.Kind.ANCHOR or c.kind == Card.Kind.SQUALL
	var expect := held
	if r["busted"]:
		expect = false  # bust() drops the parachute too
	elif r["survived_parachute"]:
		if not held:
			_add(problems, "para", "seat %d spent a parachute it was not holding" % idx)
		expect = false
	elif c.kind == Card.Kind.PARACHUTE:
		if held:
			_track("parachute_wasted_grant")
		expect = true
	if c.kind == Card.Kind.PARACHUTE:
		grants[idx] += 1
		if saved[idx]:
			_track("rehold_after_save_same_round")
	if r["survived_parachute"]:
		spends[idx] += 1
		saved[idx] = true
		_track("parachute_saves")
	if spends[idx] > grants[idx]:
		_add(problems, "para", "seat %d spent %d parachutes on %d grants"
				% [idx, spends[idx], grants[idx]])
	# result-dict coherence
	if r["added"] and r["busted"]:
		_add(problems, "draw", "seat %d drew %s: added and busted at once"
				% [idx, c.display_name()])
	if r["survived_parachute"] and r["added"]:
		_add(problems, "draw", "seat %d: a parachute save is not an added card" % idx)
	if r["overdraw"] and not r["added"]:
		_add(problems, "draw", "seat %d: overdraw without adding a number" % idx)
	if action_card and (r["added"] or r["busted"]):
		_add(problems, "draw", "seat %d: %s reported added/busted"
				% [idx, c.display_name()])
	if not r["added"] and not r["busted"] and not r["survived_parachute"] \
			and not action_card:
		_add(problems, "draw", "seat %d drew %s with no effect at all"
				% [idx, c.display_name()])
	if r["busted"]:
		_track("busts")
		if p.lost <= 0:
			_add(problems, "loss", "seat %d busted having lost %d" % [idx, p.lost])
		if p.round_cards.size() != 0:
			_add(problems, "loss", "seat %d bust left %d cards on the row"
					% [idx, p.round_cards.size()])
		if not p.busted or p.active or p.banked or p.overdraw or p.parachute_held:
			_add(problems, "flag", "seat %d bust did not take it out of the round" % idx)
		if final and s.phase == GameState.Phase.TURN and s.current == idx:
			_add(problems, "flag", "seat %d still holds the turn after busting" % idx)
	elif r["overdraw"]:
		_track("overdraws")
	elif r["added"]:
		if final and p.round_cards.size() == 0 and c.kind != Card.Kind.PARACHUTE:
			# A Parachute is "added" to the seat but held apart from the row.
			_add(problems, "draw", "seat %d: added %s with an empty row"
					% [idx, c.display_name()])
	return expect


func _check_held(s: GameState, idx: int, expect: bool, problems: Array[String]) -> void:
	if s.players[idx].parachute_held != expect:
		_add(problems, "para", "seat %d holds=%s after the draw, expected=%s"
				% [idx, s.players[idx].parachute_held, expect])


## Squall bookkeeping: the result names the target it was played on and carries
## one entry per forced draw.  An action card among those entries is consumed
## instead of becoming pending (engine gap: silently — see this file's header).
func _check_squall_result(t: int, res: Dictionary, entries: Array, pre_deck: int,
		problems: Array[String]) -> void:
	if int(res["target"]) != t:
		_add(problems, "flag", "Squall reported target %s, not %d" % [res["target"], t])
	if not (res["card"] is Card):
		_add(problems, "draw", "Squall result carries no card")
	if entries.size() > 3 or entries.size() > pre_deck:
		_add(problems, "draw", "Squall forced %d draws with %d cards left"
				% [entries.size(), pre_deck])
	for e in entries:
		if not (e is Dictionary):
			_add(problems, "draw", "Squall result entry is not a Dictionary")
		elif not (e as Dictionary).has("discarded_action"):
			# Every entry carries the flag, so a frontend can print the whole
			# list without a has() check.
			_add(problems, "draw", "Squall result entry has no discarded_action")


# ---------------------------------------------------------------- per-step / per-round checks

func _check_step(s: GameState, last_total: Array[int], last_deck: int,
		problems: Array[String]) -> void:
	var dsz := s.deck.size()
	if dsz < 0 or dsz > TOTAL_CARDS:
		_add(problems, "deck", "deck size %d is outside 0..%d" % [dsz, TOTAL_CARDS])
	if dsz > last_deck:
		_add(problems, "deck", "deck grew from %d to %d inside the round"
				% [last_deck, dsz])
	# Exact deck conservation.  The three terms are summed here rather than read
	# from an engine helper, so a broken helper cannot hide a leak: a card is
	# missing if the total is short and duplicated if it is long.
	var rows := 0
	for p in s.players:
		rows += p.round_cards.size()
	var accounted := dsz + rows + s.retired.size()
	if accounted != TOTAL_CARDS:
		var why := "conservation: deck %d + rows %d + retired %d = %d, not %d"
		_add(problems, "cards", why % [dsz, rows, s.retired.size(), accounted,
				TOTAL_CARDS])
	if (s.pending_action != null) != (s.phase == GameState.Phase.ACTION_PENDING):
		_add(problems, "flag", "pending=%s but phase=%d"
				% [s.pending_action != null, s.phase])
	if s.log.size() > GameState.LOG_LIMIT:
		_add(problems, "flag", "log grew past LOG_LIMIT to %d" % s.log.size())
	if s.winner != -1 and s.phase != GameState.Phase.GAME_OVER:
		_add(problems, "win", "winner is set to %d outside GAME_OVER" % s.winner)
	if s.round_number < 1:
		_add(problems, "term", "round number is %d" % s.round_number)
	if s.current < 0 or s.current >= s.players.size():
		_add(problems, "flag", "current index %d is out of range" % s.current)
	elif s.phase == GameState.Phase.TURN and not s.is_player_in_turn(s.players[s.current]):
		_add(problems, "flag", "TURN phase parked on seat %d, which cannot act"
				% s.current)
	for i in range(s.players.size()):
		var p: PlayerState = s.players[i]
		if p.total_score < 0:
			_add(problems, "score", "seat %d total_score is %d" % [i, p.total_score])
		if (s.phase == GameState.Phase.TURN or s.phase == GameState.Phase.ACTION_PENDING) \
				and p.total_score != last_total[i]:
			_add(problems, "score", "seat %d total moved from %d to %d mid-round"
					% [i, last_total[i], p.total_score])
		if p.banked and p.active:
			_add(problems, "flag", "seat %d banked but still active" % i)
		if p.busted and (p.banked or p.active):
			_add(problems, "flag", "seat %d busted but banked or active" % i)
		if p.busted and p.total_score != last_total[i]:
			_add(problems, "loss", "seat %d was scored after busting" % i)
		# Row scan: one pass, no allocation, checks duplicates, the Overdraw
		# flag against the unique-number count and the published round score.
		var mask := 0
		var uniq := 0
		var numbers := 0
		var base := 0
		var mult := 1
		for c in p.round_cards:
			match c.kind:
				Card.Kind.NUMBER:
					numbers += 1
					if c.value < 0 or c.value > Card.MAX_NUMBER:
						_add(problems, "supply", "seat %d holds an out-of-range %d"
								% [i, c.value])
						continue
					var bit := 1 << c.value
					if mask & bit == 0:
						uniq += 1
					mask |= bit
					base += c.value
				Card.Kind.BONUS:
					base += c.value
				Card.Kind.MULTIPLIER:
					mult = max(mult, c.value)
		if numbers != uniq:
			_add(problems, "supply", "seat %d row holds a duplicate number" % i)
		if p.overdraw and uniq < Card.OVERDRAW_COUNT:
			_add(problems, "overdraw", "seat %d flagged with %d unique numbers"
					% [i, uniq])
		if not p.overdraw and uniq >= Card.OVERDRAW_COUNT:
			_add(problems, "overdraw", "seat %d reached %d unique without the flag"
					% [i, uniq])
		var expect := base * mult
		if p.overdraw:
			expect += Card.OVERDRAW_BONUS
		var score := p.round_score()
		if score != expect:
			_add(problems, "score", "seat %d round_score()=%d, the row is worth %d"
					% [i, score, expect])
		if score < 0:
			_add(problems, "bank", "seat %d holds a negative row worth %d" % [i, score])


func _check_round_end(s: GameState, bank_score: Array[int], totals_before: Array[int],
		last_total: Array[int], problems: Array[String]) -> void:
	_check_supply(s, problems)
	var best := -1
	for i in range(s.players.size()):
		var p: PlayerState = s.players[i]
		var gained := p.total_score - totals_before[i]
		if p.busted:
			_track("round_losers")
			if gained != 0:
				_add(problems, "loss", "busted seat %d gained %d in the round"
						% [i, gained])
			if p.lost < 2:
				# The cheapest bust is a duplicate 2: values 0 and 1 exist once
				# each, so they can never be the second copy.
				_add(problems, "loss", "busted seat %d lost only %d" % [i, p.lost])
			if p.round_cards.size() != 0:
				_add(problems, "loss", "busted seat %d still holds cards" % i)
			if p.total_score != last_total[i]:
				_add(problems, "loss", "busted seat %d was banked anyway" % i)
		else:
			if not p.banked:
				_add(problems, "term", "round ended with seat %d still in play" % i)
			if gained != bank_score[i]:
				_add(problems, "bank", "seat %d locked in %d but its total moved %d"
						% [i, bank_score[i], gained])
			if gained < 0:
				_add(problems, "bank", "seat %d banked %d" % [i, gained])
		if gained < 0:
			_add(problems, "score", "seat %d total_score fell by %d" % [i, -gained])
		if p.total_score < 0:
			_add(problems, "score", "seat %d total_score is %d" % [i, p.total_score])
		best = max(best, p.total_score)
	if s.phase == GameState.Phase.ROUND_END:
		if s.winner != -1:
			_add(problems, "win", "ROUND_END names a winner (%d)" % s.winner)
		if best >= GameState.TARGET_SCORE:
			_add(problems, "win", "a seat reached %d and the round merely ended"
					% best)
	if s.phase == GameState.Phase.GAME_OVER:
		if s.winner < 0 or s.winner >= s.players.size():
			_add(problems, "win", "GAME_OVER winner index is %d" % s.winner)
		elif s.players[s.winner].total_score < GameState.TARGET_SCORE:
			_add(problems, "win", "the winner holds only %d"
					% s.players[s.winner].total_score)
		elif s.players[s.winner].total_score != best:
			_add(problems, "win", "the winner (%d) is not the highest total (%d)"
					% [s.players[s.winner].total_score, best])


## Full deck accounting.  Only runs at round boundaries: it walks the whole deck,
## which would dominate the runtime of a 186-game corpus if it ran per draw.
## With the retired pile this can be an EXACT equality per card kind: rows +
## retired + deck is the whole 94, so anything short or over is a lost or
## duplicated card.  A held Parachute and a pending action are deliberately not
## counted — their Cards are in `retired`, and counting the flag as well would
## double them.
func _check_supply(s: GameState, problems: Array[String]) -> void:
	var held := {}
	for p in s.players:
		for c in p.round_cards:
			var k := _key(c)
			held[k] = int(held.get(k, 0)) + 1
	for c in s.retired:
		var rk := _key(c)
		held[rk] = int(held.get(rk, 0)) + 1
	var in_deck := {}
	for c in s.deck.cards():
		var dk := _key(c)
		in_deck[dk] = int(in_deck.get(dk, 0)) + 1
	var every := {}
	for k in held.keys():
		every[k] = true
	for k in in_deck.keys():
		every[k] = true
	# The union, so an over-printed card nobody has drawn is caught too: a deck
	# holding two copies of number 0 is a supply break even while both sit hidden.
	for k in every.keys():
		var sup := _supply(int(k) / 100, int(k) % 100)
		var out := int(held.get(k, 0))
		var total := out + int(in_deck.get(k, 0))
		if total != sup:
			var where := "kind %d value %d" % [int(k) / 100, int(k) % 100]
			_add(problems, "supply", "%s: %d held + %d in deck != %d copies"
					% [where, out, int(in_deck.get(k, 0)), sup])


# ---------------------------------------------------------------- small helpers

func _supply(kind: int, value: int) -> int:
	match kind:
		Card.Kind.NUMBER:
			return 1 if value == 0 else value
		Card.Kind.BONUS:
			return int(BONUS_SUPPLY.get(value, 0))
		Card.Kind.MULTIPLIER:
			return 2
		Card.Kind.ANCHOR, Card.Kind.SQUALL, Card.Kind.PARACHUTE:
			return 3
	return 0


func _key(c: Card) -> int:
	return int(c.kind) * 100 + c.value


func _zero_ints(n: int) -> Array[int]:
	var out: Array[int] = []
	for _i in range(n):
		out.append(0)
	return out


func _zero_bools(n: int) -> Array[bool]:
	var out: Array[bool] = []
	for _i in range(n):
		out.append(false)
	return out


func _track(key: String, by := 1) -> void:
	if not _counting:
		return  # determinism replays do not belong in the corpus counters
	_stats[key] = int(_stats.get(key, 0)) + by


func _count(key: String) -> int:
	return int(_stats.get(key, 0))


func _add(problems: Array[String], tag: String, detail: String) -> void:
	# The seed leads every message, so a failing line is reproducible by itself.
	problems.append("[%s] %s :: %s" % [tag, _ctx, detail])


func _describe(g: Dictionary) -> String:
	return "seed %d (%d seats, profile offset %d)" % [g["seed"], g["seats"], g["offset"]]


## Problems carry their tag in brackets, so every failure path lands in exactly
## one property test and the seed travels with it.
func _tagged(g: Dictionary, tag: String) -> Array[String]:
	var out: Array[String] = []
	for p in g["problems"]:
		if str(p).begins_with(tag):
			out.append(str(p))
	return out


## `tag` is written with its brackets, e.g. "[para]".
func _assert_no_tag(tag: String) -> void:
	for g in _games:
		var hits := _tagged(g, tag)
		assert_true(hits.is_empty(), "%s violated %s: %s"
				% [_describe(g), tag, " | ".join(hits.slice(0, 3))])


func _first_divergence(a: Dictionary, b: Dictionary) -> String:
	var ta: Array = a["trace"]
	var tb: Array = b["trace"]
	for i in range(min(ta.size(), tb.size())):
		if str(ta[i]) != str(tb[i]):
			return "step %d: %s vs %s" % [i, ta[i], tb[i]]
	return "length %d vs %d" % [ta.size(), tb.size()]
