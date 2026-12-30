import 'package:collection/collection.dart';

import 'master_names.dart';

/// Somebody US Chess or FIDE has on file, or both when it is one person
/// known to be the same by their FIDE ID.
final class FoundPlayer {
  const FoundPlayer({
    required this.name,
    this.title,
    this.usChessRating,
    this.fideRating,
    this.usChessId,
    this.fideId,
    this.place,
    this.alsoNamed,
  });

  /// Given names first: `Hikaru Nakamura`.
  final String name;

  /// `GM`, `WFM`; null without one.
  final String? title;

  /// Their regular US Chess rating, and their standard FIDE one.
  final int? usChessRating, fideRating;
  final String? usChessId;
  final int? fideId;

  /// The state they are in, or the federation of somebody only FIDE knows.
  final String? place;

  /// What the other one of the two calls them.
  final String? alsoNamed;

  /// The rating kept with a player: the US Chess one where there is one.
  int? get rating => usChessRating ?? fideRating;

  /// Who this is beyond their name:
  /// `US Chess 12641216 · FIDE 2016192 · NY`.
  String get facts => [
    if (usChessId != null) 'US Chess $usChessId',
    if (fideId != null) 'FIDE $fideId',
    ?place,
  ].join(' · ');

  /// This US Chess member and [fide], the same person in FIDE's list. The
  /// name is FIDE's, which is the one files of games write: US Chess often
  /// has a middle name in it.
  FoundPlayer _with(FoundPlayer fide) => FoundPlayer(
    name: fide.name,
    alsoNamed: name,
    title: fide.title ?? title,
    usChessRating: usChessRating,
    fideRating: fide.fideRating,
    usChessId: usChessId,
    fideId: fideId,
    place: place ?? fide.place,
  );
}

/// What a search found, and which of the two could not be asked.
typedef PlayersFound = ({List<FoundPlayer> players, List<String> unreached});

/// The most rows a search answers with.
const _mostFound = 12;

/// The [usChess] members and the [fide] players found for [typed], a person
/// in both once. Those with every word typed in their name come first, the
/// strongest first; the rest, which a search that forgives spelling adds,
/// only where there is nobody closer.
List<FoundPlayer> joinFound(
  String typed,
  List<FoundPlayer> usChess,
  List<FoundPlayer> fide,
) {
  final byFide = {for (final player in fide) player.fideId: player};
  final all = [
    for (final member in usChess)
      if (member.fideId != null)
        switch (byFide.remove(member.fideId)) {
          final same? => member._with(same),
          null => member,
        }
      else
        member,
    ...byFide.values,
  ];
  int close(FoundPlayer player) => [
    typedIn(typed, player.name),
    if (player.alsoNamed case final other?) typedIn(typed, other),
  ].max;
  final sorted = all.sorted((a, b) {
    final by = close(b).compareTo(close(a));
    return by != 0 ? by : (b.rating ?? 0).compareTo(a.rating ?? 0);
  });
  final byNumber = RegExp(r'^\d+$').hasMatch(typed.trim());
  return [
    for (final player in sorted)
      if (byNumber || close(player) > 0 || close(sorted.first) == 0) player,
  ].take(_mostFound).toList();
}

/// A name out of a register as it is written elsewhere: `NAKAMURA, HIKARU`
/// and `Nakamura, Hikaru` are `Hikaru Nakamura`. A word in both cases
/// is left as it is.
String registerName(String written) {
  final comma = written.indexOf(',');
  final turned = comma < 0
      ? written
      : '${written.substring(comma + 1)} ${written.substring(0, comma)}';
  final words = turned.trim().split(RegExp(r'\s+'));
  return [
    for (final (at, word) in words.indexed)
      // A small word between the others is a part of the name, `van` or `de`.
      at == 0 || at == words.length - 1 || word != word.toLowerCase()
          ? _cased(word)
          : word,
  ].join(' ');
}

String _cased(String word) {
  if (_numeral.hasMatch(word) ||
      word != word.toUpperCase() && word != word.toLowerCase()) {
    return word;
  }
  final small = word.toLowerCase().replaceAllMapped(
    _wordStart,
    (start) => start[0]!.toUpperCase(),
  );
  return small.replaceFirstMapped(
    _mc,
    (start) => 'Mc${start[1]!.toUpperCase()}',
  );
}

final _numeral = RegExp(r'^(?:II|III|IV)$');

/// A letter that starts a word or follows a hyphen, an apostrophe or a
/// bracket: `O'Brien`, `Nakamura-Dangerfield`, `(Jack)`.
final _wordStart = RegExp(r'(?<![\p{L}\p{M}])\p{L}', unicode: true);
final _mc = RegExp(r'^Mc(\p{L})', unicode: true);

/// The FIDE title US Chess writes as `G` or `WF`; null for none and for a
/// code that is not one.
String? titleOfCode(Object? code) => const {
  'G': 'GM',
  'M': 'IM',
  'F': 'FM',
  'C': 'CM',
  'WG': 'WGM',
  'WM': 'WIM',
  'WF': 'WFM',
  'WC': 'WCM',
}[code];

/// [value] where it is a rating a player can have.
int? ratingIn(Object? value) =>
    value is num && value >= _least && value <= _most ? value.toInt() : null;

const _least = 100;
const _most = 3500;

/// [value] where it is text that says something, without the room around it.
String? wordIn(Object? value) =>
    value is String && value.trim().isNotEmpty ? value.trim() : null;
