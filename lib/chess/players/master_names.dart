/// Whether a name the master games write is a player of the directory.
///
/// One person is written many ways: TWIC has `Carlsen,M`, an imported file
/// `Carlsen, Magnus`, a broadcast `Magnus Carlsen`, and `Ding Liren` has his
/// surname first with no comma. A name is read as every surname and given
/// names it could be, and two names are the same person's where the surnames
/// are equal and no given name contradicts the other: an initial or a
/// shortened name fits the whole one, but only as a possibility, since
/// `Carlsen,M` is also Magnus's sister.
library;

enum NameMatch {
  none,

  /// The surname is the same and the given names could be: an initial, a
  /// short form, or none.
  possible,

  /// The names say the same person, in whatever order.
  exact,
}

/// How well [written], a name in a game, fits [asked].
NameMatch matchName(String asked, String written) {
  if (_plain(asked) case final a when a.isNotEmpty && a == _plain(written)) {
    return NameMatch.exact;
  }
  var best = NameMatch.none;
  for (final a in _readings(asked)) {
    for (final b in _readings(written)) {
      final match = a.matches(b);
      if (match.index > best.index) best = match;
    }
  }
  return best;
}

/// The first words the games could write [asked] with, for finding its
/// candidates in an index: the first word of each surname it could have, as
/// typed and in the spellings an umlaut or accent is written with.
Set<String> firstWordsOf(String asked) => {
  for (final reading in _readings(asked))
    if (reading.surname.isNotEmpty) ...{
      reading.surname.first,
      ..._spellings(reading.surname.first),
    },
  // A name written the way it was typed starts with its first word.
  if (_words(asked) case [final first, ...]) ...{first, ..._spellings(first)},
};

/// One way a name can be read, its words as they were written.
final class _Reading {
  const _Reading(this.surname, this.given);
  final List<String> surname, given;

  NameMatch matches(_Reading other) {
    if (surname.length != other.surname.length) return NameMatch.none;
    for (final (i, word) in surname.indexed) {
      if (!_same(word, other.surname[i])) return NameMatch.none;
    }
    // A middle name only one of them has says nothing.
    final both = given.length < other.given.length
        ? given.length
        : other.given.length;
    var whole = both > 0 || given.length == other.given.length;
    for (var i = 0; i < both; i++) {
      final a = given[i], b = other.given[i];
      if (_same(a, b)) {
        // `M` and `M` agree on an initial only.
        if (i == 0 && a.length == 1) whole = false;
      } else if (_begins(a, b) || _begins(b, a)) {
        whole = false;
      } else {
        return NameMatch.none;
      }
    }
    return whole ? NameMatch.exact : NameMatch.possible;
  }
}

List<_Reading> _readings(String name) {
  final comma = name.indexOf(',');
  if (comma >= 0) {
    return [
      _Reading(
        _words(name.substring(0, comma)),
        _words(name.substring(comma + 1)),
      ),
    ];
  }
  final words = _words(name);
  if (words.isEmpty) return const [];
  return [
    if (words.length == 1) _Reading(words, const []),
    for (var i = 1; i < words.length; i++) ...[
      // Given names first (`Jorden van Foreest`), or the surname
      // (`Ding Liren`).
      _Reading(words.sublist(i), words.sublist(0, i)),
      _Reading(words.sublist(0, i), words.sublist(i)),
    ],
  ];
}

/// The words of [name]: a hyphen, a dot or a comma ends one, and titles and
/// apostrophes say nothing.
List<String> _words(String name) => [
  for (final word in name.replaceAll(_apostrophes, '').split(_breaks))
    if (word.isNotEmpty) word,
];

final _apostrophes = RegExp("['’`]");
final _breaks = RegExp(r'[\s,.\-‐–]+');

String _plain(String name) =>
    _words(name).map((word) => word.toLowerCase()).join(' ');

bool _same(String a, String b) {
  final x = a.toLowerCase(), y = b.toLowerCase();
  return x == y || _spellings(x).any(_spellings(y).contains);
}

bool _begins(String whole, String start) {
  final x = whole.toLowerCase(), y = start.toLowerCase();
  return x.startsWith(y) ||
      _spellings(x).any((a) => _spellings(y).any(a.startsWith));
}

/// [word] in lower-case ASCII, the two ways accented letters are written:
/// `Müller` is `muller` and `mueller`.
Set<String> _spellings(String word) {
  final short = StringBuffer(), long = StringBuffer();
  for (final rune in word.toLowerCase().runes) {
    final letter = String.fromCharCode(rune);
    final plain = _letters[letter] ?? letter;
    short.write(plain);
    long.write(_pairs[letter] ?? plain);
  }
  return {'$short', '$long'};
}

const _pairs = {
  'ä': 'ae', 'ö': 'oe', 'ü': 'ue', 'ø': 'oe', 'å': 'aa', 'æ': 'ae', //
  'œ': 'oe', 'ß': 'ss', 'þ': 'th', 'ð': 'd',
};

final _letters = {
  for (final MapEntry(:key, :value) in const {
    'a': 'àáâãäåāăą',
    'ae': 'æ',
    'c': 'çćĉċč',
    'd': 'ďđð',
    'e': 'èéêëēĕėęě',
    'g': 'ĝğġģ',
    'h': 'ĥħ',
    'i': 'ìíîïĩīĭįı',
    'j': 'ĵ',
    'k': 'ķ',
    'l': 'ĺļľŀł',
    'n': 'ñńņň',
    'o': 'òóôõöøōŏő',
    'oe': 'œ',
    'r': 'ŕŗř',
    's': 'śŝşšș',
    'ss': 'ß',
    't': 'ţťŧț',
    'th': 'þ',
    'u': 'ùúûüũūŭůűų',
    'w': 'ŵ',
    'y': 'ýÿŷ',
    'z': 'źżž',
  }.entries)
    for (final rune in value.runes) String.fromCharCode(rune): key,
};
