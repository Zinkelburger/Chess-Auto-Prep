import 'game_text.dart';
import 'pgn_chars.dart';
import 'pgn_reader.dart';

/// [text] with an `[Event "?"]` line above every game that has none.
///
/// A file is cut into games at its `[Event` lines ([splitChapterText]), so
/// moves pasted on their own, or games a tool wrote without that tag, are no
/// games until they have one. Text whose games all have it, or that holds
/// nothing a game could be, comes back as it is.
///
/// Moves under no tags at all are taken only when they can be read whole: a
/// page of prose that mentions a move is not a game.
String withEventLines(String text) {
  final out = StringBuffer();
  var copied = 0;
  var tagged = false;
  // Where the tags above the next moves began, while none is the event.
  int? unnamed;
  // Whether the lines being read are the tags of a game that has its event.
  var named = false;
  var commented = false;
  void nameGame() {
    final at = unnamed;
    if (at == null) return;
    out.write('${text.substring(copied, at)}$_eventLine');
    copied = at;
    unnamed = null;
  }

  var start = text.startsWith('\uFEFF') ? 1 : 0;
  while (start < text.length) {
    var end = text.indexOf('\n', start);
    if (end < 0) end = text.length;
    if (!commented && _isTag(text, start, end)) {
      tagged = true;
      if (isEventLine(text, start, end)) {
        named = true;
        unnamed = null;
      } else if (!named) {
        unnamed ??= start;
      }
    } else if (commented || !_isBetweenTags(text, start, end)) {
      nameGame();
      named = false;
    }
    commented = commentOpenAfter(text, start, end, commented);
    start = end + 1;
  }
  nameGame();
  if (tagged) return out.isEmpty ? text : '$out${text.substring(copied)}';
  final bare = readGame(text);
  final hasMoves = bare.tree?.children.isNotEmpty ?? false;
  return hasMoves && bare.rewritable ? '$_eventLine\n${text.trim()}' : text;
}

const _eventLine = '[Event "?"]\n';

final _tag = RegExp(r'\[[A-Za-z][A-Za-z0-9_]*\s+"');

bool _isTag(String text, int start, int end) {
  final at = _firstInk(text, start, end);
  return at < end &&
      text.codeUnitAt(at) == openBracket &&
      _tag.matchAsPrefix(text, at) != null;
}

/// A line that stands between a game's tags without ending them: blank, a
/// `%` escape, a `;` comment or a bracket somebody mistyped.
bool _isBetweenTags(String text, int start, int end) {
  final at = _firstInk(text, start, end);
  if (at == end) return true;
  final first = text.codeUnitAt(at);
  return first == percent || first == semicolon || first == openBracket;
}

int _firstInk(String text, int start, int end) {
  var i = start;
  while (i < end && isBlank(text.codeUnitAt(i))) {
    i++;
  }
  return i;
}
