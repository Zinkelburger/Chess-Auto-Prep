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

/// How the files called [names] are shown together. The marks a second
/// download or a copy leaves (`(2)`, `- Copy`) go, unless another of the
/// files would then be called the same.
List<FileTitle> fileTitles(List<String> names) {
  final bare = [for (final name in names) _withoutMarks(name)];
  return [
    for (final (at, name) in names.indexed)
      _split(
        bare.indexed.any(
              (other) =>
                  other.$1 != at &&
                  names[other.$1] != name &&
                  other.$2.toLowerCase() == bare[at].toLowerCase(),
            )
            ? _plain(name)
            : bare[at],
      ),
  ];
}

/// How the file called [name] is shown on its own.
FileTitle fileTitle(String name) => fileTitles([name]).single;

FileTitle _split(String name) {
  final at = name.lastIndexOf(' - ');
  return at <= 0
      ? (title: name, rest: '')
      : (
          title: name.substring(0, at).trimRight(),
          rest: name.substring(at + 3).trimLeft(),
        );
}

/// Without `.pgn`, and with spaces where a download wrote `_` for them.
String _plain(String name) {
  final bare = name.replaceFirst(_extension, '');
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
  final order = [for (var at = 0; at < names.length; at++) at]
    ..sort((a, b) => names[a].compareTo(names[b]));
  final shared = List.filled(names.length, 0);
  for (var i = 1; i < order.length; i++) {
    final (a, b) = (names[order[i - 1]], names[order[i]]);
    if (a == b) {
      shared[order[i]] = shared[order[i - 1]];
      continue;
    }
    var same = 0;
    while (same < a.length && same < b.length && a[same] == b[same]) {
      same++;
    }
    for (final at in [order[i - 1], order[i]]) {
      if (same > shared[at]) shared[at] = same;
    }
  }
  return [
    for (final (at, name) in names.indexed)
      name.substring(0, shared[at]).lastIndexOf(' ') + 1,
  ];
}

/// What the players of one file are called in it: the surname, with the first
/// name's letter where the file has two people of that surname, or the first
/// name where they share the letter too.
///
/// A name not written `Surname, First` is shown as it is: nothing says which
/// of `Duke Karl` is the surname, and a handle is one word.
final class PlayerNames {
  PlayerNames(Iterable<String> names) {
    for (final name in names) {
      if (_parts(name) case (:final surname, :final first)?) {
        final known = _firstNames.putIfAbsent(surname.toLowerCase(), () => []);
        final at = known.indexWhere((other) => _sameName(other, first));
        if (at < 0) {
          known.add(first);
        } else if (first.length > known[at].length) {
          known[at] = first;
        }
      }
    }
  }

  /// The first names each surname comes with, one for each person.
  final _firstNames = <String, List<String>>{};

  /// `Carlsen`, `Marin A` or `Polgar Zsuzsa`.
  String short(String name) {
    final parts = _parts(name);
    if (parts == null) return name.trim();
    final (:surname, :first) = parts;
    final others = <String>[
      for (final other
          in _firstNames[surname.toLowerCase()] ?? const <String>[])
        if (!_sameName(other, first)) other,
    ];
    if (others.isEmpty) return surname;
    final letter = first[0];
    return others.any((other) => other.startsWith(letter))
        ? '$surname ${first.split(' ').first}'
        : '$surname $letter';
  }

  /// Whether [a] and [b] may be one person's first name: one cut short
  /// (`M`, `Magnus`), or spelled another way (`Gary`, `Garry`).
  static bool _sameName(String a, String b) {
    final shorter = a.length < b.length ? a.length : b.length;
    final enough = shorter < _sameLetters ? shorter : _sameLetters;
    return a.substring(0, enough).toLowerCase() ==
        b.substring(0, enough).toLowerCase();
  }

  static const _sameLetters = 3;
}

/// [name] the way it is said: `Magnus Carlsen` for `Carlsen,Magnus`,
/// `R. Edvardsen` for `Edvardsen,R`.
String spokenName(String name) {
  final parts = _parts(name);
  if (parts == null) return name.trim();
  final (:surname, :first) = parts;
  return first.length == 1 ? '$first. $surname' : '$first $surname';
}

({String surname, String first})? _parts(String name) {
  final match = _surnameFirst.firstMatch(name.trim());
  if (match == null) return null;
  return (
    surname: match[1]!.trim(),
    first: match[2]!.replaceFirst(RegExp(r'\.$'), '').trim(),
  );
}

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
  r'\s*[-–|:,]?\s*\(?boards?\s+\d+(?:\s*[-–]\s*\d+)?\)?$',
  caseSensitive: false,
);
