import 'dart:convert';
import 'dart:math';

import '../tactics/game_ids.dart';

String playerId() =>
    '${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}-${Random.secure().nextInt(1 << 32).toRadixString(36)}';

/// A FIDE ID as a header or a record writes it; null when there is none,
/// which some files and databases write as 0.
int? fideIdOf(Object? written) =>
    switch (int.tryParse('${written ?? ''}'.trim())) {
      final id? when id > 0 => id,
      _ => null,
    };

/// A study linked to a person, or one chapter of it; [at] is where the link
/// is in the person's `studies`.
typedef StudyLink = ({String path, String? chapter, int at});

/// The shared directory format, including fields written by other app versions.
/// Edits replace only the explicitly changed fields. A field holding a value
/// of the wrong type — hand edited, or written by another tool — reads as
/// absent and is kept as it is; [unreadFields] names it for the log.
final class Player {
  Player(Map<String, Object?> fields) : fields = Map.unmodifiable(fields);
  final Map<String, Object?> fields;
  String get id => fields['id'] as String;
  String get name => _string(fields['name']) ?? '';
  String text(String key) => fields[key]?.toString() ?? '';
  List<String> strings(String key) => switch (fields[key]) {
    final List list => list.whereType<String>().toList(),
    _ => const [],
  };

  /// The studies linked to the person. A link without a path is left out; a
  /// chapter that is not text reads as the whole study.
  List<StudyLink> get studies => [
    if (fields['studies'] case final List links)
      for (final (at, link) in links.indexed)
        if (link case final Map map
            when map['path'] is String && map['path'] != '')
          (
            path: map['path'] as String,
            chapter: _string(map['chapter']),
            at: at,
          ),
  ];

  /// This person with [path] linked; whatever `studies` held is kept.
  Player withStudy(String path) => edited({
    'studies': [
      ..._kept(fields['studies']),
      {'path': path},
    ],
  });

  /// This person with [added] in the list field [key]. Whatever [key] held
  /// is kept: a value that is not a list stays as one entry, and entries
  /// that are not text stay too.
  Player withStrings(String key, Iterable<String> added) {
    final kept = _kept(fields[key]);
    return edited({
      key: [
        ...kept,
        for (final text in {...added})
          if (!kept.contains(text)) text,
      ],
    });
  }

  /// This person without [link]; every other entry is kept as it was.
  Player withoutStudy(StudyLink link) => edited({
    'studies': [
      for (final (at, other) in _kept(fields['studies']).indexed)
        if (at != link.at) other,
    ],
  });

  /// This person without [gone] in the list field [key]; every other entry is
  /// kept as it was.
  Player withoutStrings(String key, Iterable<String> gone) => edited({
    key: [
      for (final entry in _kept(fields[key]))
        if (!gone.contains(entry)) entry,
    ],
  });

  /// The fields that hold a value of a type this app does not read them as,
  /// so read as absent.
  List<String> get unreadFields => [
    for (final key in const [
      'aliases',
      'pgn_files',
      'dismissed_findings',
      'studies',
    ])
      if (fields[key] case final value? when value is! List) key,
    if (fields['studies'] case final List links)
      for (final (at, link) in links.indexed)
        if (link is! Map || link['path'] is! String)
          'studies[$at]'
        else if (link['chapter'] case final chapter? when chapter is! String)
          'studies[$at].chapter',
    for (final key in const ['download', 'lookup'])
      if (fields[key] case final value? when value is! Map) key,
    if (fields['download'] case final Map download) ...[
      for (final key in const ['max', 'months'])
        if (download[key] case final value? when value is! int) 'download.$key',
      if (download['speeds'] case final value? when value is! List)
        'download.speeds',
    ],
  ];
  List<String> get names => [
    name,
    ...strings('aliases'),
    for (final a in accounts) a.username,
  ];
  List<({GameSite site, String username})> get accounts => [
    for (final site in GameSite.online)
      for (final name in text(site.name).split(RegExp(r'[,;\s]+')))
        if (name.isNotEmpty) (site: site, username: name),
  ];
  List<String> get files => strings('pgn_files');
  String get search =>
      '$name ${text('uscf_id')} ${text('fide_id')} ${names.join(' ')} ${text('notes')}'
          .toLowerCase();
  Player edited(Map<String, Object?> changes) => Player({
    ...fields,
    ...changes,
    'updated_at': DateTime.now().toIso8601String(),
  });
  factory Player.create(String name) {
    final now = DateTime.now().toIso8601String();
    return Player({
      'id': playerId(),
      'name': name.trim(),
      'created_at': now,
      'updated_at': now,
    });
  }
}

/// A tournament or other group of people. As with [Player], a field of the
/// wrong type reads as absent and is kept as it is.
final class PlayerGroup {
  PlayerGroup(Map<String, Object?> fields) : fields = Map.unmodifiable(fields);
  final Map<String, Object?> fields;
  String get id => fields['id'] as String;
  String get name => _string(fields['name']) ?? '';

  /// The event date as written (`YYYY-MM-DD`), or null.
  String? get date => _string(fields['date']);
  int? get rounds => switch (fields['rounds']) {
    final int rounds => rounds,
    _ => null,
  };

  /// The group's prep study, or empty.
  String get study => _string(fields['study']) ?? '';

  /// The fields that hold a value of a type this app does not read them as,
  /// so read as absent.
  List<String> get unreadFields => [
    for (final key in const ['name', 'date', 'study'])
      if (fields[key] case final value? when value is! String) key,
    if (fields['rounds'] case final value? when value is! int) 'rounds',
  ];
  List<Map<String, Object?>> get entries => [
    for (final e in fields['entries'] as List? ?? const [])
      Map<String, Object?>.from(e as Map),
  ];
  bool contains(String id) => entries.any((e) => e['person'] == id);
  bool prepared(String id) =>
      entries.any((e) => e['person'] == id && e['prepared'] == true);
  PlayerGroup edited(Map<String, Object?> changes) => PlayerGroup({
    ...fields,
    ...changes,
    'updated_at': DateTime.now().toIso8601String(),
  });
  PlayerGroup member(String id, {bool? prepared, bool remove = false}) =>
      edited({
        'entries': [
          for (final e in entries)
            if (e['person'] != id)
              e
            else if (!remove)
              {...e, 'prepared': ?prepared},
          if (!remove && !contains(id))
            {'person': id, 'prepared': prepared ?? false},
        ],
      });
  factory PlayerGroup.create(String name) => PlayerGroup({
    'format': 'chess-auto-prep/tournament@1',
    'id': playerId(),
    'name': name.trim(),
    'entries': <Object>[],
    'created_at': DateTime.now().toIso8601String(),
  });
}

String? _string(Object? value) => value is String ? value : null;

/// [value] as list entries to keep: a list's entries, or a single value of
/// another type as the only one, so an edit beside it loses nothing.
List<Object?> _kept(Object? value) => switch (value) {
  final List list => list,
  null => const [],
  final other => [other],
};

/// A pasted roster is previewed before anything is committed. JSON preserves
/// the directory's extra metadata; tables require named columns.
List<Player> readPlayerList(String text) => _looksJson(text.trim())
    ? _jsonPlayers(text.trim())
    : _tablePlayers(text.trim());
bool _looksJson(String text) => text.startsWith('{') || text.startsWith('[');
List<Player> _jsonPlayers(String text) {
  final Object? json;
  try {
    json = jsonDecode(text);
  } on FormatException {
    throw const FormatException('That JSON cannot be read.');
  }
  final rows = json is Map
      ? json['people'] ?? json['opponents'] ?? json['players']
      : json;
  if (rows is! List) {
    throw const FormatException('Use a player list or an opponents export.');
  }
  return _withOwnIds([
    for (final (i, row) in rows.indexed)
      if (row is Map)
        _imported(Map<String, Object?>.from(row))
      else
        throw FormatException('Entry ${i + 1} is not a player.'),
  ]);
}

/// A second player under one ID gets an ID of their own, since the directory
/// keeps one row for each.
List<Player> _withOwnIds(List<Player> players) {
  final seen = <String>{};
  return [
    for (final player in players)
      seen.add(player.id)
          ? player
          : Player({...player.fields, 'id': playerId()}),
  ];
}

List<Player> _tablePlayers(String text) {
  final first = text.split(_lineEnd).first;
  final delimiter = first.contains('\t')
      ? '\t'
      : first.contains('|')
      ? '|'
      : ',';
  final rows = _rows(text, delimiter);
  if (rows.length < 2) {
    throw const FormatException(
      'Include column headings, such as Name, Rating, Chess.com and Lichess.',
    );
  }

  final headers = rows.first.cells
      .map((s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z]'), ''))
      .map(
        (s) => switch (s) {
          'player' || 'name' => 'name',
          'uscf' || 'uscfid' || 'uschessid' => 'uscf_id',
          'chesscom' || 'chesscomaccounts' => 'chesscom',
          'lichess' || 'lichessaccounts' => 'lichess',
          'rating' => 'rating',
          'notes' => 'notes',
          'fideid' => 'fide_id',
          _ => '',
        },
      )
      .toList();
  if (!headers.contains('name')) {
    throw const FormatException('Include a Name column.');
  }
  return [
    for (final (:cells, :line) in rows.skip(1))
      if (cells.skip(headers.length).any((cell) => cell.isNotEmpty))
        // Every later cell would be read under another one's heading.
        throw FormatException(
          delimiter == ','
              ? 'Line $line has more cells than there are headings. Put a '
                    'name with a comma in it in quotes.'
              : 'Line $line has more cells than there are headings.',
        )
      else
        _tablePlayer(cells, headers),
  ];
}

Player _imported(Map<String, Object?> fields) {
  final name = '${fields['name'] ?? ''}'.replaceAll(_space, ' ').trim();
  if (name.isEmpty) throw const FormatException('Every player needs a name.');
  final id = fields['id'];
  return Player({
    ...Player.create(name).fields,
    ...fields,
    'name': name,
    'id': id is String && id.isNotEmpty ? id : playerId(),
    for (final site in GameSite.online)
      if (fields[site.name] case final value?)
        site.name: [
          for (final entry in value is List ? value : [value])
            for (final typed in '$entry'.split(_nameBreak))
              if (usernameIn(typed) case final user when user.isNotEmpty) user,
        ].join(', '),
    if (fields.containsKey('rating')) 'rating': _rating('${fields['rating']}'),
    if (fields.containsKey('fide_id')) 'fide_id': fideIdOf(fields['fide_id']),
  });
}

/// A rating as rosters write it, without what follows the number: `1850/7`
/// and `1850P7` are a provisional 1850. Null for none, as `unrated`.
int? _rating(String written) =>
    switch (_ratingNumber.firstMatch(written.trim())) {
      final match? => int.parse(match[1]!),
      null => null,
    };

final _ratingNumber = RegExp(r'^(\d{1,4})(?!\d|[.,]\d)');
final _nameBreak = RegExp(r'[,;\s]+');
final _space = RegExp(r'\s+');
final _lineEnd = RegExp(r'\r\n|\r|\n');

typedef _Row = ({List<String> cells, int line});

/// The rows of a pasted table that say something, each with the line it
/// starts on. In a comma or tab table a cell that starts with a quote runs
/// to the next one, line ends included, and `""` inside it is a quote; a
/// quote anywhere else is only a quote. A Markdown table's rule line and
/// outer bars are left out.
List<_Row> _rows(String text, String delimiter) {
  final all = text.replaceAll(_lineEnd, '\n');
  final rows = <_Row>[];
  var cells = <String>[];
  final cell = StringBuffer();
  var quotedAt = 0, line = 1, start = 1;
  void endCell() {
    cells.add(cell.toString().trim());
    cell.clear();
  }

  void endRow() {
    endCell();
    if (delimiter == '|') {
      if (cells.first.isEmpty) cells.removeAt(0);
      if (cells.isNotEmpty && cells.last.isEmpty) cells.removeLast();
    }
    // A spreadsheet's trailing empty row, `,,,`, is no player.
    if (cells.any((c) => c.isNotEmpty) && !cells.every(_isRule)) {
      rows.add((cells: cells, line: start));
    }
    cells = [];
  }

  // Whether the cell being read so far is only blanks.
  var blank = true;
  for (var i = 0; i < all.length; i++) {
    final c = all[i];
    if (quotedAt > 0) {
      if (c != '"') {
        cell.write(c);
        if (c == '\n') line++;
      } else if (i + 1 < all.length && all[i + 1] == '"') {
        cell.write(c);
        i++;
      } else {
        quotedAt = 0;
      }
    } else if (c == '"' && delimiter != '|' && blank) {
      quotedAt = line;
      blank = false;
    } else if (c == delimiter) {
      endCell();
      blank = true;
    } else if (c == '\n') {
      endRow();
      start = ++line;
      blank = true;
    } else {
      cell.write(c);
      blank = blank && c.trim().isEmpty;
    }
  }
  if (quotedAt > 0) {
    throw FormatException('A quote on line $quotedAt is never closed.');
  }
  endRow();
  return rows;
}

bool _isRule(String cell) => _rule.hasMatch(cell);
final _rule = RegExp(r'^:?-+:?$');

/// The person in [people] that [incoming] is: the one with its US Chess ID,
/// else one sharing an account, else one of the same name or alias. A
/// person whose different US Chess ID rules them out is never it.
Player? matchingPlayer(Iterable<Player> people, Player incoming) {
  final candidates = people.where((p) => samePlayer(p, incoming)).toList();
  final id = incoming.text('uscf_id');
  return candidates
          .where((p) => id.isNotEmpty && p.text('uscf_id') == id)
          .firstOrNull ??
      candidates.where((p) => _shareAccount(p, incoming)).firstOrNull ??
      candidates.firstOrNull;
}

bool _shareAccount(Player a, Player b) => a.accounts.any(
  (x) => b.accounts.any(
    (y) =>
        x.site == y.site &&
        x.username.toLowerCase() == y.username.toLowerCase(),
  ),
);

bool samePlayer(Player a, Player b) {
  final idA = a.text('uscf_id'), idB = b.text('uscf_id');
  if (idA.isNotEmpty && idB.isNotEmpty) return idA == idB;
  if (_shareAccount(a, b)) return true;
  return a.id == b.id ||
      a.names.any(
        (x) => b.names.any((y) => x.toLowerCase() == y.toLowerCase()),
      );
}

Player _tablePlayer(List<String> cells, List<String> headers) => _imported({
  for (final (i, value) in cells.indexed)
    if (i < headers.length && headers[i].isNotEmpty) headers[i]: value,
});
