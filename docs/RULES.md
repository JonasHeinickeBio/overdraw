# Overdraw — Complete Rules Reference

The canonical rulebook for Overdraw, transcribed from the shipped rules engine.
Citations are `file:line` in `scripts/core/` (`card.gd`, `deck.gd`, `player.gd`,
`game_state.gd`, `bot.gd`), plus `scripts/cli/cli_session.gd` and the two files of
`scripts/ui/` (`main.gd`, `card_kind_mark.gd`) where a limit lives in a frontend.
Verified against `main` at `32103b1` (engine `game_state.gd` still the post-PR-#22
`retired`-pile engine; the
`cli_session.gd` cites below `_cmd_action` were re-derived after PR #37 unified the
Squall transcript render for bot turns, and the toolchain is now Godot 4.8 / GUT
9.7.1 per PR #38, which changes no rule), re-checked at `6d56cb8` where the three
frontend/operations sections (`§9` handoff privacy, `§10` seat naming,
`Appendix C` replay) were derived and the `§1.1` seat-spinner cite was re-pointed
at the line the hotseat control pushed it to. The `§9` cites were re-derived again
when the gated log/status redaction landed: it inserted a redaction block into
`main.gd`, which shifted every `main.gd` line below it, so all of them — including
the ones in `§1` and `§10` — were re-pointed by content. A third file,
`scripts/ui/card_kind_mark.gd`, and a new `§13` arrive with the menu's Colorblind
switch; its palette, marker and handler code sits above most of `main.gd`, so every
`main.gd` cite here was re-pointed from the text it names rather than shifted by
arithmetic. The CLI citations were re-derived a second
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
| Maximum seats | 8 (enforced by the frontends, not the engine) | CLI `new`: humans 1–7, humans+bots 2–8, `cli_session.gd:374-376`; UI seat spinner 2–8, default 3, `main.gd:196` |
| Humans sharing one device (UI) | 1 by default, up to 4 on the menu (the CLI allows up to 7), chosen at the menu; two or more turn on the pass-device gate of `§9` | `main.gd:323-330` and `main.gd:382-383` |
| Menu settings kept between runs (UI) | Players, Humans, Seed, Sound and Colorblind, written when START is pressed; a file that is missing or unusable leaves the defaults in this table | `§12.1`, and `§13` for what the fifth one selects |
| Teams | None — every seat plays for itself | `player.gd` holds one `total_score` per seat |

Every rule below is seat-count agnostic; only the dealer rotation (`§3.2`) and
the number of opening cards (`§3.3`) depend on the seat count. The rules do not
change when humans share a device — `§9` is about what the screen is allowed to
show them, and the headless CLI of `§10` is about how a seat is addressed.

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
seat's row, its held Parachute, and its Overdraw flag (`cli_session.gd:391-416`), and
the remaining deck composition is computable (`deck.gd:56-63`).

---

## 3. Setup and round flow

### 3.1 New game

Seats are named and the RNG is seeded once per game
(`game_state.gd:53-65`): a non-zero `seed` is used as given; `seed 0` (or
omitted) reseeds from the system clock and is **not** reproducible
(`game_state.gd:60`). Round 1 then starts immediately. `total_score` starts at 0
for every seat and is the only thing that survives a round boundary.

**Replay and determinism.** Pass a non-zero seed and the game is redealable: the
recipe, with a verified transcript, is `Appendix C`, and the invariants behind it
are `Appendix B`.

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
  the only option; the bot does exactly that (`cli_session.gd:558-562`).
- In the CLI, `action <n|name>` plays it and `drop` discards it; `action` with no
  argument lets the bot heuristic pick the target (`cli_session.gd:460-462`). A
  seat name has to be quoted when it contains a space, which in the CLI it always
  does — `§10`.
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
| **HIT/STAY while `ACTION_PENDING`, or after `ROUND_END`** | Engine assertion — the frontends check the phase first and print `not your turn to draw (phase: …)` | `game_state.gd:116`, `game_state.gd:140`, `cli_session.gd:1195-1202` |
| **Fewer than two seats** | Rejected at game start (`assert`); a 1-seat game is not possible | `game_state.gd:54` |
| **Log length** | The engine keeps the last 500 log lines (`LOG_LIMIT`), dropping the oldest. Display-only: it never affects the game state | `game_state.gd:24`, `game_state.gd:311-314` |
| **Card conservation (hard invariant)** | Inside a round, `deck.size() + (cards on all rows) + retired.size() == 94` at every point — no card is ever lost or created. The `retired` pile (see `§2`) is what makes this hold, and the fuzz harness checks the sum after **every** engine call | `game_state.gd:36-48`, `tests/test_engine_fuzz.gd:601-608` |

---

## 9. Passing the device: hotseat hand privacy

Two or more humans may share one machine. The menu's Humans control offers 1 (vs
bots), 2, 3 and 4 (`_humans_option()`, `main.gd:323-330`); START reads it as a
1-based count and clamps that count to the seat total (`main.gd:382-383`), and
hotseat is in force exactly when the count reaches two (`_hotseat()`,
`main.gd:1075-1076`). The seats are named `Player 1…h` first and `Bot 1…k` after
(`seat_names()`, `main.gd:415-425`), and a seat is bot-driven exactly when its name
carries the `Bot` prefix (`bot_named()`, `main.gd:1117-1121`).

**This is a frontend rule, not an engine rule.** `GameState` has no notion of who
is holding the device and cannot be told: the engine sees the same calls whatever
the mix of seat kinds. The headless CLI likewise prints every seat's row on
`status`, because one operator holds that terminal (`cli_session.gd:397-402`).
What binds the table is the pass-device gate, and the gate itself mutates no game
state at all.

**The invariant, as the UI implements it.** A human seat's cards are drawn face-up
in exactly one place — the hand area at the bottom of the table — and that area
shows a hand only for the human who holds the device, only after that human pressed
READY for this seat. Everywhere else a human seat is always face down, and the two
places the game *names* a card in prose — the event-log panel and the one-line
status flash — are redacted to any seat that is not on the clock, as the lower half
of this section describes. Bot seats are the deliberate exception: their rows and
their log lines stay open, as they have always been in this UI.

The gate is armed by a change of custody, not by a button press alone.
`refresh()` runs `_sync_ready_gate()` before it draws anything (`main.gd:658-661`),
and that function tracks the seat on the clock — a plain `TURN` or an unresolved
`ACTION_PENDING` both count (`_on_the_clock()`, `main.gd:1098-1101`) — against the
seat already shown: when the two differ and the new one is human, the seat is
`shown_seat` and the READY press is owed (`main.gd:1084-1095`). A bot seat,
`ROUND_END` and `GAME_OVER` are not handoffs, so they disarm the gate and leave
the hand area empty on their own (`main.gd:1084-1095`). `_gate_on()` is the single
test every one of the paths below asks (`main.gd:1079-1081`).

| While the gate is on | What the screen does | Source |
|---|---|---|
| Hand area | no card views at all; one note `[ hand hidden — %s has not pressed READY ]` naming the incoming seat | `_rebuild_my_row()`, `main.gd:802-811` |
| Hand area's own score line | blanked (the outgoing seat's `round / total` line does not linger) | `main.gd:810` |
| Centre readouts | the pass banner only — the incoming seat's `Total / round so far` and its bust risk are both blanked, because both are read off a row that is hidden | `_refresh_center()`, `main.gd:770-776` |
| HIT and STAY | disabled, so an over-eager press cannot act for the next player | `main.gd:675-680` |
| Opponents row | the seat on the clock is never repeated there while its hand is on screen, and a seat whose hand is *not* on screen is listed face down | `_rebuild_opponents()`, `main.gd:692-704` |
| Which hand the area would show | none: `-1` while the READY press is owed | `_hand_seat()`, `main.gd:818-826` |
| The incoming player's card faces | never drawn outside the hand area: every human seat is face down in the row | `_hide_hand()`, `main.gd:829-835`, `main.gd:745-750` |
| Event-log panel | every line already written is re-painted from the engine's own text against this frame, so a hidden seat's card faces print `a card` and the numbers that would name its hand are degraded (the rules follow this table) | `_sync_log()`, `main.gd:848-875`; `_redact_log_line()`, `main.gd:891-920` |
| One-line status | emptied — the hand-off shows only the pass banner, so no draw flash of the seat that just ended survives into it | `message_label.text`, `main.gd:662-668` |

READY is the only way through, and passing through it is what puts the hand on
screen: `_on_ready()` clears the flag and re-renders (`main.gd:1104-1108`), after
which the hand area draws that seat's cards and its `round / total` line
(`main.gd:812-815`) and the centre readouts are filled in (`main.gd:777-778`).

**What a player can still see while the gate is on.** The scoreboard stays honest:
every seat's name, running `Total` and status line (`in play`, `banked n`, `BUST`,
plus the `+parachute` and `+OVERDRAW` markers) stay on their panels
(`main.gd:728-742`); the *number* of cards in each face-down human hand is shown as
`hidden (n)` (`main.gd:745-750`); bot rows are visible card for card
(`main.gd:833-835`); and the round and deck counters are refreshed first
(`main.gd:669-670`). The record — which the gate used to leave wide open — is now
redacted while it is up. Each check below is about the frame being painted, not the
engine: `state.log` is never mutated, so the CLI transcript (`§10`) stays
byte-identical. `docs/images/05-hotseat-ready.png` is current with it: the five README
shots were re-captured together from one build on 2026-12-30, after this redaction
landed. Reproducing that PNG byte-for-byte is a within-environment claim (`AGENTS.md`,
docs/images/), not a per-commit test, so a later change to the painted record means
re-shooting all five.

The redaction rules, applied **only while `_gate_on()`** and only to a line whose
owning seat is neither a bot nor the human on the clock (that seat's lines, and the
bot's, render verbatim):

| Engine line | Painted while the seat is hidden | Leaked |
|---|---|---|
| `X draws C` / `X is forced to draw C` / `X discards opening C` / `X BUSTS on C!` | `X draws a card` (the trailing `!` is kept) | the drawn face |
| `X spends the Parachute on a duplicate C` | `X spends the Parachute on a duplicate card` | the eaten face |
| `X's forced draw flips C — discarded, no effect` | `X's forced draw flips a card — discarded, no effect` | the turned-up face |
| `X drops the Anchor` / `X drops the Squall` | `X drops the action` | which action card X held |
| `X holds a Parachute` | `X holds a bonus card` | a specific held card |
| `X stays with N` | `X stays` | `N` is `round_score()`, a sum over the row |
| `X loses the round (N lost)` | `X loses the round` | `N` is that same sum |
| `X banks N (total M)` | `X banks their round (total M)` | `N`; the running total `M` is public |
| `X anchors Y — forced to bank N` | `X anchors Y — forced to bank their round` | `N`, judged on the *target* Y |

Card faces are matched in their structural slot (the single token that follows
`draws`/`BUSTS on`/…) rather than by a global substring swap, so a card whose face
is digits never corrupts an unrelated number on the same line — `X draws 4 —
reaches 24` redacts to `X draws a card — reaches 24`, keeping `24`. Events that
name no private face are left alone: `X hits Y with Squall!`, `X hits OVERDRAW!
(+15 …)` (whose `+OVERDRAW` is on the rival panel anyway) and `*** X WINS with N!
***` (a game-over total, and the gate is off there), as are the `--- Round …` and
`New game: …` headers. Redaction is keyed to the gate alone: once the next seat
presses READY and is on the clock, the panel returns to the engine's own text for
that frame. This matches the contract `§1` already sets — rows are face-up and every
draw is announced — so a hotseat hand is not secret information; what the gate
protects is the *order* of disclosure, that nobody reads the previous seat's hand
off the record while the device is in transit.

**The gate is a display rule, enforced twice.** The action handlers now test the
gate first and then the phase: `_on_hit()` returns the moment the gate is up
(`_gate_on()`, `main.gd:1013-1014`), exactly as `_on_stay()` does (`main.gd:1037-1038`),
and `refresh()` additionally disables the only two controls wired to them
(`main.gd:675-680`, wiring at `main.gd:554-556`). The keyboard added by `§12.2` is a
third route to those same handlers rather than a way around them: Space calls
`_on_hit()` and Enter reaches `_on_stay()` only once the gate is down
(`_accept_key()`, `main.gd:1374-1386`), so the tests above answer a key press exactly
as they answer a click. A scripted press of a handler is also inert while the gate is
up — which the UI smoke asserts directly, calling `_on_hit()` on a gated frame and
checking the deck does not move, and pressing Space with the button's disabled flag
forced off (`scripts/tools/ui_smoke.gd`). `scripts/tools/capture_shots.gd`
photographs the gated table straight from START (`_build_hotseat()`,
`scripts/tools/capture_shots.gd:229-241`, the source of
`docs/images/05-hotseat-ready.png`), so it never relied on a gated handler press.

**Verified** on a 2-human + 1-bot table, headless on Godot 4.8, one step per
frame: the frame after START shows `Pass to Player 1 — press READY to continue`
with the hidden-hand note as the only child of the hand area, both human panels
face down as `hidden (1)`, the bot's opening `11` face up, and `Total 0` on all
three panels; READY puts Player 1's own card in the hand area with its
`round / total` line and drops Player 1 out of the opponents row; after Player 1
stays, the very next frame is gated for Player 2 with Player 1 back in the row as
`banked 7` and `hidden (1)`, and with `info_scores` and `risk_label` empty. On that
gated frame the event log paints Player 1's finished draw as `Player 1 draws a card`
and the status line is empty, while the engine's own `state.log` still reads
`Player 1 draws <face>`; the revealed Player 2 frame shows the same line in full
again. At `ROUND_END` the gate is disarmed, the hand area is empty, and all three
panels report their round result. Round 2 re-arms the gate on the new dealer before
that seat's first turn.

## 10. Naming a seat in the CLI

`§6.3` says an action is played *on a seat*. In the headless CLI that seat has to
be typed, and the names the CLI itself hands out contain a space: `new` fills the
human seats with `Human 1…h` and the rest with `Bot 1…k` (`cli_session.gd:377-381`).
Every command line therefore goes through a quote-aware splitter, in both modes.

**The grammar.** `split_words()` separates words at a space and counts a run of
spaces as one separator (`cli_session.gd:984-988`), except that a double-quoted
span is **one** word with the quotes dropped (`cli_session.gd:969-994`): the toggle
happens on the quote character itself (`cli_session.gd:981-983`), so an unbalanced
quote is not an error — the open span simply runs to the end of the line, where the
last word is flushed (`cli_session.gd:992-993`). This is the documented rule at the
head of the file (`cli_session.gd:21`) and in the help text
(`cli_session.gd:49`).

**Where quoting is required and where it is not.** Two commands name a seat,
`action` and `profile`, and both take it in the slot right after the command word
(`ARG_MAX`, `cli_session.gd:102-103`); `hit`, `stay`, `drop` and `next` address the
seat on the clock; `new` takes only integers; `sim` takes integers plus a profile-slot
word (`rbcr`, one letter per seat, or the glued `5rb` — see `_is_profile_token`); and
`matchup` takes integers, its profile words or letters, the export word and `--runs`.
The argument is read as a seat index when it is one, and otherwise matched against the
**full** seat name, case-insensitively, by `_seat_index()` (`cli_session.gd:1245-1257`).

| Typed | Result | Why |
|---|---|---|
| `action 2` | plays on seat 2 | an integer is taken as the index (`cli_session.gd:1252-1253`) |
| `action "2"` | the same | the quotes are gone before the integer test (`cli_session.gd:981-983`) |
| `action "Bot 2"` | plays on that seat | the name arrives as one word (`cli_session.gd:1254-1256`) |
| `action "bot 2"` | the same | both sides are lower-cased before the compare (`cli_session.gd:1255`) |
| `action Bot 2` | `bad target` | the argument is the single word `Bot`, which is no seat's name |
| `action` | the bot picks the target | no argument at all (`cli_session.gd:460-462`) |
| `profile "bot 2" cautious` | seat 2 plays cautious | the same seat rule, one slot earlier than the profile (`cli_session.gd:600`) |

Quoting is therefore **required** for a name containing a space — which in the CLI
means every name, since `Human %d` and `Bot %d` are both two words — and
**optional** for an index. A single-word name needs no quotes, and `seat_names()`
does produce one, `You` on a one-human table (`main.gd:415-425`); no CLI seat name
is ever single-word (`cli_session.gd:377-381`).

**Error behavior.** With no pending action the command is refused before the target
is read: `no pending action` (`cli_session.gd:452-455`). `_cmd_action` then checks
the seat itself — an unknown name, an index off either end, the actor, or a seat
already banked or busted — and returns without touching the engine
(`cli_session.gd:463-467`). The line that reaches the screen is the one that guard
prints (`cli_session.gd:468-469`): `bad target — players still in play: 0, 1, 2`,
where the list holds the *indices* of the seats the move would be legal on, from
`_active_indices()` (`cli_session.gd:1227-1233`). The engine carries the same
precondition independently (`game_state.gd:155-159`, see `§6.3`), so a mistyped
name costs a line, not a turn.

**One-shot mode keeps the grammar.** The words after `cmd` are flattened through
the same splitter and re-grouped by each command's arity, so an argument that
happens to be a command word survives and a name does not get chopped
(`command_lines()`, `cli_session.gd:1011-1026`); a re-grouped line is written back
out with any argument that contains a space re-quoted (`_join_words()`,
`cli_session.gd:997-1008`), which is what makes the round trip exact. Verified
against a live game in which seat 0 had drawn an Anchor:

```
$ ./overdraw cmd new 1 2 7 hit 'action "Bot 2"'   # quoted inside one argument
Anchor! Bot 2 is forced to bank.
$ ./overdraw cmd new 1 2 7 hit action Bot 2        # left unquoted
bad target — players still in play: 0, 1, 2
unknown command '2' — type 'help'
```

The UI is not affected by any of this: its action prompt is one button per legal
target, wired to the seat **index**, so a name never has to be typed
(`main.gd:785-792`).

---

## 11. Bot profiles from the CLI

Appendix A says what a profile is and where a seat's profile comes from. This
chapter is the commands that let a running session reach them: one drives a single
seat, one measures two profiles against each other without a game in hand at all,
and one lays out a whole table of them by name.

### 11.1 One seat, this game: `profile <seat> <profile>`

The first slot is the seat argument of `§10`. The second is one of the three profiles
`PROFILE_WORDS` lists (`cli_session.gd:129`), spelled either of the two ways
`_profile_index` reads (`cli_session.gd:1260-1279`): the word, or the single
`PROFILE_LETTERS` letter that maps to that same enum value. So `profile 1 cautious` and
`profile 1 c` store one override, and `matchup`'s two profile slots and `sim`'s seats
slot read the same mapping (`§11.2`, `§11.3`): one vocabulary, three commands. The command stores that pair and
nothing else: a seat index mapped to a profile, in a dict the session holds for the
game in hand (`cli_session.gd:224`, `cli_session.gd:614-615`). It is the only route
off the deterministic rotation of Appendix A.2 that does not need a source change.

The dict is consulted each time a bot is built for a seat
(`cli_session.gd:540`, `cli_session.gd:580-581`), so an override takes hold at that
seat's **next** decision rather than undoing the round already on the table, and the
line it prints says so: seat, new profile, previous profile
(`cli_session.gd:616-617`). `new` empties the dict with the game it belonged to, so
an override cannot leak into the next table (`cli_session.gd:382-384`).

Five refusals, every one of them before anything is stored: no game at all
(`cli_session.gd:594-596`), a missing slot (`cli_session.gd:597-599`), a seat index
off either end (`cli_session.gd:601-603`), a seat that is not a bot, and a word that
names no profile (`cli_session.gd:610-613`).

The human case is a refusal rather than a no-op because there is no bot to drive:
the test is the same `Bot`-prefix rule that already decides who plays a seat
(`cli_session.gd:605-609`, `cli_session.gd:515`). The list a bad index prints is
every seat in play or not, since the command addresses a seat for the rest of the
game and a banked seat is still worth overriding (`_seat_indices()`,
`cli_session.gd:1236-1242`).

### 11.2 Two profiles, no game: `matchup <profileA> <profileB> [--runs] <games> [seed] [csv|jsonl]`

Two profiles, two slots, one spelling each: the words (`reckless`, `balanced`,
`cautious`) or the single `PROFILE_LETTERS` letter that names the same profile, so
`matchup r b 10` is `matchup reckless balanced 10` down to the bytes (see
`_profile_index`, and `§11.1` for why all three commands take both). A letters token of
more than one character (`rb`) is not a profile — that is a whole table in `sim`'s
grammar (`§11.3`) — so it is refused rather than guessed at.

`games` two-seat bot-only games — up to 200 games per command by default, or up to
2000 with the `--runs` flag in the slot in front of the count. The flag takes no
argument of its own: it lifts the ceiling on the number that follows it, it does not
multiply it (`cli_session.gd:734-741`), played out by the same loop `sim` uses
(`cli_session.gd:822-823`) and seeded off a single base the same way
(`cli_session.gd:759`, see Appendix B), so a fixed seed makes the whole report
reproducible and `0` leaves it to the clock. A negative base is refused by the
same usage line instead of played: game *i* gets `base + i`, so a base below zero
crosses the `0` that `start_game` reads as "reseed from the clock"
(`game_state.gd:60`), and the report would print a seed that does not replay it
(`_seed_base`, `cli_session.gd:1308-1317`). A count past the ceiling is refused by
that same line *with the flag named* (`MATCHUP_USAGE`): the bare range no longer says
what to do with the number typed, and the flag lifts the guard without moving the
count, so `--runs 600` is still one number. That line spells the command's whole
grammar — `[--runs]` in front of the count and the export format last, all six slots
that HELP and the README table show — because a refusal naming three of them teaches
the reader to leave two of them out.

Given `csv` or `jsonl` in the last slot the report is followed by the same per-game
tail `sim` writes (`_export_block`): one line per game, header first for csv, and a
`profiles` field naming which side sat in which seat *that* game — the only way to
read a `winner` index back into A or B, since the sides swap. The rows are why the tail
exists: 600 games of one pair are a plottable distribution there, and six lines of
prose otherwise.

The counts are per **side**, never per seat. A is the first profile typed and B the
second (`cli_session.gd:760`), and each game's winner is credited to the side that
held it (`cli_session.gd:789`). That is only fair because the seats move: seat 0 is
round 1's dealer and so takes the first turn (`game_state.gd:78-82`), and
`_matchup_overrides` hands that seat to A on even games and to B on odd ones
(`cli_session.gd:809-815`). An odd number of games leaves A one game up on the
dealer seat, which is why the report prints the split instead of claiming the sides
are even (`cli_session.gd:780`, `cli_session.gd:799-800`).

The head line is `sim`'s, shared through `_summary_line` so a second report cannot
fork the first one's rounding or its guard against a run with nothing completed
(`cli_session.gd:1290-1299`, `cli_session.gd:707-708`); the rest of the block is wins
per side, a count of games that never reached the end, the dealer split and the seed
base. Verified, on a session that then shows its own game untouched:

```
$ ./overdraw cmd "new 1 2 42" "profile 2 reckless" "matchup reckless cautious 4 42" status
Game started: Human 1, Bot 1, Bot 2
  -> Human 1's turn (total 0, round 10, bust risk 9%)
Seat 2 (Bot 2) will play reckless (was cautious) from its next decision.
matchup: 4 games (4 completed), A=reckless vs B=cautious — avg 7.5 rounds, avg 168 pts/player
  A (reckless): 2 wins
  B (cautious): 2 wins
  drawn/unfinished: 0
  seat swap: A dealt 2 games, B dealt 2 (odd games flip the sides)
  seed: 42
--- Round 1 | phase: TURN | deck: 91 left ---
>> [0] Human 1   total=0    in play    round=[10]
   [1] Bot 1     total=0    in play    round=[10]
   [2] Bot 2     total=0    in play    round=[6]
```

A `matchup` typed mid-game is a measurement, not a move: it builds its own tables
and never reads or writes the session's (`cli_session.gd:773-774`), and every
argument it takes comes off the command line, so typing it before `new` works too
(`cli_session.gd:729-739`).

### 11.3 Every seat at once: `sim <games> <bots|rbc> [seed] [csv|jsonl]`

`sim`'s second slot used to be a seat count and nothing else: *N* seats, each on the
deterministic rotation Appendix A.2 gives it (`_bot_for`, `cli_session.gd:582-583`).
It now also takes a **letters token**, one `PROFILE_LETTERS` character per seat —
`r` reckless, `b` balanced, `c` cautious, in `Bot.Profile` order
(`cli_session.gd:145`) — so `sim 300 rrbc 7` measures three profiles against each
other on one table instead of inferring them from seat numbers. The seat count is the
length of the token (`_seats_slot`), which is why a lone `r` is refused: one seat, and
the engine starts at two — the same guard, the same line as an out-of-range count.

The third form is those two glued: a seat count in front of a pattern, `5rb`, and the
pattern **cycles** across the count — seat *i* runs letter *i mod length*, so `5rb` is
`rbrbr` and `2rb` is `rb`. This is the reach a letters token does not have: a pattern
shorter than the table it fills was inexpressible, so `sim 5 rb 6` is two seats and no
count to cycle into. The count goes **first**: a token ending in digits (`rb1`) is a
typo, not a second spelling, and is refused like one. All three forms answer the same
2..8 seat guard, so `1rb` and `9rb` get the plain range line (`cli_session.gd:661-662`).

Two rules of the one-shot splitter make that readable rather than lucky:

* The token has to *reach* the command. `_is_argument` lets `sim`'s open slots take a
  short word that could be a seats slot (`_is_profile_token`, `cli_session.gd:1087`),
  which is deliberately wider than the accepted form (`_is_letters`,
  `cli_session.gd:1165`, and so the letters, integer and glued forms `_seats_slot`
  reads): a typo like `rbx` is then refused by `_cmd_sim` with one usage line naming
  both forms (`cli_session.gd:658-659`), instead of the alternative failure — playing a
  default three-bot table and *then* reporting an unknown command, two answers to one
  command. The shape test, not just the identifier test, is what the glued form needed:
  `5rb` starts with its count, so it is no identifier and a predicate that asked only
  that question would break the line at it. No command word is spelled only of profile
  letters or digits, so this cannot hide the start of the next command, and `sim 3 hit`
  still groups as two commands.
* `ARG_MAX` for `sim` stays 4 (`cli_session.gd:102-103`), because every form of the seats
  slot is **one** word — the seats spelled out, a count alone, or the two glued. Every
  existing `sim` transcript therefore groups, parses and prints exactly as it did;
  `sim 12 rbc 7` and `sim 12 3 7` play the same twelve games and differ only in the
  label of the table line ("3 bots" against "3 bots (rbc)"), and `sim 12 3rbc 7` is
  that same table written with its count in front of the pattern.

The two per-slot bounds are each the reader's and their product is the machine's:
10000 games of 8 seats is eighty thousand games' worth of play in one command
(measured on 4.8, 24000 of them take about 70 s), so `MAX_SEAT_GAMES` caps games ×
seats at 20000 and a bigger ask is refused before the first game, naming the product
and the limit instead of answering `usage:` — every number typed is in range on its
own. `matchup` needs no such rule, because it has no product to get wrong: its ceiling
is 2000 games × 2 seats, inside the same cap.

What each seat actually ran is exported in every row as `profiles`
(`_profile_letters`, `cli_session.gd:1181`, written into the row at
`cli_session.gd:899-907`), including for a plain integer seat count, where it names
the rotation: three bots export `rbc`. The field is never absent and always one letter
per seat, so a reader of a csv file does not have to know which form of the command
produced it, and `matchup`'s alternating `rc`/`cr` column is the same rule, not a new
one.

---

## 12. The menu between runs, and the keyboard

### 12.1 What the menu remembers

The five controls the menu offers — Players, Humans, Seed, Sound and Colorblind — carry
over from one run to the next, in one `ConfigFile` at `user://overdraw.cfg`
(`SETTINGS_PATH`, `main.gd:1181-1182`) whose single `[menu]` section holds exactly those
five keys (`_save_menu_settings()`, `main.gd:1228-1235`). **START is what writes them**
(`main.gd:384`): the values are read into the new game and stored in the same breath,
so the file holds the settings of the last game the player chose to play. What the fifth
one selects is `§13`; here it is only another remembered value.

**No game state lives here.** Not the deck, not a score, not a phase — the engine keeps
its one home in `GameState` (`§1`), and the file is written only by the frontend that
built the menu. Reading it is the mirror of writing it: five controls and nothing else
(`main.gd:1209-1222`), applied at `_ready()` (`main.gd:158-160`, last so a remembered
"sound on" can reach the sound helper built just above it, and a remembered "colorblind
on" can reach the palette before the first table is built). A run that never reaches
START writes nothing.

Three tolerances, because the file sits in the user's own directory where a player, an
editor or a half-finished write can reach it:

* **A first run is unchanged.** With no file at all, every control keeps the value it
  was built with — the defaults of `§1.1`: 3 seats (`main.gd:196`), 1 human, seed 0,
  sound off, the shipped card faces. A file that is present but silent about one of the
  five keys is answered the same way, key by key: what it does say still applies, and
  only the control it does not mention keeps its default.
* **An unusable value is no value.** Out of range clamps to what the control allows: a
  hand-edited `players=99` comes back as the 8 the seat spinner's own limit allows, and
  the human count becomes an option index and is clamped by hand
  (`main.gd:1211-1212`), because `OptionButton.select()` out of range is an engine
  error rather than a no-op — and clamped *before* the index is computed, since
  subtracting one from `INT64_MIN` wraps to the maximum and would land on the far end of
  the list. A value of the wrong type — `seed="abc"` — is dropped in favour of whatever
  the control already shows (`_remembered_int()`, `main.gd:1305-1314`;
  `_remembered_bool()`, `main.gd:1318-1320`), and so is a float too large for an integer
  to hold: `int()` of one wraps to `INT64_MIN` rather than saturating, which a `SpinBox`
  would read as its own minimum.
* **A file not shaped like one is not read.** `_settings_text()` (`main.gd:1252-1280`)
  inspects the text line by line before `ConfigFile` sees it, and answers "no file" for
  anything a `save()` of these five keys could not have produced. That is not caution
  about the data but about the *output*: `ConfigFile.load` prints its own
  `ERROR: ConfigFile parse error …` for a value it cannot lex (a typed-in `seed=nine`),
  and `tools/check.sh` fails a GUI stage on any ERROR line in stderr — so an unreadable
  settings file would otherwise fail a build, or the player's window, instead of
  falling back. One line shape needs the guard rather than the return code, because the
  engine prints before it returns on that too: a quoted value whose closing quote is
  escaped (`seed="abc\"`), a string that never ends (`_quote_is_escaped()`,
  `main.gd:1289-1294`).

**Two settings have a second place they have to agree with.** Neither the mute state of
the sound helper nor the palette a card face is built in lives on the switch itself, so
the remembered value is applied by assigning the control rather than by writing to that
other place: the press handler runs, and the two cannot disagree (`main.gd:1213-1217`,
and the same four lines for Colorblind at `main.gd:1218-1222`).

### 12.2 The keyboard

Two keys act on the table and one on the menu (`_unhandled_input()`,
`main.gd:1349-1368`):

| Key | Table | Menu |
|---|---|---|
| Space | HIT — draw a card | nothing |
| Enter | the one thing the screen is asking for | START, when no game is running |

**Space is never Enter's synonym.** Enter means *continue with what the screen is
already offering*, and in that order: the READY gate, then NEXT ROUND at `ROUND_END`,
then STAY (`_accept_key()`, `main.gd:1374-1386`) — the same three offers `refresh()`
puts on screen, tested against the same controls the mouse uses. Drawing a card is the
one action on the table that cannot be taken back, so it keeps a key of its own.

**Every route goes through a handler, never around one.** Space calls `_on_hit()`, the
function the HIT button is wired to, so the gate test of `§9` (`main.gd:1013-1014`)
answers a key press as it answers a click; Enter banks through `_on_stay()`
(`main.gd:1037-1038`). What that buys is assertible: on a gated frame with the HIT
button's `disabled` flag forced off, Space leaves the deck and the log untouched
(`scripts/tools/ui_smoke.gd`). The UI smoke also fires both keys on the four table
states that matter — a live human turn, `ROUND_END`, a frame whose action button has
been asked for the focus, and behind the gate — and checks the menu's Enter cannot
start a game while the rules card is open.

**A key belongs to whatever has focus — except on the table.** `_key_is_taken()`
(`main.gd:1390-1405`) stands the layer down when the focused control has to answer the
press itself: a visible and enabled `BaseButton`, which fires `pressed` on Space/Enter
and — measured on Godot 4.8 — leaves the key unhandled, so answering it as well would
act twice on one press; or a text field (`LineEdit`, `TextEdit`) that a player may be
typing a seed into. That rule could not stand on the table unmodified, because on the
desktop a click leaves the button it hit focused: a player who drew with HIT and then
pressed Enter, meaning to bank, would find the focused HIT answering with a second
draw. So the table's own four buttons are held out of the focus chain
(`_big_button`, `main.gd:564-577`) and only the keys of this section can act for a
seat. Everything a player types into, and every button that names an opponent rather
than taking a card back (the menu's, and an action-target button), stays focusable and
keeps its own answer to the press. A *disabled* button is deliberately not on that
list: it consumes nothing, so its key comes to this layer, which has no answer for it
while the gate is up. A held key's echoes are dropped with it, so resting on Space
cannot repeat a draw.

---

## 13. Card faces: colour, shape, and the colourblind-safe palette

A card on screen is one `PanelContainer` whose background names its kind, with that
kind's display text painted on top of it, and `make_card_view()` (`main.gd:612-642`) is
the only thing that builds one — the hand area and a rival's row differ in size, not in
palette. Colour therefore carries the whole of what a card *is* until the player reads
the text, which is the part of the UI that an opt-in palette can fix without touching a
rule.

### 13.1 Two palettes, measured against each other

The six faces that ship are `CARD_COLORS` (`main.gd:23-30`). The six the Colorblind
switch selects are `CARD_COLORS_CB` (`main.gd:46-53`): the paper face `#f4f1e6` a
number card has always had, and five of the eight Okabe-Ito colours (Okabe & Ito 2008),
the qualitative set designed to stay separated for the two common red-green
deficiencies. Three of that set go unused because this palette has six faces and not
nine.

The claim is measured, not quoted. Pushing each face through the Vienot, Brettel &
Mollon 1999 dichromacy transforms and scoring the closest pair of the six in CIE76
`delta-E` (`tests/test_ui_colorblind.gd` runs the same maths in GDScript, on the same
two transforms):

| Palette | worst pair, protanopia | worst pair, deuteranopia |
|---|---:|---:|
| `CARD_COLORS`, the default | 12.0 | 2.2 |
| `CARD_COLORS_CB`, the safe set | 24.8 | 24.9 |

Both rows' worst pair is the same two kinds — the bonus against the multiplier — and
that pair is the defect this section exists for: `#5b8dd9` and `#9b6dd9` are one colour
to a deuteranope, and a `delta-E` of about 10 is already "roughly the same colour". A
face that separates from its neighbours is only half of readable, so the ink on it is
chosen too: `_card_ink()` (`main.gd:650-653`) answers white for the one safe face dark
text cannot survive (`#0072B2`, 3.2:1 against 5.2:1) and dark `#1b1e2b` for the rest,
which leaves every face above the 3:1 large-text floor, and the paper and yellow faces
above 12:1.

### 13.2 A shape per kind, so colour is never the whole cue

While the safe palette is in use, `make_card_view()` adds one `CardKindMark` overlay to
each face its kind names in `CARD_MARKS` (`main.gd:60-66`, attached at
`main.gd:635-639`): triangle for a bonus, diamond for the multiplier, square for an
Anchor, disc for a Squall, cross for a Parachute. All five `Shape` values are used
(`card_kind_mark.gd:22`), so five kinds get five different shapes, and the sixth kind is
absent from the dict on purpose — a number card's face is its digits, so a plain face is
what marks it.

The mark is drawn rather than typeset: `Font.has_char` is false for ▲, ◆ and ● in the
font Godot 4.8 builds in (measured), so a text glyph would render as a missing-glyph box
wherever no symbol font is installed — the Web export included. `CardKindMark._draw()`
(`card_kind_mark.gd:35-55`) hangs the shape off the top-right corner of the node's own
rect, which the container sizes to the panel, so a mark follows a card widened to fit
"Parachute"; it fills with the same ink as the text beside it, and ignores the mouse
(`card_kind_mark.gd:31-32`) so the face's own tooltip still reaches the pointer.

### 13.3 What the switch is, and what it leaves alone

The Colorblind row is the menu's fifth control (`main.gd:208-209`), built unchecked
(`_colorblind_toggle()`, `main.gd:361-365`) and wired to `_on_colorblind_toggled()`
(`main.gd:371-374`), which sets the flag and, if a game is standing, calls `refresh()`.
That is the whole mechanism: `refresh()` rebuilds every face through `make_card_view()`,
so the table already on screen changes under the player's hand and a turn in progress is
never left in the palette the player just opted out of. The flag is read in one place,
`main.gd:615`, and the switch's value is written as the `colorblind` key (`main.gd:1234`)
and read back through the same handler a press takes (`main.gd:1218-1222`) — `§12.1` is
the file those two lines live in.

**Off is the shipped UI.** With the switch off, a card view is the panel and the label
it has always been, in the colours it has always had: no marker node exists, no face is
remapped, and the palette is not consulted at all. What the safe palette reaches is the
card face — not the buttons, which each say their own job in their label ("HIT (draw)",
"STAY (bank)", READY, NEXT ROUND) and keep the colours of `_big_button()`
(`main.gd:548-551`), and not the log, the titles or the pass banner, which are text.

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
(`cli_session.gd:558-562`). Bots use the same rule for Anchor and Squall.

**Seat assignment:** the CLI gives seats a deterministic rotation of the three
profiles — seat `i` gets `RECKLESS, BALANCED, CAUTIOUS` cyclically
(`cli_session.gd:582-583`) — and one seat's profile can be overridden for the
game in hand, which `_bot_for` then prefers over the rotation
(`cli_session.gd:580-581`, see §11).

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
  meaningful, and what lets an agent replay a transcript — the commands to do it
  with, and the proof that they hold, are in `Appendix C`.
- **Nothing else varies the game.** Bust probability and projected score are
  computed from state only (`game_state.gd:321-333`); the 500-line log cap is
  cosmetic; and no rule reads wall-clock time, seat names, or display state.
- **`sim` batching:** `_cmd_sim` derives one `base` per run — the given seed, or
  the clock when seed `0` was asked for (`_seed_base`, `cli_session.gd:1308-1317`)
  — and seeds game *i* with `base + i` (`cli_session.gd:677`, `cli_session.gd:688`).
  So the games in one `sim` run always differ, and a **positive** seed base makes
  the whole batch reproducible while `0` stays random per run. A **negative** base
  is refused by the usage check instead (`cli_session.gd:661-663`, and the same rule
  in `_cmd_matchup`, `cli_session.gd:740-741`): counting up from below zero crosses the
  `0` above, so such a run prints one seed and replays another. Earlier builds
  passed `0` straight through, which reseeded from the clock per game and made a run
  collapse onto one deal (fixed in `1f9bc26`; the balance-sweep note records the old
  artifact).

## Appendix C — Replaying a game

There is no `replay` command and none is needed. Appendix B makes a game a
function of one integer plus the decisions taken in it, so **replaying a game
means running the same command with the same seed** — and a transcript in which
every decision came from the bot is self-contained, because the bot is a pure
function of that same state (`Appendix A`).

**One whole game.** Run the game and its play-out as one command line:

```
./overdraw cmd "new 1 2 12345" autoall
```

`new` refuses a 0-human table (`cli_session.gd:371-376`), so an all-bot game is
either `sim` or — as here — one human seat that `autoall` plays for: `autoall` is
`auto` with the stop-at-a-human test switched off (`cli_session.gd:344-345`,
`cli_session.gd:506-517`) and it carries the round boundary too
(`cli_session.gd:521-524`), so the game runs to its end without input. The
transcript says who drove each seat: `[bot]` prefixes every seat the bot played,
the human seat included (`cli_session.gd:541-549`), and the last line is the win
(`cli_session.gd:529-532`). Verified on Godot 4.8, seed 12345 — the first three
lines of the game and the last three, out of 99 lines of stdout; the first eight
are the engine's own banner and the CLI's `BANNER` (`cli_session.gd:36`), and
the game's first line is what `new` emits (`cli_session.gd:385-388`):

```
Game started: Human 1, Bot 1, Bot 2
  -> Human 1's turn (total 0, round 10, bust risk 10%)
[bot] Human 1 drew 12
…
[bot] Bot 2 drew 10
[bot] Bot 2 stays with 34
*** Human 1 WINS with 209! ***
```

**Reproducibility, proven rather than asserted.** That command was run three times
in a row and the outputs compared byte for byte: `cmp` reported no difference
(99 lines each, md5 `b9eed9c676491c8db3f01f9080985418`). A piped REPL session of
the same two commands reproduces itself exactly too; it differs from the one-shot
form only by the echoed prompt line a REPL prints before each command it runs
(`echo()`, `cli_session.gd:304-307`), so compare transcripts recorded in the same
mode.

**One game out of a batch.** `sim <games> <bots|rbc> <seed> [csv|jsonl]` seeds game
*g* with `base + g` (`cli_session.gd:677`, `cli_session.gd:683-693`) and, when an
export word is given, writes the seed it used and the profile each seat ran into that
game's row (`cli_session.gd:899-907`) — so any row is re-runnable on its own.
Verified: the third row of `sim 5 4 777 csv` is `779,3,7,143,125,101,205,rbcr`, and
`sim 1 4 779 csv` prints that same row; two runs of the 5-game batch are
byte-identical. `matchup` writes the same rows for its two seats (see `§11.2`).

**A game that was never seeded.** `seed 0` takes the wall clock
(`game_state.gd:60`), but the seed actually used is written into the log the
moment the game starts (`game_state.gd:64`) and the log is a command away: `new
1 2 0` followed by `log 30` prints, e.g., `New game: Human 1, Bot 1, Bot 2 (seed
1798618001)` (`cli_session.gd:939-946`) — and that seed then replays the deal.
The GUI is the same story: its seed field takes `0` for random (`main.gd:202-203`)
and passes it straight to the engine (`main.gd:386-389`), whose log line names the
seed that was actually used. The field opens on whatever the menu was last set to
(`§12.1`), so a GUI game meant to be replayed starts by typing the number in rather
than leaving what the run found there. What a seed does **not** replay is a human's
decisions — a hotseat or CLI-human game re-deals identically but the play is
whatever the players choose, so only `autoall` and `sim` transcripts are complete
records.
