enum Mode {
  learn,
  drill,
  test,
  boundary,
  frequency,
  rng,
  diagnostic,
  daily,
  repair,
  contrast,
  checkpoint;

  bool get assessment =>
      this == test || this == diagnostic || this == checkpoint;
  String get title => switch (this) {
    rng => 'RNG execution',
    frequency => 'Frequency estimate',
    diagnostic => 'Baseline',
    _ => name[0].toUpperCase() + name.substring(1),
  };
}

typedef Json = Map<String, dynamic>;

String dayOf(DateTime local) => local.toIso8601String().substring(0, 10);

class Prompt {
  const Prompt({
    required this.node,
    required this.hand,
    required this.first,
    required this.second,
    required this.ticket,
    required this.mode,
    required this.reason,
  });
  final String node, hand, first, second, reason;
  final int ticket;
  final Mode mode;

  String get key => '$node/$hand';
  Json toJson() => {
    'node': node,
    'hand': hand,
    'first': first,
    'second': second,
    'ticket': ticket,
    'mode': mode.name,
    'reason': reason,
  };
  factory Prompt.fromJson(Json json) => Prompt(
    node: json['node'],
    hand: json['hand'],
    first: json['first'],
    second: json['second'],
    ticket: json['ticket'],
    mode: Mode.values.byName(json['mode']),
    reason: json['reason'],
  );
}

class Attempt {
  const Attempt({
    this.choice,
    this.split,
    this.sure,
    this.assisted = false,
    this.status = 'answered',
    this.note = '',
    this.bookmarked = false,
    this.date = '',
    this.utcMs = 0,
  });
  final int? choice;
  final List<double>? split;
  final bool? sure;
  final bool assisted, bookmarked;
  final String status, note, date;
  final int utcMs;

  Json toJson() => {
    'choice': choice,
    'split': split,
    'sure': sure,
    'assisted': assisted,
    'status': status,
    'note': note,
    'bookmarked': bookmarked,
    'date': date,
    'utcMs': utcMs,
  };
  factory Attempt.fromJson(Json json) => Attempt(
    choice: json['choice'],
    split: (json['split'] as List?)?.cast<double>(),
    sure: json['sure'],
    assisted: json['assisted'],
    status: json['status'],
    note: json['note'],
    bookmarked: json['bookmarked'],
    date: json['date'],
    utcMs: json['utcMs'],
  );
}

class Run {
  const Run({
    required this.id,
    required this.profile,
    required this.seed,
    required this.started,
    required this.mode,
    required this.prompts,
    required this.answers,
    required this.index,
    required this.finished,
    this.seconds = 0,
    this.remaining = 0,
    this.unlimited = false,
    this.filters = const {},
    this.version = 1,
  });
  final int id, seed, index, seconds, remaining, version;
  final String profile;
  final Mode mode;
  final DateTime started;
  final bool finished, unlimited;
  final List<Prompt> prompts;
  final List<Attempt> answers;
  final Json filters;
  bool get feedback => !finished && index < answers.length;
  Prompt get current => prompts[index];
}
