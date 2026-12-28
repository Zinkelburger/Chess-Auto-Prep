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
  final plain = _plain(asked);
  if (plain.isEmpty) return NameMatch.none;
  if (plain == _plain(written)) return NameMatch.exact;
  var best = NameMatch.none;
  for (final a in _readings(asked)) {
    for (final b in _readings(written)) {
      final match = a.matches(b);
      if (match.index > best.index) best = match;
    }
  }
  return best;
}

/// How [written] stands to [asked], where [matchName] says somebody else:
/// `sameSurname`, and `close` when the given names are one letter apart, as
/// `Garry` and `Gary` or `Mikhail` and `Mihail` are. Either could still be
/// another person; only the other names around them can say.
({bool sameSurname, bool close}) spellingOf(String asked, String written) {
  var sameSurname = false, close = false;
  for (final a in _readings(asked)) {
    for (final b in _readings(written)) {
      if (!a.sharesSurname(b)) continue;
      sameSurname = true;
      close |=
          a.given.isNotEmpty &&
          b.given.isNotEmpty &&
          _oneLetterApart(a.given.first, b.given.first);
    }
  }
  return (sameSurname: sameSurname, close: close);
}

/// How well [name] answers [typed], words in any order as they are typed
/// into a search: 2 where each is a word of the name, 1 where each at least
/// starts one, 0 where one is not in it at all.
int typedIn(String typed, String name) {
  final words = _words(name);
  var best = 2;
  for (final asked in _words(typed)) {
    if (words.any((word) => _same(word, asked))) continue;
    if (!words.any((word) => _begins(word, asked))) return 0;
    best = 1;
  }
  return best;
}

/// Whether [a] and [b], of four letters or more, differ by one letter
/// changed, added or left out.
bool _oneLetterApart(String a, String b) {
  final x = a.toLowerCase(), y = b.toLowerCase();
  final (short, long) = x.length <= y.length ? (x, y) : (y, x);
  if (short.length < 4 || long.length - short.length > 1) return false;
  var same = 0;
  while (same < short.length && short[same] == long[same]) {
    same++;
  }
  return short.length == long.length
      ? short.substring(same + (same < short.length ? 1 : 0)) ==
            long.substring(same + (same < long.length ? 1 : 0))
      : short.substring(same) == long.substring(same + 1);
}

/// The characters a name that fits [asked] can start with, for finding its
/// candidates in an index: the first letter of every surname and given name
/// it could have, in each way that letter is written, and the apostrophes and
/// marks that say nothing. Null when [asked] has no given name to go by, as
/// `Carlsen`: whatever given name comes first then fits. Empty for no name.
Set<String>? firstLettersOf(String asked) {
  final firsts = <String>{};
  for (final _Reading(:surname, :given) in _readings(asked)) {
    if (surname.isEmpty && given.isEmpty) continue;
    if (surname.isEmpty || given.isEmpty) return null;
    for (final word in [surname.first, given.first]) {
      firsts.addAll(_spellings(word).map(_firstOf));
    }
  }
  if (firsts.isEmpty) return firsts;
  return {
    for (final first in firsts) ...{
      first,
      first.toUpperCase(),
      ...?_writtenAs[first],
    },
    ..._silent,
  };
}

String _firstOf(String word) => String.fromCharCode(word.runes.first);

/// What a name can start with before its first letter.
const _silent = ["'", '’', '`', ' ', ',', '.', '-', '‐', '–', '\t'];

/// The accented letters, of either case, that each letter is a spelling of.
final _writtenAs = () {
  final written = <String, Set<String>>{};
  // The Latin blocks: every letter [_letters] and [_pairs] know, and the
  // few signs whose lower case is one of those or plain.
  for (var rune = 0x80; rune < 0x2c00; rune++) {
    final letter = String.fromCharCode(rune);
    for (final spelled in _spellings(letter)) {
      final first = _firstOf(spelled);
      if (first != letter) (written[first] ??= {}).add(letter);
    }
  }
  return written;
}();

/// One way a name can be read, its words as they were written.
final class _Reading {
  const _Reading(this.surname, this.given);
  final List<String> surname, given;

  bool sharesSurname(_Reading other) =>
      surname.length == other.surname.length &&
      surname.indexed.every((word) => _same(word.$2, other.surname[word.$1]));

  NameMatch matches(_Reading other) {
    if (!sharesSurname(other)) return NameMatch.none;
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
