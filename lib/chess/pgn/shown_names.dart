/// What files, players and games are called on screen, where a list or a tab
/// has room for a word or two: `King's Indian Defense Part 2` for `LTR King's
/// Indian Defense Part 2 - Gawain Jones (2).pgn`, `Carlsen` for
/// `Carlsen,Magnus`. The whole name belongs on hover.
///
/// Only what is shown: files keep their names and games their headers.
library;

/// A file's name as shown: what it is called, and what its name says after
/// the last ` - ` (an author, the boards), which a row writes quieter.
typedef FileTitle = ({String title, String rest});

extension WholeFileTitle on FileTitle {
  String get whole => rest.isEmpty ? title : '$title - $rest';
}

/// How the files called [names] are shown together. The marks a second
/// download or a copy leaves (`(2)`, `- Copy`) go, unless another of the
/// files would then be called the same; so do the underscores.
List<FileTitle> fileTitles(List<String> names) {
  // From the shortest a file can be called to its name as it is.
  final ways = [
    for (final way in [_withoutMarks, _plain, _bare])
      [for (final name in names) way(name)],
  ];
  return [
    for (final (at, name) in names.indexed)
      _split(
        ways.firstWhere(
          (called) => !called.indexed.any(
            (other) =>
                names[other.$1] != name &&
                other.$2.toLowerCase() == called[at].toLowerCase(),
          ),
          orElse: () => ways.last,
        )[at],
      ),
  ];
}

/// How the file called [name] is shown on its own.
FileTitle fileTitle(String name) => fileTitles([name]).single;

/// What parts a name from the others of its kind stays in its title: a part, a
/// volume, a year. Only the numbers of a broadcast's boards do not.
FileTitle _split(String name) {
  final at = name.lastIndexOf(' - ');
  final numbered =
      at > 0 &&
      name.contains(RegExp(r'\d'), at) &&
      !_boards.hasMatch(name.substring(at));
  return at <= 0 || numbered
      ? (title: name, rest: '')
      : (
          title: name.substring(0, at).trimRight(),
          rest: name.substring(at + 3).trimLeft(),
        );
}

String _bare(String name) => name.replaceFirst(_extension, '');

/// Without `.pgn`, and with spaces where a download wrote `_` for them.
String _plain(String name) {
  final bare = _bare(name);
  final spaced = bare.contains(' ') ? bare : bare.replaceAll('_', ' ');
  final plain = spaced.replaceAll(_spaces, ' ').trim();
  return plain.isEmpty ? name : plain;
}

String _withoutMarks(String name) {
  final plain = _plain(name);
  final bare = plain
      .replaceFirst(_copyMark, '')
      .replaceFirst(_courseMark, '')
      .trim();
  return bare.isEmpty ? plain : bare;
}

final _extension = RegExp(r'\.pgn$', caseSensitive: false);
final _spaces = RegExp(r'\s+');
final _copyMark = RegExp(
  r'(?:\s*\(\d{1,2}\)|\s+-\s+copy|\s+copy(?:\s+\d{1,2})?)+$',
  caseSensitive: false,
);

/// The label a course shop puts before every one of its courses.
final _courseMark = RegExp(r'^(?:LTR|Lifetime Repertoires?)\b[\s:–-]*');

/// How much of the start of each of [names] another of them has too, in
/// letters and back to a whole word: a row cuts there, so that the end, which
/// tells them apart, stays in sight.
List<int> sharedStarts(List<String> names) {
  // Of names in order, the one most like any is next to it.
  final order = names.toSet().toList()..sort();
  final shared = <String, int>{};
  for (var i = 1; i < order.length; i++) {
    final (a, b) = (order[i - 1], order[i]);
    var same = 0;
    while (same < a.length && same < b.length && a[same] == b[same]) {
      same++;
    }
    // What a name shares with the one after it is still to come.
    shared[b] = same;
    if (same > (shared[a] ?? 0)) shared[a] = same;
  }
  return [
    for (final name in names)
      name.substring(0, shared[name] ?? 0).lastIndexOf(' ') + 1,
  ];
}

/// What the players of one file are called in it: the surname, with the first
/// name's letter where the file has two people of that surname, or as much of
/// the first name as tells them apart where they share the letter too.
///
/// A name not written `Surname, First` is shown as it is: nothing says which
/// of `Duke Karl` is the surname, and a handle is one word.
///
/// Each name is taken apart once: a large file has the same ones in thousands
/// of games.
final class PlayerNames {
  PlayerNames(Iterable<String> names) {
    for (final name in names) {
      if (_names.containsKey(name)) continue;
      final _Name(:surname, :words) = _name(name);
      if (words.isEmpty) continue;
      final alike = _people
          .putIfAbsent(surname.toLowerCase(), () => {})
          .putIfAbsent(words.first[0], () => []);
      final at = alike.indexWhere((other) => _samePerson(other, words));
      if (at < 0) {
        alike.add(words);
      } else if (words.join().length > alike[at].join().length) {
        alike[at] = words;
      }
    }
  }

  /// The people of each surname by the first letter of their first names,
  /// which one person always has the same.
  final _people = <String, Map<String, List<List<String>>>>{};

  final _names = <String, _Name>{};
  _Name _name(String name) => _names[name] ??= _Name(name);

  /// `Carlsen`, `Marin A` or `Polgar Zsuzsa`.
  String short(String name) {
    final known = _name(name);
    return known.short ??= _short(known);
  }

  /// [name] as [spokenName] has it.
  String spoken(String name) => _name(name).spoken;

  /// The two players of a game, who are never called the same.
  (String, String) pairing(String white, String black) {
    final (a, b) = (short(white), short(black));
    return a == b ? (_name(white).whole, _name(black).whole) : (a, b);
  }

  String _short(_Name name) {
    final _Name(:surname, :whole, :words) = name;
    if (words.isEmpty) return whole;
    final people = _people[surname.toLowerCase()] ?? const {};
    final alike = people[words.first[0]] ?? const [];
    final others = alike.where((other) => !_samePerson(other, words));
    if (others.isNotEmpty) {
      return others.any((other) => _alike(other.first, words.first))
          ? whole
          : '$surname ${name.firstWord}';
    }
    // `Ivanov, A` may be either of the file's two.
    if (alike.length > 1) return whole;
    return people.keys.any((letter) => letter != words.first[0])
        ? '$surname ${name.firstWord[0]}'
        : surname;
  }

  /// Whether [a] and [b] may be one person's first names: some of them left
  /// out or cut short (`M`, `Magnus`), or a letter of one spelled another
  /// way (`Gary`, `Garry`).
  static bool _samePerson(List<String> a, List<String> b) {
    for (var i = 0; i < a.length && i < b.length; i++) {
      if (!_alike(a[i], b[i])) return false;
    }
    return true;
  }

  static bool _alike(String a, String b) {
    final (short, long) = a.length <= b.length ? (a, b) : (b, a);
    if (long.startsWith(short)) return true;
    if (short.length < _spelled || long.length > short.length + 1) return false;
    var same = 0;
    while (short[same] == long[same]) {
      same++;
    }
    // What is left after the one letter that differs, or is one too many.
    final rest = long.substring(same + 1);
    return same > 0 &&
        rest == short.substring(long.length > short.length ? same : same + 1);
  }

  /// A name shorter than this is another person's when a letter differs.
  static const _spelled = 4;
}

/// A player's name taken apart.
final class _Name {
  _Name._(this.surname, this.first, this.whole, this.spoken)
    : words = [
        for (final word in first.split(_gaps))
          if (word.isNotEmpty) word.toLowerCase(),
      ];

  factory _Name(String name) => switch (_parts(name)) {
    (:final surname, :final first)? => _Name._(
      surname,
      first,
      '$surname $first',
      _said(surname, first),
    ),
    null => _Name._(name.trim(), '', name.trim(), name.trim()),
  };

  final String surname;
  final String first;

  /// The surname and all that is known of the first name.
  final String whole;
  final String spoken;

  /// The first names in small letters; none when nothing says which they are.
  final List<String> words;
  String get firstWord => first.split(_gaps).first;
  static final _gaps = RegExp(r'[\s.]+');

  /// What the file calls them, once somebody asked.
  String? short;
}

/// [name] the way it is said: `Magnus Carlsen` for `Carlsen,Magnus`,
/// `R. Edvardsen` for `Edvardsen,R`, `John Smith Jr.` for `Smith, John Jr.`.
String spokenName(String name) => _Name(name).spoken;

String _said(String surname, String first) {
  final after = _generation.stringMatch(first) ?? '';
  final given = first.substring(0, first.length - after.length);
  final said = given.length == 1 ? '$given.' : given;
  return '$said $surname$after';
}

({String surname, String first})? _parts(String name) {
  if (!name.contains(',')) return null;
  final match = _surnameFirst.firstMatch(name.trim());
  if (match == null) return null;
  final first = match[2]!.trim();
  // `Jones, Jr.` gives no first name.
  if (_generation.stringMatch(' $first') == ' $first') return null;
  return (
    surname: match[1]!.trim(),
    first: first.length == 2 && first[1] == '.' ? first[0] : first,
  );
}

/// What a family writes after a name that is in it twice.
final _generation = RegExp(r'\s+(?:Jr|Sr|II|III|IV)\.?$');

/// `Vachier Lagrave,M`, `GM Garcia Martinez, Luis Alberto`. Not a line's
/// title with a comma in it: a name has no digits, and a first name begins
/// with a capital.
final _surnameFirst = RegExp(
  r'^(?:W?[GIF]M\s+)?([^,\d]*\p{L}[^,\d]*),\s*(\p{Lu}[^,\d]*)$',
  unicode: true,
);

/// [event] without what a broadcast adds to its name: `Final 2026` for
/// `Final 2026 - Boards 1-24`.
String shownEvent(String event) {
  final bare = event.replaceFirst(_boards, '').trim();
  return bare.isEmpty ? event : bare;
}

final _boards = RegExp(
  r'\s*[-–|:,]?\s*\(?\bboards?\s+\d+(?:\s*[-–]\s*\d+)?\)?$',
  caseSensitive: false,
);
