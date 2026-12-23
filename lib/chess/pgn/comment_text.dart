/// The part of a PGN comment a person reads: the text without `[%...]`
/// machine tokens (engine evals, clocks, arrows and this app's own
/// statistics such as `[%score 46.4%]`).
///
/// This is the app's one definition of "prose". A comment is kept whole in
/// the tree so it round-trips byte for byte; only display strips tokens.
/// dartchess's `PgnComment` is not used because it knows only the standard
/// tokens and would keep `[%score]` as text.
String displayComment(String comment) =>
    comment.replaceAll(_machineToken, ' ').replaceAll(_whitespace, ' ').trim();

/// The `[%...]` tokens of [comment] in the order it has them, space
/// separated; empty when it has none.
String machineTokens(String comment) =>
    _machineToken.allMatches(comment).map((m) => m[0]!).join(' ');

/// [comment] with its prose replaced by [prose], keeping the machine tokens
/// it carried.
///
/// A person edits the words; the engine's evaluation, its line and the
/// clock belong to the move and must survive that edit. Clearing the prose
/// leaves the tokens alone, and a comment that ends up with nothing in it
/// is removed rather than written as `{}`.
String? withProse(String? comment, String? prose) {
  final tokens = machineTokens(comment ?? '');
  final text = prose?.trim() ?? '';
  if (text.isEmpty) return tokens.isEmpty ? null : tokens;
  return tokens.isEmpty ? text : '$text $tokens';
}

/// Whether [comment] carries the bare machine token [name], such as
/// `tstart`. Tokens are what a marker on a move is: they travel with the
/// comment, survive a round trip and are hidden from the prose.
bool hasToken(String? comment, String name) =>
    (comment ?? '').contains('[%$name]');

/// The number of plies in a variation added by a game review.
final reviewLineMarker = RegExp(r'\[%cap_review_line (\d+)\]');

final _reviewLineWithSeparator = RegExp(
  '^(?:${reviewLineMarker.pattern} ?)+'
  '| ${reviewLineMarker.pattern}(?=\\s|\$)'
  '|${reviewLineMarker.pattern}',
);

/// Remove the review marker and its separating space inside the note,
/// leaving the padding the PGN writer put inside the braces.
String? withoutReviewLineMarker(String comment) {
  final body = comment.trim();
  final kept = body.replaceAll(_reviewLineWithSeparator, '');
  return kept.trim().isEmpty ? null : comment.replaceFirst(body, kept);
}

/// [comment] with the bare token [name] added or taken away, keeping its
/// prose and its other tokens. A comment left with nothing in it is removed
/// rather than written as `{}`.
String? withToken(String? comment, String name, {required bool present}) {
  final token = '[%$name]';
  final text = comment ?? '';
  if (text.contains(token) == present) return comment;
  final next = present
      ? (text.trim().isEmpty ? token : '${text.trim()} $token')
      : withoutToken(text, token);
  return next.isEmpty ? null : next;
}

/// [text] with every copy of [token] taken out, each with the one space
/// that held it apart from whatever was beside it, and nothing else: the
/// words are the user's, including the spacing in them. Trimmed.
String withoutToken(String text, String token) => text
    .replaceAll(' $token', '')
    .replaceAll('$token ', '')
    .replaceAll(token, '')
    .trim();

/// Why [text] cannot be a comment in a PGN file, or null when it can be.
///
/// A comment ends at its first `}` and the format gives no way to escape
/// one: Lichess strips braces rather than invent an escape. So a `}` in the
/// words would cut the comment — and every move written after it — out of
/// the file. Saying no is the only honest answer.
String? commentRefusal(String text) =>
    text.contains('}') ? 'a comment cannot hold a closing brace' : null;

final _machineToken = RegExp(r'\[%[^\]]*\]');
final _whitespace = RegExp(r'\s+');

/// The glyph for a numeric annotation, or null for the ones nobody prints.
/// ChessBase writes some marks once for each side (`$44` and `$45`, `$132`
/// and `$133`) and `=` three ways; a reader sees one mark for each. The
/// novelty's `N` is a letter, so it stands apart from the move: `Nf6 N`.
String? nagGlyph(int nag) => switch (nag) {
  1 => '!',
  2 => '?',
  3 => '!!',
  4 => '??',
  5 => '!?',
  6 => '?!',
  7 || 8 => '□',
  10 || 11 || 12 => '=',
  13 => '∞',
  14 => '⩲',
  15 => '⩱',
  16 => '±',
  17 => '∓',
  18 => '+−',
  19 => '−+',
  22 || 23 => '⨀',
  32 || 33 => '↑↑',
  36 || 37 => '↑',
  40 || 41 => '→',
  44 || 45 => '=∞',
  132 || 133 => '⇆',
  138 || 139 => '⊕',
  140 => '∆',
  146 => ' N',
  _ => null,
};

/// What a reader says for the mark [nagGlyph] draws, or null for the
/// annotations it does not.
String? nagMeaning(int nag) => switch (nag) {
  1 => 'Good move',
  2 => 'Mistake',
  3 => 'Brilliant move',
  4 => 'Blunder',
  5 => 'Interesting move',
  6 => 'Dubious move',
  7 || 8 => 'Only move',
  10 || 11 || 12 => 'Equal position',
  13 => 'Unclear position',
  14 => 'White is slightly better',
  15 => 'Black is slightly better',
  16 => 'White is better',
  17 => 'Black is better',
  18 => 'White is winning',
  19 => 'Black is winning',
  22 || 23 => 'Zugzwang',
  32 || 33 => 'Lead in development',
  36 || 37 => 'With the initiative',
  40 || 41 => 'With an attack',
  44 || 45 => 'With compensation',
  132 || 133 => 'With counterplay',
  138 || 139 => 'Time trouble',
  140 => 'With the idea',
  146 => 'Novelty',
  _ => null,
};
