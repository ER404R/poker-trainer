# Postflop drill screen — merged design review

Scope: the in-game drill screen on mobile only (360×800 dp portrait, up to
1.4× text scale). Two independent reviews (UI/visual and UX/interaction) were
merged below; duplicates are consolidated. Sources: **UI** = visual reviewer,
**UX** = interaction reviewer, **both** = flagged independently (higher
confidence). Files: `lib/postflop/page.dart`, `lib/postflop/ui_table.dart`.

Context spot that triggered the review: UTG opens, BTN calls; flop UTG checks,
BTN bets 33% pot, UTG raises — "hard to determine the situation, text too
small".

## P0 — the "hard to tell the situation" complaint

1. **both — Action history is the smallest, dimmest text on the screen.**
   `ui_table.dart:166-170` joins the whole flop line at fontSize 12 in muted
   gray, centered; on 360 dp it wraps into 2–3 tiny gray lines.
   Fix: make it the hero element — one action per line (chips), 14–15 dp,
   `onSurface`, last action emphasized, actors color-coded.
2. **UI — Inverted hierarchy: the preflop caption dominates the flop action.**
   "UTG opened 3 BB · BTN called" is 16 dp w800 white (`ui_table.dart:138-141`)
   while the current-street line is 12 dp muted.
   Fix: demote the caption to 12–13 dp muted (context, not the decision);
   promote the history per item 1.
3. **UX — No "you to act" cue near the action buttons.** The buttons are the
   whole question on a phone; the acting player must be inferred from the
   history above the fold (`page.dart:873-896`).
   Fix: "You to act" chip beside the facing chip, highlight the acting seat,
   one line above the buttons.

## P1 — Major

4. **both — Fixed 168 dp felt with hardcoded sizes breaks at 1.4× text scale.**
   Seat labels 15→21 dp, stacks 12→16.8 dp, pot centered, inside a fixed-height
   Stack (`ui_table.dart:172-211, 265-268`); overlap/clipping risk on 360 dp.
   The preflop table already derives heights from `textScaler`
   (`study/table_view.dart:55-56`).
   Fix: derive felt height from scaled content (LayoutBuilder) and scale pot /
   stack fonts via `textScaler`.
5. **UX + UI — Three conflicting labels for the same players.** History says
   "UTG/BTN", felt says "You/BTN", chip says "You: UTG · OOP"; hero seat shows
   "You" while the opponent seat shows "BTN" (`ui_table.dart:139-146, 166-170,
   197`).
   Fix: one representation — seats "UTG · You" style; history uses "You" for
   hero actions; position shown on both seats.
6. **UI — Stack sizes are 12 dp white70 on busy felt** (`ui_table.dart:265-268`)
   although stack-vs-pot (SPR) is decision-critical.
   Fix: ≥13–14 dp solid white, pill treatment like the preflop "To call" chip.
7. **both — `FittedBox(scaleDown)` shrinks button labels at large text scale.**
   Action/question buttons `page.dart:572, 632, 868, 889-892, 923`: a scaled
   label renders visually smaller at 1.4× than at 1.0×, defeating the setting
   on the primary tap targets.
   Fix: drop `FittedBox`, allow 1–2 wrapped lines, keep ≥48 dp height;
   shorten option labels ("Bet 33%", "Raise to 66 BB", add BB units in
   `data.dart:61-71`); full-width rows or a 2×2 grid for sizing options.
8. **UX — Above-the-fold overflow at 1.4×.** Header Wrap plus advanced
   question cards push the spot below the fold while answering
   (`page.dart:426-489`).
   Fix: keep history + board + pot above the question cards; make advanced
   questions collapsible.
9. **UX — Verdict never explains the accept/reject rule.** "Correct/Not quite"
   alone (`data.dart:181-184`, `page.dart:664-669`); accepted non-best plays
   and near misses are opaque.
   Fix: banner states the reason — "Accepted: within 1% pot of best EV" /
   "Rejected: costs 1.8% pot, 12% frequency".
10. **UX — Range-mode questions don't say whose range.** "How often does the
    range Fold?" (`page.dart:499-517`).
    Fix: seat-based phrasing — "How often does UTG fold here?", "Most frequent
    size when UTG raises?".
11. **UX — Range reveal doesn't mark the user's answer.** `_chosen = -1`,
    `best = -1` (`page.dart:685-721`): no highlight of the picked band/size,
    no per-question breakdown.
    Fix: highlight the chosen band/size with the true value beside it; name
    which question failed.

## P2 — Minor

12. **UI + UX — Facing chip: small, reflowing, heuristic.** 12 dp inside a
    `Wrap` that reflows with the caption (`ui_table.dart:132-154, 273-285`);
    `actions.length == 2` can mislabel and omits the amount.
    Fix: own row, ≥13–14 dp w800; derive from the last history action; show
    "Facing BTN's raise to 66".
13. **UI — Reveal stats and question notes too small/low-contrast.** "Best"
    tag 11 dp; notes 12 dp white60 (`page.dart:552-555, 612-615, 794-810`).
    Fix: 12–13 dp w800; 13 dp `onSurfaceVariant` (#B5C3CE).
14. **UI — Opponent accent diverges from the preflop drill.** Amber #F2B33D
    here vs `kOpponentAccent` #FFCE80 in `study/table_view.dart:18`.
    Fix: reuse `kOpponentAccent` for seat border/label.
15. **UX — Deal failure shows a raw Dart exception and ejects to setup**
    (`page.dart:131-137`).
    Fix: plain-language message + Retry in place.
16. **UX — Single-tap scoring, no undo** (`page.dart:878-893`): a mis-tap on
    the 52 dp button instantly grades and records the streak.
    Fix: tap selects, confirm submits; or a short undo window.

## Suggested order

Items 1–3 plus 5 resolve the complaint directly; 4, 7, 8 are phone-scale
safety; 9–11 feedback clarity; 12–16 polish.