# Overdraw — Complete Rules Reference

The canonical rulebook for Overdraw, transcribed from the shipped rules engine.
Citations are `file:line` in `scripts/core/` (`card.gd`, `deck.gd`, `player.gd`,
`game_state.gd`, `bot.gd`), plus `scripts/cli/cli_session.gd` and
`scripts/ui/main.gd` where a limit lives in a frontend. Verified against `main` at
`32103b1` (engine `game_state.gd` still the post-PR-#22 `retired`-pile engine; the
`cli_session.gd` cites below `_cmd_action` were re-derived after PR #37 unified the
Squall transcript render for bot turns, and the toolchain is now Godot 4.8 / GUT
9.7.1 per PR #38, which changes no rule). The CLI citations were re-derived a second
time when the command engine moved out of `cli.gd` into `CliSession`
(`scripts/cli/cli_session.gd`), which is where the headless CLI's rules live now:
both front ends print the same `cli_session.gd` output, so a line range there is
what a citation means. Where this document and the short README summary differ in
wording, this document and the code are authoritative.

Every `file:line` below is a claim about what the code at those lines says, and
`tools/citecheck.py` — the last stage of `tools/check.sh` — checks each one
against the file by content. A change that moves lines in a cited file has to
re-derive the citations that point at them, in the same PR.

**One ruleset.** There are no variants, modules, or house rules: the engine
implements exactly the rules below and nothing else.

---

## 1. Overview

Overdraw is a push-your-luck card game played in rounds. In a round every seat
collects face-up cards and decides, on each turn, whether to take one more card
(**HIT**) or lock in what they hold (**STAY**). Numbers score their face value,
but drawing a number you already hold is a **BUST** that costs you everything
gathered in that round. Bank early and you are safe; bank late and you are
rich. Each round uses a freshly shuffled copy of the same 94-card deck, and
banked points carry across rounds.

### 1.1 Player count

| Constraint | Value | Source |
|---|---|---|
| Minimum seats | 2 | `game_state.gd:54` (`assert(player_names.size() >= 2)`) |
| Maximum seats | 8 (enforced by the frontends, not the engine) | CLI `new`: humans 1–7, humans+bots 2–8, `cli_session.gd:269-271`; UI seat spinner 2–8, default 3, `main.gd:133` |
| Teams | None — every seat plays for itself | `player.gd` holds one `total_score` per seat |

Every rule below is seat-count agnostic; only the dealer rotation (`§3.2`) and
the number of opening cards (`§3.3`) depend on the seat count.

### 1.2 Win condition

**First seat to 200 total points.** The target is `GameState.TARGET_SCORE = 200`
(`game_state.gd:23`) and it is checked **once per round, at round end** — never
mid-round (`game_state.gd:284-304`). A seat that passes 200 during a round does
not stop play: every non-busted seat still banks its round score, and only then
is the winner decided (`end_round()` scores all seats first, then looks for a
champion).

**Exact tiebreak.** Among seats that finish the round at 200 or more, the winner
is the one with the **highest total**, scanning seats in seat order with a strict
`>` comparison (`game_state.gd:295-300`):

```gdscript
for i in range(players.size()):
	if players[i].total_score >= TARGET_SCORE and players[i].total_score > best:
		best = players[i].total_score
		champion = i
```

So crossing 200 first, or sitting in an earlier seat, does not win: being
*behind* at the start of the round and *ahead* at the end of it wins. Verified
against the engine: final totals 205 vs 240 → the 240 seat wins even though it
sits later (seat 1); 240 vs 205 → seat 0 wins. Seat order decides **only an
exact tie** — with both seats on 210, the lower seat index takes the game,
because a strictly-greater comparison never displaces the first seat seen. Once
a champion exists the phase becomes `GAME_OVER` and no further round is played
(`game_state.gd:301-304`).

---

## 2. Components: the 94-card deck

One deck of 94 cards, built in a fixed order and shuffled each round
(`deck.gd:5`, `deck.gd:11-24`, `deck.gd:23` asserts the total). There is no
discard pile to reuse: exhausted cards are gone until the next round.

**Out-of-play cards are tracked, not lost.** Every card a seat draws that does
not stay on its row lands in a per-round `retired` pile (`game_state.gd:36-48`),
cleared at the start of each `next_round()` (`game_state.gd:73`). A card enters
`retired` the moment it leaves the deck (`_retire` / `_retire_row`,
`game_state.gd:259-268`) — for an opening Anchor or Squall, an opening or drawn
Parachute (the card is held in its own flag, but the card itself is retired), an
Anchor or Squall drawn during play (the `pending_action` pointer refers to it, it
is not a second home), the duplicate a Parachute ate, and, on a bust, both the
busting card and the whole row it clears. This makes the deck **exactly
conserved** inside a round: `deck.size() + (cards on all rows) + retired.size()
== 94` at every point, an invariant the fuzz harness asserts after every single
engine call (`tests/test_engine_fuzz.gd:162-166`, summing the three terms at
`tests/test_engine_fuzz.gd:601-608`).

### 2.1 Number cards — 79 cards

Rule: value `n` (1–12) appears in exactly `n` copies; value `0` appears **once**
(`deck.gd:13-16`: `var copies := 1 if n == 0 else n`). A number card is worth
its face value (`player.gd:42-45`).

| Value | 0 | 1 | 2 | 3 | 4 | 5 | 6 | 7 | 8 | 9 | 10 | 11 | 12 | **Total** |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Copies | 1 | 1 | 2 | 3 | 4 | 5 | 6 | 7 | 8 | 9 | 10 | 11 | 12 | **79** |

`1 + (1+2+…+12) = 1 + 78 = 79`, pinned by `tests/test_deck.gd:71-77`. Two
consequences worth knowing while playing:

- **`0` and `1` can never bust you.** Each exists once, so no seat can ever hold
  a duplicate of either. Every other value 2–12 can.
- **`0` is still a number.** It is worth nothing (`round_base` adds 0) but it
  counts as one of your unique values toward Overdraw (`player.gd:29-37`).

### 2.2 Non-number cards — 15 cards

| Count | Card | Kind | Value | Effect | Source |
|---:|---|---|---|---|---|
| 2 | `+2` | BONUS | +2 | added to the round base | `deck.gd:17` |
| 1 | `+6` | BONUS | +6 | added to the round base | `deck.gd:18` |
| 1 | `+10` | BONUS | +10 | added to the round base | `deck.gd:18` |
| 2 | `×2` | MULTIPLIER | 2 | doubles the round base | `deck.gd:19`, `card.gd:35-39` |
| 3 | **Anchor** | ANCHOR | — | force another seat to bank | `deck.gd:20` |
| 3 | **Squall** | SQUALL | — | force another seat to draw 3 | `deck.gd:21` |
| 3 | **Parachute** | PARACHUTE | — | held; cancels one duplicate draw | `deck.gd:22` |

Total: 79 numbers + 4 bonuses + 2 multipliers + 9 action cards = **94**.
Counts are pinned individually by `tests/test_deck.gd:63-98`.

Display names come from `Card.display_name()` (`card.gd:68-82`): numbers print
as `10`, bonuses as `+6`, the multiplier as `x2`, actions as `Anchor`, `Squall`,
`Parachute`. All information in the engine is public — `status` prints every
seat's row, its held Parachute, and its Overdraw flag (`cli_session.gd:283-308`), and
the remaining deck composition is computable (`deck.gd:56-63`).

---

## 3. Setup and round flow

### 3.1 New game

Seats are named and the RNG is seeded once per game
(`game_state.gd:53-65`): a non-zero `seed` is used as given; `seed 0` (or
omitted) reseeds from the system clock and is **not** reproducible
(`game_state.gd:60`). Round 1 then starts immediately. `total_score` starts at 0
for every seat and is the only thing that survives a round boundary.

### 3.2 Start of a round

`next_round()` (`game_state.gd:68-83`) does, in order:

1. `round_number += 1`, phase → `TURN`, any pending action cleared.
2. Every seat `reset_round()` (`player.gd:74-81`): row emptied, `banked`,
   `busted`, `overdraw`, `parachute_held`, `lost` cleared, `active = true`.
   `total_score` is deliberately **not** touched.
3. A brand-new `Deck.build()` (fixed order) shuffled with the game's RNG
   (`deck.gd:11-33`, Fisher–Yates).
4. **Dealer seat** = `(round_number - 1) % seats` (`game_state.gd:78`) — the
   dealer rotates one seat forward per round and wraps around. For 3 seats:
   round 1 → seat 0, 2 → 1, 3 → 2, 4 → seat 0, and so on (verified for rounds
   1–7 against the engine).
5. The opening deal (`§3.3`). Dealing does not consume a turn, so **the dealer
   seat acts first** (`game_state.gd:80-83`); the headless transcript confirms
   the first bot line of every round belongs to the dealer seat.

Turn order for the rest of the round is strictly ascending seat index, wrapping,
skipping seats that are out of play (`game_state.gd:271-281`).

### 3.3 The opening deal

Exactly **one face-up card per seat**, dealt in **seat order 0…P−1** — not in
dealer order (`game_state.gd:91`: `for p in players`). No card is replaced.
How each opening card is handled (`game_state.gd:92-102`):

| Opening card | Handling |
|---|---|
| Number, `+bonus`, `×2` | stays in that seat's row, like a normal draw |
| **Parachute** | **kept** — the seat holds it (`parachute_held = true`); it is not part of the row. Log: `"<seat> holds a Parachute"` |
| **Anchor** or **Squall** | **discarded on the spot** and out of the round. No target exists before play, so the card is never offered. Log: `"<seat> discards opening Anchor"` — announced at deal time, so the discard is revealed as it happens. The seat starts the round with an **empty row** |

An empty row is legal and scores 0 (`player.gd:40-45`: sum of nothing is 0), so
a seat whose opening was discarded may still draw normally, and may STAY
immediately to bank 0. The opening deal can never run the deck out: it consumes
at most 8 of 94 cards.

### 3.4 End of a round

When no seat is left in play, `_advance_turn()` calls `end_round()`
(`game_state.gd:280-281`), which (`game_state.gd:284-304`):

- for every seat, in seat order: a busted seat logs `"<seat> loses the round
  (<n> lost)"` and gains nothing;
- every other seat adds its `round_score()` to `total_score` and logs `"<seat>
  banks <n> (total <t>)"`. These are all banked seats by construction: the round
  only ends once no seat is in play, so each one locked its score in earlier —
  with STAY or with an Anchor. (Anchoring can take a seat's very first turn of a
  round away from it; that seat still banks what its opening deal gave it);
- then the win check of `§1.2`. Otherwise the phase is `ROUND_END` and the next
  round is available (`next_round()`, or `next` in the CLI).

A round always terminates: every turn ends in a HIT or STAY, a HIT draws at most
one card, and the deck is finite.

---

## 4. On your turn: HIT or STAY

A seat is **in play** while it is `active` and neither `banked` nor `busted`
(`game_state.gd:107-108`). Only the seat marked as current may act, and only in the
`TURN` phase (`game_state.gd:116`, `game_state.gd:140`).

### 4.1 HIT

Draw **exactly one card** from the top of the deck and resolve it (`hit()`,
`game_state.gd:111-135`). Then:

| Drawn card | Effect | Turn |
|---|---|---|
| Number you do **not** hold | added to your row; if it is your 7th unique value, Overdraw fires (`§5`) | passes to the next seat in play |
| Number you **do** hold | **BUST** (`§4.3`) — unless a Parachute absorbs it (`§4.4`) | passes (you are out of the round) |
| `+bonus` / `×2` | added to your row (`game_state.gd:245-247`) | passes |
| **Parachute** | you hold it (`game_state.gd:248-251`); it does not enter the row and scores nothing | passes |
| **Anchor** / **Squall** | the card waits as a **pending action**; you choose a target or drop it (`§6.3`) | **stays with you** until resolved (`game_state.gd:125-129`) |
| *(deck already empty)* | nothing is drawn, log `"<seat> finds the deck exhausted"`, result `card = null` | passes (`game_state.gd:118-122`) |

So a HIT always ends the turn — a bust included — with the single exception of a
pending Anchor/Squall. There is no "draw until you stop": extra cards come only
from being Squalled.

### 4.2 STAY

Bank the round and sit out (`stay()`, `game_state.gd:138-145`): `banked = true`,
`active = false`, log `"<seat> stays with <n>"` where `n` is the current
`round_score()`. Your points are formally added at round end (`§3.4`), but a
banked seat is out of play, so nothing can change that number again: it cannot
bust, and it cannot be targeted by Anchor or Squall (`game_state.gd:159`).

### 4.3 Duplicate = BUST

Busting is only possible on a **number card that duplicates a value already in
your row** (`game_state.gd:227-237` → `player.bust()`, `player.gd:64-71`).

What is lost is the **round's provisional points — never banked totals**:

- `lost = round_score()` is recorded *before* the row is wiped, i.e. exactly what
  the round was worth at that moment, **including** bonuses, the `×2`, and the
  Overdraw +15 if you had already triggered it. Example: row `1 2 3 4 5 6 7 ×2`
  with Overdraw → `lost = 71` (see `§7.3`); the same row without the `×2` → 43.
- The whole row and the busting card are moved to the `retired` pile, then
  `busted = true`, `active = false`, and the Overdraw flag and any held Parachute
  are cleared (`game_state.gd:233-237`, `_retire_row` at `game_state.gd:264-268`).
- The busting card is discarded, not kept (`game_state.gd:227-237`, never
  reaches the append at `game_state.gd:239`).
- `total_score` is untouched: points banked in earlier rounds are safe.

Busting ends the seat's round (and the turn); play continues with the others,
who are unaffected (`game_state.gd:130-134`).

### 4.4 Parachute: the save

- **Kept before use.** A Parachute is held on a single flag, `parachute_held`
  (`player.gd:17`), whether it came from the opening deal or from a draw
  (`game_state.gd:97-100`, `game_state.gd:248-251`). It never enters the row and
  never contributes to the score.
- **Auto-uses on a duplicate.** You do not choose: when you draw a number you
  already hold while holding a Parachute, the Parachute is spent and the
  duplicate is **cancelled** — the row is untouched and you do not bust. Log:
  `"<seat> spends the Parachute on a duplicate <n>"` (`game_state.gd:228-232`).
- **Cancels only the busting card.** Nothing else is protected: the next
  duplicate busts normally, and the cancelled card is not added to your row, so
  a save is a wasted draw for you (`§8`, row *Parachute + Squall*, shows it also
  wastes one of a Squall's three draws).
- **One slot.** Holding a second Parachute adds nothing — the flag is a bool, so
  the second card is consumed and you still have exactly one save
  (`game_state.gd:248-251`). Verified: holding one and drawing another leaves
  `parachute_held = true` and the row unchanged.
- **Not bankable and not carried over.** It resets every round
  (`player.gd:79`) and an unused Parachute dies with the round.

---

## 5. Overdraw: 7 unique numbers

Reach **7 distinct number values** in your row (`Card.OVERDRAW_COUNT = 7`,
`card.gd:14`) and you earn a flat **`+15`** at scoring (`Card.OVERDRAW_BONUS =
15`, `card.gd:15`).

- **Trigger point.** The flag is set on the draw that takes your unique count to
  exactly 7, checked *after* that card is added (`game_state.gd:239-244`), and
  the log reads `"<seat> hits OVERDRAW! (+15 at scoring)"`. `0` counts as a
  distinct value.
- **The round may continue.** Overdraw is not an automatic bank: you stay in
  play and keep taking turns, and you still have to STAY (or be Anchored) to
  lock it in.
- **It fires once per round.** The guard is `not p.overdraw` plus the `== 7`
  comparison, so an 8th, 9th … 13th unique value adds only face value, never a
  second +15. Verified: `1..7` → base 28, score 43; adding `10` → base 38, score
  53 — one bonus, not two (`tests/test_scoring.gd:98-106` agrees).
- **Later draws can still bust you.** An Overdraw that busts is worth nothing:
  the flag is cleared in `bust()` (`player.gd:71`) and the +15 is lost with the
  row (it is counted in `lost`, `player.gd:66`).
- **Any route works**, including a Squall forced draw (`game_state.gd:178` uses
  the same `_resolve_draw`): verified, a seat at 6 unique values forced to draw
  `7, 8, 9` ends up with 9 uniques and `overdraw = true`.
- The +15 is added **after** the multiplier (`§7.1`).

---

## 6. Action cards

There are three, and they behave differently: Anchor and Squall are *played* on
someone else, Parachute is *held* (`§4.4`).

### 6.1 Anchor — forced bank (3 copies)

When it resolves (`use_action_on()`, `game_state.gd:161-165`):

- The **target** gets `banked = true` and `active = false` — precisely what its
  own STAY would have done. Its round is locked at its current `round_score()`
  and is paid at round end. Log: `"<actor> anchors <target> — forced to bank
  <n>"`.
- The **actor's turn does not end.** `use_action_on()` restores the phase to
  `TURN` without advancing the seat (`game_state.gd:192`), so after resolving
  the Anchor you must still HIT or STAY, and no card is drawn for you
  (verified: deck size unchanged).
- You cannot Anchor a seat that has already banked or busted, nor yourself
  (`game_state.gd:156-159`).
- Anchoring is not always bad for the target: it protects a big row from a bust
  while stealing the turns it might have used.

### 6.2 Squall — three forced draws (3 copies)

The target draws up to **three** cards from the deck, one at a time, each
resolved almost exactly like a HIT draw (`game_state.gd:166-190`): safe numbers,
bonuses, `×2` and Parachutes are added/held, duplicates bust, Overdraw can fire.
The one difference: an **Anchor or Squall a forced draw turns up is discarded on
the spot** — the target is not on turn and cannot pick a target, so the card is
retired with no effect (see `§6.3`), rather than becoming the target's pending
action.

The forced sequence **stops early** and the remaining draws are **forfeited**
when (`game_state.gd:169`, `game_state.gd:181-183`):

1. the target **busts** on one of them (verified: 3-card stack `7, 3(duplicate),
   11` produced 2 draws, `busted = true`, `lost = 10`, and left the third card
   in the deck), or
2. the **deck runs out** (verified: 0 draws on an empty deck).

Squall does not bank anyone and does not end the actor's turn
(`game_state.gd:192`); the actor still has to HIT or STAY afterwards.

### 6.3 Playing, targeting, dropping

An Anchor or Squall drawn during play is **pending**, not resolved
(`game_state.gd:252-255`): the phase becomes `ACTION_PENDING`, the card is not in
any row and counts for nothing, and **turn order is frozen** — `_advance_turn()`
returns without moving while an action is pending (`game_state.gd:273-274`), so
the same seat keeps the turn until it chooses.

- `use_action_on(target)` requires: phase `ACTION_PENDING`, an in-range target,
  **not the actor**, and a target still in play — `active` and not `banked` or
  `busted` (`game_state.gd:155-159`).
- Or **drop** it (`discard_action()`, `game_state.gd:196-202`): the card is
  discarded with no effect and your turn continues normally. The card already
  left the deck into `retired` the moment it was drawn (`game_state.gd:252-255`),
  so neither dropping it nor playing it moves anything between piles — it only
  clears the `pending_action` pointer, because the card was never on a row.
- If no legal target exists (every rival already banked or busted), dropping is
  the only option; the bot does exactly that (`cli_session.gd:457-461`).
- In the CLI, `action <n|name>` plays it and `drop` discards it; `action` with no
  argument lets the bot heuristic pick the target (`cli_session.gd:359-361`).
- **An Anchor/Squall a Squall's forced draw turns up is discarded on the spot**
  (`game_state.gd:177-189`). The target is not on turn and the single
  `pending_action` slot belongs to the actor, so handing the card over would move
  the turn; instead the engine detects the flip (`game_state.gd:177`), logs
  `"<seat>'s forced draw flips <card> — discarded, no effect"`, clears the slot,
  and leaves the turn order untouched, while the card stays retired (it left the
  deck at draw time). That draw's result entry is flagged `discarded_action =
  true` (`game_state.gd:179`) so the frontends can report it. Verified: a target
  drawn `6, Anchor, 9` still takes all three draws, keeps only `6` and `9`, ends
  with `pending_action = null`, and logs the discarded Anchor.

### 6.4 Opening-deal recap

Anchor and Squall cannot be played from the opening deal at all — they are
discarded where they appear (`§3.3`). Only the Parachute survives the deal, as a
held save. So no action card can be in a row, and no pending action can exist
before the first turn.

---

## 7. Scoring

### 7.1 The formula and its exact order

```
round score = (Σ number values + Σ bonus values) × multiplier + 15 × overdraw
```

in that order, from `player.gd:40-61`:

1. **Base** = `round_base()` — the sum of every NUMBER **and** every BONUS value
   in your row (`player.gd:42-45`). Multipliers, Parachutes, Anchors and Squalls
   are not in the base (`player.gd:42-45` tests for the two kinds only,
   `tests/test_scoring.gd:43-47` pins it).
2. **Multiplier** = `round_multiplier()` — `2` if the row holds a `×2`, else `1`
   (`player.gd:48-52`). Bonuses are already inside the base, so **the `×2`
   doubles your bonuses too**.
3. **Overdraw** — `+15` is added **after** the multiplication
   (`player.gd:57-61`): `base × mult`, then `+15`. It is *not* doubled, and it is
   not `(base + 15) × mult`.
4. **Two `×2` cards do not stack.** `round_multiplier()` returns the value of
   the *first* multiplier found (`player.gd:49-51`), and every multiplier card is
   `value = 2` (`card.gd:35-39`), so two of them are still `×2`, never `×4`.
   Verified: row `2 5 ×2 ×2` → `(2+5) × 2 = 14` (`tests/test_scoring.gd:68-73`).

### 7.2 Worked example

Row: `1 2 3 4 5 6 7  +2  +2  ×2`, Overdraw triggered.

| Step | Arithmetic | Result |
|---|---|---|
| Numbers | 1+2+3+4+5+6+7 | 28 |
| Bonuses | 28 + 2 + 2 | `round_base()` = 32 |
| Multiplier | 32 × 2 | 64 |
| Overdraw | 64 + 15 | **79** |

Verified against the engine: `base=32 mult=2 score=79`. Had the +15 been added
before the multiplier the answer would be 94, and with stacking `×4` it would be
143 — neither is reachable.

### 7.3 Mini-examples

**A. No Overdraw, one `×2`.** Row `12 4 7 +10 ×2` → base 12+4+7+10 = 33 →
33 × 2 = **66**. Verified `base=33 mult=2 score=66`. (The `+10` is doubled with
the numbers; without the `×2` the row is 33.)

**B. Overdraw, no multiplier.** Row `1 2 3 4 5 6 7 +2 +2` (7 uniques) → base 32,
multiplier 1 → 32 + 15 = **47**. Verified `base=32 mult=1 score=47`. Same row
with a `×2` in it would be 79 (`§7.2`), which is why the Overdraw flag is worth
holding for if you are also holding a multiplier.

**C. What a bust costs.** Row `1 2 3 4 5 6 7 ×2`, Overdraw already set, then you
draw a second `7`: `round_score()` = (28 × 2) + 15 = **71**, pinned by
`tests/test_scoring.gd:88-95`, and `lost` takes exactly that round score
(`player.gd:66`, `tests/test_scoring.gd:111-117`), so no banked point moves. The
71 exists only in the log (`"<seat> BUSTS on 7!"` … `"<seat> loses the round (71
lost)"`), never on the scoreboard.

### 7.4 Accumulation

Round scores are added to `total_score` only in `end_round()`
(`game_state.gd:292-294`); nothing is ever subtracted, and the engine's first
game-wide check happens there. Typical bot-field games last ≈8.5 rounds and the
winner finishes around 208 points (`Appendix A.3`).

---

## 8. Edge cases and invariants

| Situation | What happens | Source |
|---|---|---|
| **Deck exhausted on a HIT** | Nothing is drawn (no reshuffle, mid-round or otherwise), `card = null` in the result, log `"<seat> finds the deck exhausted"`, **turn advances** | `game_state.gd:118-122` |
| **Deck exhausted during Squall** | The forced loop breaks immediately or mid-way: fewer than 3 draws. Verified 0 draws on an empty deck | `game_state.gd:169` |
| **Deck exhausted in the opening deal** | Impossible: the deal takes at most 8 of 94 cards | `deck.gd:5`, `game_state.gd:91-92` |
| **Everyone busts in one round** | No one gains anything: each busted seat logs `"loses the round (n lost)"`, all `total_score` values are unchanged, phase is `ROUND_END` (not `GAME_OVER`), `winner = -1`, and the next round is dealt normally. Verified: three seats at 150 all busted → still 150 each | `game_state.gd:287-304` |
| **Can a seat be eliminated mid-round, e.g. by an Anchor?** | No. The game has no elimination mechanic. A busted seat is out *for the round*; an Anchored seat has `banked = true, active = false` — it stops acting, collects its points at round end, and is fully in play next round (`reset_round` clears both flags) | `game_state.gd:162-164`, `player.gd:74-81` |
| **Bust on a modifier card** | **Impossible.** The duplicate test only exists in the NUMBER branch; `+bonus` and `×2` cards are always appended and can never bust you, and duplicates of them are legal (`player.gd:42-45` sums each copy). You can hold two `+2` and two `×2` in the same row | `game_state.gd:225-247` |
| **Bust on a duplicate `0` or `1`** | Impossible: those values have a single copy each, so nobody can ever hold a duplicate | `deck.gd:14` |
| **Bust on an action card, or on a Parachute** | Impossible: actions go pending, Parachutes go to the held slot — neither is ever tested for duplicates | `game_state.gd:248-255` |
| **Second Parachute while one is held** | No stacking: `parachute_held` is a bool, the second card is consumed and grants nothing | `game_state.gd:248-251`, `player.gd:17` |
| **Parachute + Squall** | The save absorbs the first duplicate *inside* the forced draws and the remaining forced draws still happen (only a bust or an empty deck breaks the loop). Verified: target holding `4` + Parachute, forced `8, 4, 11` → 3 draws, spent Parachute, row `4 8 11`, not busted | `game_state.gd:169-183`, `game_state.gd:228-232` |
| **Anchor/Squall a Squall's forced draw turns up** | Discarded on the spot — the target is not on turn, so it gets no pending action and turn order is untouched: the card is logged (`"<seat>'s forced draw flips <card> — discarded, no effect"`), flagged `discarded_action = true` on that draw's result, and stays in the `retired` pile. See `§6.3` | `game_state.gd:177-189` |
| **8+ unique numbers** | Still exactly one `+15`; extra uniques pay face value only | `game_state.gd:241`, `tests/test_scoring.gd:98-106` |
| **Overdraw then a later duplicate** | Busts as normal (the flag gives no protection); a held Parachute still saves it | `game_state.gd:227-237` |
| **Empty row at STAY** (opening discarded, stays at once) | Banks **0** — legal, scores nothing, and the seat is out of the round | `player.gd:40-45`, `tests/test_scoring.gd:50-54`, `game_state.gd:138-145` |
| **Pending action and turn order** | The turn cannot pass while an action is pending, so an action can never be handed to the next seat, and a round can never end with one unresolved | `game_state.gd:125-129`, `game_state.gd:273-274` |
| **HIT/STAY while `ACTION_PENDING`, or after `ROUND_END`** | Engine assertion — the frontends check the phase first and print `not your turn to draw (phase: …)` | `game_state.gd:116`, `game_state.gd:140`, `cli_session.gd:776-783` |
| **Fewer than two seats** | Rejected at game start (`assert`); a 1-seat game is not possible | `game_state.gd:54` |
| **Log length** | The engine keeps the last 500 log lines (`LOG_LIMIT`), dropping the oldest. Display-only: it never affects the game state | `game_state.gd:24`, `game_state.gd:311-314` |
| **Card conservation (hard invariant)** | Inside a round, `deck.size() + (cards on all rows) + retired.size() == 94` at every point — no card is ever lost or created. The `retired` pile (see `§2`) is what makes this hold, and the fuzz harness checks the sum after **every** engine call | `game_state.gd:36-48`, `tests/test_engine_fuzz.gd:601-608` |

---

## Appendix A — Bot profiles and measured balance

The bot is pure decision logic over the public `GameState` (`bot.gd`), used for
bot seats and for `sim`.

### A.1 The decision model

For the acting seat, from `bot.gd:34-47` and `game_state.gd:321-333`:

| Symbol | Meaning | Source |
|---|---|---|
| `p` | bust probability of the next draw = (copies still in the deck of values this seat already holds) ÷ (cards left in the deck); `1.0` if the deck is empty | `game_state.gd:321-328` |
| `g` | expected gain of a *safe* draw = mean face value of the number cards still in the deck whose value the seat does **not** hold (copy-weighted) | `bot.gd:69-81` |
| `s` | stake = `round_score()`, what banking right now is worth | `player.gd:57-61` |

```
EV = (1 - p) * g - p * s          hit if EV > threshold(profile)
```

(`bot.gd:6-12`, `bot.gd:46-47`). If `g <= 0` — every number value is already
held, so any draw busts — the bot stays without evaluating EV (`bot.gd:44-45`).

**Worked read of one prompt.** Seat 0, seed 42, row `[10]`, 91 cards left, of
which 8 tens: `p = 8/91 = 0.0879`, `g = 544/68 = 8.0`, `s = 10` →
`EV = 0.9121 × 8 − 0.0879 × 10 = 6.42`. Above every threshold, so all three
profiles HIT — matching the CLI prompt `bust risk 9%`.

### A.2 Profiles

| Profile | HIT threshold | Character |
|---|---:|---|
| `RECKLESS` | **−2.0** | hits on mildly negative EV (`bot.gd:17`) |
| `BALANCED` | **0.0** | hits only on positive EV (`bot.gd:18`) |
| `CAUTIOUS` | **+3.0** | needs a 3-point EV cushion (`bot.gd:19`) |

**Protect-the-win guard** (`bot.gd:21`, `bot.gd:40-41`): if banking now would
reach 200 (`total_score + stake >= TARGET_SCORE`) **and** `p > 0.10`
(`PROTECT_BUST_P`), the bot stays regardless of EV — it never gambles a won
game. Verified: seat on 195 with row `9 1` (`stake 10`, `p = 0.110`) stays even
as `RECKLESS`; the same row at `total_score = 150` hits.

**Action targeting** (`choose_action_target`, `bot.gd:52-65`): the in-play
opponent with the highest `round_score()` (strict `>`, so the lowest seat index
wins a tie); `-1` when no rival is in play, and the bot then **drops** the card
(`cli_session.gd:457-461`). Bots use the same rule for Anchor and Squall.

**Seat assignment:** the CLI gives seats a deterministic rotation of the three
profiles — seat `i` gets `RECKLESS, BALANCED, CAUTIOUS` cyclically
(`cli_session.gd:472-477`).

### A.3 Measured balance

From the seat-controlled balance sweep run against this engine in December 2026
(task `balance-tuning`, base commit `21b25f9`, recorded in a working note kept
outside this repository; n ≥ 500 per config, n = 3000 mixed, n = 1000
head-to-head). The numbers are reproduced here, not re-derived, and the note they
came from is not part of the tree.

Baseline, CLI `sim 500 3` (mixed R/B/C seats): **avg 8.5 rounds, ~170 points per
player**.

Homogeneous fields (all three seats one profile; a symmetric field must split
wins evenly, which it does within noise of 33.3%):

| Profile | Avg rounds | Bust rate per round | Avg winner score |
|---|---:|---:|---:|
| RECKLESS | 7.96 | 38.6% | 207.7 |
| BALANCED | 8.30 | 33.7% | 207.9 |
| CAUTIOUS | 9.09 | 21.2% | 208.1 |

Mixed three-seat field, aggregated over **all six** profile↔seat permutations
(n = 3000; parity = 33.3%):

| Profile | Winrate | z vs parity | Bust/round |
|---|---:|---:|---:|
| RECKLESS | 39.5% | +7.2 | 39.5% |
| BALANCED | 37.8% | +5.2 | 32.9% |
| CAUTIOUS | 22.7% | −12.4 | 21.1% |

Head-to-head, two seats, both seat orders run (n = 1000 each): RECKLESS vs
BALANCED → RECKLESS 52.6% (**not significant**, z = 1.64); RECKLESS vs CAUTIOUS
→ 59.9%; BALANCED vs CAUTIOUS → 59.9%.

**Findings.** **RECKLESS ≈ BALANCED** (gap 1.7 pp, z = 1.06) — the top of the
ladder is a statistical tie, so no profile is a strictly better default.
**CAUTIOUS pays a race cost**: it busts least (21%) and lasts longest (9.09
rounds) but banks small, so in a first-to-200 *race* it lands ~1/3 below parity
at every seat (19.8–24.2% across all six permutations — a profile effect, not a
seat artifact), while still winning **40% of two-player games against either
rival**. The ladder is coherent and non-degenerate: 0 non-terminating games in
~7500, max 17 rounds, no intrinsic seat bias. Decision recorded in that sweep:
**no threshold changes** — the profiles are intended style variety, and
CAUTIOUS being bad at scoring races is the point of it.

---

## Appendix B — Determinism (for implementers)

The engine is a pure, node-free state machine: `scripts/core/` extends
`RefCounted` only — no `Node`, no signals, no file or screen I/O — so the UI,
the CLI and the tests all drive the identical game.

- **One RNG per game**, seeded once in `start_game()` (`game_state.gd:29`,
  `game_state.gd:60`). Non-zero seed → used as given; `0` →
  `Time.get_unix_time_from_system()`, i.e. **not reproducible**. Pass an explicit
  seed if a transcript must be replayable.
- **Deterministic build, then shuffle.** `Deck.build()` emits cards in a fixed
  order (`deck.gd:11-24`); the only randomness is the Fisher–Yates shuffle driven
  by the seeded RNG (`deck.gd:27-33`), one shuffle per round
  (`game_state.gd:76-77`). `draw()` pops from the back of that array
  (`deck.gd:36-38`), which is why a test can stack the deck by appending in
  reverse draw order (`tests/test_game_state.gd:24-35`).
- **Same seed ⇒ same game.** Same seed, seat count/names, and decision sequence
  reproduce the deal, the log, and the winner byte-for-byte; the bot is
  deterministic too (constant thresholds, pure functions of state, seat-index
  profile rotation). This is what makes `tools/check.sh` and headless `sim`
  meaningful, and what lets an agent replay a transcript.
- **Nothing else varies the game.** Bust probability and projected score are
  computed from state only (`game_state.gd:321-333`); the 500-line log cap is
  cosmetic; and no rule reads wall-clock time, seat names, or display state.
- **`sim` batching:** `_cmd_sim` derives one `base` per run — the given seed, or
  the clock when seed `0` was asked for — and seeds game *i* with `base + i`
  (`cli_session.gd:497`, `cli_session.gd:508`). So the games in one `sim` run always differ, and
  a **non-zero** seed base makes the whole batch reproducible while `0` stays
  random per run. Earlier builds passed `0` straight through, which reseeded from
  the clock per game and made a run collapse onto one deal (fixed in `1f9bc26`;
  the balance-sweep note records the old artifact).
