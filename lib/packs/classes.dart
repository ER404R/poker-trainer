/// Stable order for storage, rank-distance ties and the range axes.
const ranks = 'AKQJT98765432';
const suits = '♠♥♦♣';

final handNames = List<String>.unmodifiable([
  for (var i = 0; i < ranks.length; ++i)
    for (var j = 0; j < ranks.length; ++j)
      if (i == j)
        '${ranks[i]}${ranks[j]}'
      else if (i < j)
        '${ranks[i]}${ranks[j]}s'
      else
        '${ranks[j]}${ranks[i]}o',
]);

/// Enumerate each legal two-card holding exactly once. Pair suit order is
/// canonical; the ranks in a non-pair already determine the card order.
List<(String, String)> holdings(String name, {Set<String> blocked = const {}}) {
  if (!handNames.contains(name)) throw ArgumentError.value(name);
  return [
    for (var i = 0; i < suits.length; i++)
      for (var j = 0; j < suits.length; j++)
        if (name.length == 2 ? i < j : (name[2] == 's') == (i == j))
          if (!blocked.contains(name[0] + suits[i]) &&
              !blocked.contains(name[1] + suits[j]))
            (name[0] + suits[i], name[1] + suits[j]),
  ];
}

int comboCount(String name) => name.length == 2
    ? 6
    : name[2] == 's'
    ? 4
    : 12;

String handFamily(String name) {
  if (name.length == 2) return 'Pairs';
  if (name[0] == 'A') return name[2] == 's' ? 'Suited aces' : 'Offsuit aces';
  return name[2] == 's' ? 'Other suited' : 'Other offsuit';
}
