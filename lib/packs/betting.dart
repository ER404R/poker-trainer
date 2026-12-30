/// Pure Dart preflop betting replay and position order (spec §3, §7, §10).
///
/// All monetary amounts are thousandths of a BB (Mbb). Blinds are 0.5/1 BB
/// with no antes or straddles. Blinds post implicitly before any action:
/// SB 500, BB 1000. Seats are always in preflop action order (spec §3),
/// starting with the first player after the BB. Stacks are 100 or 200 BB.
library;

/// SB and BB contributions in Mbb (blinds 0.5/1 BB).
const int sbMbb = 500;
const int bbMbb = 1000;

/// Opening raise size: raise **to** 3 BB total including blinds.
const int openToMbb = 3000;

/// Legal symmetric stacks in Mbb (100 BB, 200 BB). No interpolation.
const List<int> kStacksMbb = <int>[100000, 200000];

const List<String> _scenarioList = <String>[
  'RFI',
  'Facing open',
  'Facing 3-bet',
  'Open + call',
  'Squeeze response',
  'Cold 4-bet',
  'Facing 4-bet',
  'Facing 5-bet',
  'All-in',
  'Blind option',
];

/// The ten scenario labels (spec §3). Public, const and stable.
const List<String> scenarios = _scenarioList;

/// Raw action ids accepted in history triples and node action lists.
const Set<String> kActionIds = <String>{
  'fold',
  'check',
  'call',
  'complete',
  'raise',
  'allIn',
};

/// Preflop action order for [count] seats (4–9), per spec §3.
///
/// 4: CO, BTN, SB, BB. 5 prepends HJ, 6 prepends UTG, 7 is UTG, LJ, HJ…
/// 8 renames the first seat to UTG and prepends UTG+1, 9 adds UTG+2.
/// Throws [FormatException] for counts outside 4–9.
List<String> seatsFor(int count) {
  switch (count) {
    case 4:
      return const <String>['CO', 'BTN', 'SB', 'BB'];
    case 5:
      return const <String>['HJ', 'CO', 'BTN', 'SB', 'BB'];
    case 6:
      return const <String>['UTG', 'HJ', 'CO', 'BTN', 'SB', 'BB'];
    case 7:
      return const <String>['UTG', 'LJ', 'HJ', 'CO', 'BTN', 'SB', 'BB'];
    case 8:
      return const <String>[
        'UTG',
        'UTG+1',
        'LJ',
        'HJ',
        'CO',
        'BTN',
        'SB',
        'BB',
      ];
    case 9:
      return const <String>[
        'UTG',
        'UTG+1',
        'UTG+2',
        'LJ',
        'HJ',
        'CO',
        'BTN',
        'SB',
        'BB',
      ];
    default:
      throw FormatException('seat count must be 4..9, got $count', 'seats');
  }
}

/// Replay state at a decision node.
///
/// [contributions] totals per seat after blinds and all history actions.
/// [folded] seats that folded. [pending] seats still to act, rotated to
/// start with [actor]. Amounts are Mbb; [potMbb] is the total pot,
/// [callMbb] what the actor owes, [lastRaiseMbb] the increment of the last
/// full raise (0 when none; preserved across short shoves).
class BettingState {
  const BettingState({
    required this.actor,
    required this.contributions,
    required this.folded,
    required this.pending,
    required this.potMbb,
    required this.callMbb,
    required this.lastRaiseMbb,
    required this.scenario,
  });

  /// The ten scenario labels (spec §3). Public, const and stable.
  static const List<String> scenarios = _scenarioList;

  final String actor;
  final Map<String, int> contributions;
  final Set<String> folded;
  final List<String> pending;
  final int potMbb;
  final int callMbb;
  final int lastRaiseMbb;
  final String scenario;

  /// Replay [history] from the blinds and return the state at the decision
  /// node for [actor], validating the full profile (spec §3, §7).
  static BettingState replay({
    required List<String> seats,
    required int stackMbb,
    required List<(String, String, int)> history,
    required String actor,
    required List<(String, int?)> actions,
  }) => _replay(
    seats: seats,
    stackMbb: stackMbb,
    history: history,
    actor: actor,
    actions: actions,
  );
}

/// Top-level entry point; identical to [BettingState.replay].
BettingState replay({
  required List<String> seats,
  required int stackMbb,
  required List<(String, String, int)> history,
  required String actor,
  required List<(String, int?)> actions,
}) => _replay(
  seats: seats,
  stackMbb: stackMbb,
  history: history,
  actor: actor,
  actions: actions,
);

String? _nextActor(
  List<String> seats,
  Set<String> folded,
  Map<String, int> contributions,
  int stackMbb,
  String after,
) {
  final n = seats.length;
  final from = seats.indexOf(after);
  for (var step = 1; step <= n; step++) {
    final s = seats[(from + step) % n];
    if (!folded.contains(s) && contributions[s]! < stackMbb) return s;
  }
  return null;
}

BettingState _replay({
  required List<String> seats,
  required int stackMbb,
  required List<(String, String, int)> history,
  required String actor,
  required List<(String, int?)> actions,
}) {
  // --- profile -------------------------------------------------------------
  if (seats.length < 4 || seats.length > 9) {
    throw FormatException(
      'seat count must be 4..9, got ${seats.length}',
      'seats',
    );
  }
  final canonical = seatsFor(seats.length);
  for (var i = 0; i < seats.length; i++) {
    if (seats[i] != canonical[i]) {
      throw FormatException(
        'seats must be the exact preflop order $canonical',
        'seats',
      );
    }
  }
  if (!seats.contains(actor)) {
    throw FormatException('unknown actor $actor', 'actor');
  }
  if (!kStacksMbb.contains(stackMbb)) {
    throw FormatException(
      'stackMbb must be 100000 or 200000, got $stackMbb',
      'stackMbb',
    );
  }

  final sbSeat = seats[seats.length - 2];
  final bbSeat = seats[seats.length - 1];
  final contributions = <String, int>{for (final s in seats) s: 0};
  contributions[sbSeat] = sbMbb;
  contributions[bbSeat] = bbMbb;
  final folded = <String>{};
  final entrants = <String>{}; // voluntary participants (call/raise/complete)
  final lastAct = <String, int>{};
  var maxC = bbMbb;
  var lastRaise = 0; // increment of the last full raise, 0 when none
  var raises = 0;
  var calls = 0;
  var callBeforeRaise = false; // a caller existed before some raise
  var lastRaiseIdx = -1;
  var expected = seats[0];

  bool closed() {
    if (seats.length - folded.length < 2) return true;
    for (final s in seats) {
      if (folded.contains(s) || contributions[s]! >= stackMbb) continue;
      final a = lastAct[s];
      if (a == null || a < lastRaiseIdx || contributions[s]! != maxC) {
        return false;
      }
    }
    return true;
  }

  void join(String seat, String path) {
    if (!entrants.contains(seat) && entrants.length >= 3) {
      throw FormatException(
        'fourth voluntary participant $seat (max three)',
        path,
      );
    }
    entrants.add(seat);
  }

  for (var i = 0; i < history.length; i++) {
    final (seat, action, target) = history[i];
    final path = 'history[$i]';
    if (!seats.contains(seat)) {
      throw FormatException('unknown seat $seat', path);
    }
    if (!kActionIds.contains(action)) {
      throw FormatException('unknown action $action', path);
    }
    if (folded.contains(seat)) {
      throw FormatException('seat $seat already folded', path);
    }
    if (seat != expected) {
      throw FormatException(
        'out of turn: $seat acts when $expected is next',
        path,
      );
    }
    if (contributions[seat]! >= stackMbb) {
      throw FormatException('seat $seat is already all-in', path);
    }
    if (closed()) {
      throw FormatException('betting is closed; history continues', path);
    }
    switch (action) {
      case 'fold':
        if (target != 0) {
          throw FormatException('fold must have target 0', path);
        }
        folded.add(seat);
      case 'check':
        if (target != 0) {
          throw FormatException('check must have target 0', path);
        }
        if (contributions[seat]! != maxC) {
          throw FormatException('check with an amount to call', path);
        }
      case 'call':
        if (contributions[seat]! >= maxC || target != maxC) {
          throw FormatException(
            'call must target the current bet ($maxC)',
            path,
          );
        }
        if (raises == 0 && seat != sbSeat) {
          throw FormatException('no limp: only the SB may complete', path);
        }
        join(seat, path);
        contributions[seat] = target;
        calls++;
      case 'complete':
        if (seat != sbSeat || raises != 0) {
          throw FormatException(
            'complete is the SB completion of an unopened pot only',
            path,
          );
        }
        if (contributions[seat]! >= maxC || target != maxC) {
          throw FormatException('completion must target $maxC', path);
        }
        join(seat, path);
        contributions[seat] = target;
        calls++;
      case 'raise':
        if (target <= maxC || target > stackMbb) {
          throw FormatException(
            'raise target must exceed $maxC and cap at the stack',
            path,
          );
        }
        if (raises == 0 && target != openToMbb) {
          throw FormatException(
            'the opening raise must be to $openToMbb',
            path,
          );
        }
        final inc = target - maxC;
        if (target != stackMbb && lastRaise > 0 && inc < lastRaise) {
          throw FormatException(
            'raise of $inc is below the minimum raise $lastRaise',
            path,
          );
        }
        if (calls > 0) callBeforeRaise = true;
        join(seat, path);
        contributions[seat] = target;
        maxC = target;
        if (inc >= lastRaise) {
          lastRaise = inc;
          raises++;
          lastRaiseIdx = i;
        }
      case 'allIn':
        if (raises == 0) {
          throw FormatException(
            'no all-in before an open (no all-in RFI)',
            path,
          );
        }
        if (target != stackMbb) {
          throw FormatException(
            'all-in must target the full stack $stackMbb',
            path,
          );
        }
        final inc = stackMbb - maxC;
        if (calls > 0) callBeforeRaise = true;
        join(seat, path);
        contributions[seat] = stackMbb;
        if (inc >= lastRaise) {
          lastRaise = inc;
          raises++;
          lastRaiseIdx = i;
        }
        maxC = stackMbb;
    }
    lastAct[seat] = i;
    final next = _nextActor(seats, folded, contributions, stackMbb, seat);
    if (next == null) {
      throw FormatException('history continues past the end of betting', path);
    }
    expected = next;
  }

  if (actor != expected) {
    throw FormatException(
      'actor $actor is not next to act ($expected is)',
      'actor',
    );
  }
  if (closed() ||
      lastAct.containsKey(actor) &&
          lastAct[actor]! >= lastRaiseIdx &&
          contributions[actor]! == maxC) {
    throw FormatException(
      'betting is closed; no decision remains for $actor',
      'actor',
    );
  }

  final potMbb = contributions.values.fold(0, (a, b) => a + b);
  final callMbb = maxC - contributions[actor]!;

  // Pending: live, unresolved seats, rotated to start with the actor.
  final pendingSet = <String>{
    for (final s in seats)
      if (!folded.contains(s) &&
          contributions[s]! < stackMbb &&
          !(lastAct.containsKey(s) &&
              lastAct[s]! >= lastRaiseIdx &&
              contributions[s]! == maxC))
        s,
  };
  final pending = <String>[];
  var cur = actor;
  for (var k = 0; k < seats.length; k++) {
    if (pendingSet.remove(cur)) pending.add(cur);
    cur = seats[(seats.indexOf(cur) + 1) % seats.length];
  }

  // Scenario: any prior all-in dominates; otherwise raise/call structure.
  final anyAllIn = seats.any((s) => contributions[s]! == stackMbb);
  final String scenario;
  if (anyAllIn) {
    scenario = 'All-in';
  } else {
    switch (raises) {
      case 0:
        scenario = (calls >= 1 && actor == bbSeat) ? 'Blind option' : 'RFI';
      case 1:
        scenario = calls >= 1 ? 'Open + call' : 'Facing open';
      case 2:
        if (!entrants.contains(actor)) {
          scenario = 'Cold 4-bet';
        } else if (callBeforeRaise) {
          scenario = 'Squeeze response';
        } else {
          scenario = 'Facing 3-bet';
        }
      case 3:
        scenario = 'Facing 4-bet';
      default:
        scenario = 'Facing 5-bet';
    }
  }

  // --- modeled choices at the node -----------------------------------------
  final seen = <String>{};
  for (var i = 0; i < actions.length; i++) {
    final (id, toMbb) = actions[i];
    final path = 'actions[$i]';
    if (!kActionIds.contains(id)) {
      throw FormatException('unknown action $id', path);
    }
    final String key;
    switch (id) {
      case 'fold':
        if (toMbb != null) {
          throw FormatException('fold takes no size', path);
        }
        key = 'fold';
      case 'check':
        if (toMbb != null) {
          throw FormatException('check takes no size', path);
        }
        if (callMbb > 0) {
          throw FormatException('check with an amount to call', path);
        }
        key = 'check';
      case 'call':
        if (callMbb <= 0) {
          throw FormatException('nothing to call', path);
        }
        if (raises == 0 && actor != sbSeat) {
          throw FormatException('no limp: only the SB may complete', path);
        }
        if (toMbb != null && toMbb != maxC) {
          throw FormatException('call must target $maxC', path);
        }
        join(actor, path);
        // A call that costs the whole stack is the all-in choice.
        key = maxC == stackMbb ? 'allIn' : 'call:$maxC';
      case 'complete':
        if (actor != sbSeat || raises != 0) {
          throw FormatException(
            'complete is the SB completion of an unopened pot only',
            path,
          );
        }
        if (callMbb <= 0) {
          throw FormatException('nothing to complete', path);
        }
        if (toMbb != null && toMbb != maxC) {
          throw FormatException('completion must target $maxC', path);
        }
        join(actor, path);
        key = 'call:$maxC';
      case 'raise':
        if (toMbb == null) {
          throw FormatException('raise requires toMbb', path);
        }
        if (toMbb <= maxC || toMbb > stackMbb) {
          throw FormatException(
            'raise target must exceed $maxC and cap at the stack',
            path,
          );
        }
        if (raises == 0 && toMbb != openToMbb) {
          throw FormatException(
            'the opening raise must be to $openToMbb',
            path,
          );
        }
        if (toMbb != stackMbb && lastRaise > 0 && toMbb - maxC < lastRaise) {
          throw FormatException(
            'raise below the minimum raise $lastRaise',
            path,
          );
        }
        join(actor, path);
        // A raise to the full stack is the all-in choice.
        key = toMbb == stackMbb ? 'allIn' : 'raise:$toMbb';
      default:
        // allIn
        if (raises == 0) {
          throw FormatException(
            'no all-in before an open (no all-in RFI)',
            path,
          );
        }
        if (toMbb != null && toMbb != stackMbb) {
          throw FormatException(
            'all-in must target the full stack $stackMbb',
            path,
          );
        }
        join(actor, path);
        key = 'allIn';
    }
    if (!seen.add(key)) {
      throw FormatException('duplicate effective choice for $id', path);
    }
  }

  return BettingState(
    actor: actor,
    contributions: contributions,
    folded: folded,
    pending: pending,
    potMbb: potMbb,
    callMbb: callMbb,
    lastRaiseMbb: lastRaise,
    scenario: scenario,
  );
}
