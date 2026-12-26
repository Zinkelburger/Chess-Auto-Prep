/// What the monkey does to the window, as plain data: a list of acts to
/// generate, play, shrink and paste back as a regression.
///
/// A generated act that needs something on screen holds only a number, and
/// picks a control or a move of whatever it meets when it is played. What it
/// picked is kept in [Act.became], so a failing list is first turned into the
/// named acts that really happened, and those are what is taken away one by
/// one: `Tap('Actions')` still means the same with the act before it gone.
library;

import 'package:chess_auto_prep/app/mode.dart';
import 'package:chess_auto_prep/features/my_games/my_games_part.dart';
import 'package:chess_auto_prep/ui/app_keys.dart';
import 'package:chess_auto_prep/workspace/reading/edit_switch.dart'
    show CardSide;

import '../props.dart';
import 'monkey_files.dart' show FileAct;
import 'monkey_puzzles.dart' show GamesAct, SitAct;
import 'monkey_window.dart' show Profile;

sealed class Act {
  Act();

  /// The named act this one turned out to be when it was last played; null
  /// when it found nothing to do.
  Act? became;

  /// Whether the act already says what it is about.
  bool get named => true;
}

/// Something picked by number from what is on the screen.
enum Pick { tap, doubleTap, rightTap, hover, hold, type, move, dragPiece }

final class Any extends Act {
  Any(this.pick, this.n, {this.text = ''});

  final Pick pick;
  final int n;
  final String text;

  @override
  bool get named => false;

  @override
  String toString() => 'Any(Pick.${pick.name}, $n${_words(text)})';
}

String _words(String text) => text.isEmpty ? '' : ", text: '${_escaped(text)}'";

String _escaped(String text) => text
    .replaceAll(r'\', r'\\')
    .replaceAll("'", r"\'")
    .replaceAll(r'$', r'\$')
    .replaceAll('\n', r'\n');

/// The pointer on a control: the [nth] of those called [label].
final class On extends Act {
  On(this.pick, this.label, [this.nth = 0]);

  final Pick pick;
  final String label;
  final int nth;

  @override
  String toString() =>
      "On(Pick.${pick.name}, '${_escaped(label)}'${nth == 0 ? '' : ', $nth'})";
}

/// Words typed into the [nth] text field on screen.
final class Type extends Act {
  Type(this.text, [this.nth = 0, this.enter = false]);

  final String text;
  final int nth;
  final bool enter;

  @override
  String toString() =>
      "Type('${_escaped(text)}'${nth == 0 && !enter ? '' : ', $nth'}"
      '${enter ? ', true' : ''})';
}

/// A move on the board, clicked or dragged.
final class Move extends Act {
  Move(this.uci, {this.drag = false});

  final String uci;
  final bool drag;

  @override
  String toString() => "Move('$uci'${drag ? ', drag: true' : ''})";
}

final class Go extends Act {
  Go(this.mode);

  final Mode mode;

  @override
  String toString() => 'Go($mode)';
}

/// What a page's row opens on the board, whatever is on screen: someone in
/// Players. An [id] nobody has is someone removed elsewhere.
final class Open extends Act {
  Open(this.mode, this.id);

  final Mode mode;
  final String id;

  @override
  String toString() => "Open($mode, '$id')";
}

/// The page of a mode that has a board too.
final class ToPage extends Act {
  ToPage(this.mode);

  final Mode mode;

  @override
  String toString() => 'ToPage($mode)';
}

/// The switch at the foot of the card in Repertoires, whatever is on screen.
final class Turn extends Act {
  Turn(this.side);

  final CardSide side;

  @override
  String toString() => 'Turn($side)';
}

/// The opening books, up in the list of Repertoires or put away.
final class Books extends Act {
  Books({required this.open});

  final bool open;

  @override
  String toString() => 'Books(open: $open)';
}

/// A part of My games, up in its column.
final class Part extends Act {
  Part(this.part);

  final MyGamesPart part;

  @override
  String toString() => 'Part($part)';
}

/// A sitting of puzzles gone on with, the way its buttons do.
final class Sit extends Act {
  Sit(this.what, [this.n = 0]);

  final SitAct what;
  final int n;

  @override
  String toString() => 'Sit($what${n == 0 ? '' : ', $n'})';
}

/// The user's games got, or whose they are and which of them changed.
final class Mine extends Act {
  Mine(this.what);

  final GamesAct what;

  @override
  String toString() => 'Mine($what)';
}

/// A file or its tab changed from the lists: the [n]th there is.
final class Files extends Act {
  Files(this.what, [this.n = 0]);

  final FileAct what;
  final int n;

  @override
  String toString() => 'Files($what${n == 0 ? '' : ', $n'})';
}

/// One of the keys bound to [key]; for [AppKey.typeMove], which has none of its
/// own, the letters of one of the board's moves.
final class Press extends Act {
  Press(this.key, [this.which = 0]);

  final AppKey key;
  final int which;

  @override
  String toString() => 'Press($key${which == 0 ? '' : ', $which'})';
}

/// A drag or a wheel turn from a point given as shares of the window.
final class Sweep extends Act {
  Sweep(this.x, this.y, this.dx, this.dy, {this.wheel = false});

  final double x, y, dx, dy;
  final bool wheel;

  @override
  String toString() => 'Sweep($x, $y, $dx, $dy${wheel ? ', wheel: true' : ''})';
}

final class Resize extends Act {
  Resize(this.width, this.height);

  final double width, height;

  @override
  String toString() => 'Resize($width, $height)';
}

final class TextScale extends Act {
  TextScale(this.scale);

  final double scale;

  @override
  String toString() => 'TextScale($scale)';
}

/// Time for some of what is under way to land.
final class Wait extends Act {
  Wait(this.milliseconds);

  final int milliseconds;

  @override
  String toString() => 'Wait($milliseconds)';
}

enum Outside {
  /// The window loses the focus to another program.
  focusLost,

  /// The disk refuses the next write.
  diskFull,

  /// The disk takes its time from now on, or is quick again.
  diskSlows,

  /// The analysis engine's process dies.
  engineDies,

  /// Lichess stops answering, or answers again.
  networkFlips,

  /// Another program adds a game to the file on the board.
  fileEdited,

  /// The window is closed and the app opened again.
  reopen,
}

final class Happens extends Act {
  Happens(this.what);

  final Outside what;

  @override
  String toString() => 'Happens($what)';
}

/// One sitting: what the player has, and everything the monkey does.
final class Sitting {
  const Sitting(this.profile, this.acts, {this.hurried = false});

  final Profile profile;
  final List<Act> acts;

  /// The window is closed on the last act, with everything still under way,
  /// and opened again, before it is let come to rest.
  final bool hurried;

  /// The acts as they were played, for the first step of shrinking.
  Sitting get played => _doing([
    for (final act in acts)
      if (act.named) act else ?act.became,
  ]);

  Sitting _doing(List<Act> acts) => Sitting(profile, acts, hurried: hurried);

  @override
  String toString() =>
      'Sitting(Profile.${profile.name}, [\n'
      '${acts.map((act) => '      $act,\n').join()}    ]'
      '${hurried ? ', hurried: true' : ''})';
}

/// The windows the app is used in: half of a 1080p screen, laptops, desktops
/// and a 4K monitor.
const windowSizes = [
  (1280.0, 720.0),
  (960.0, 600.0),
  (960.0, 1080.0),
  (1366.0, 700.0),
  (1920.0, 1080.0),
  (3840.0, 2100.0),
];

const _waits = [0, 16, 60, 150, 300, 700, 1200, 3000];

final _words1000 = 'long '.padRight(1000, 'x');

final _texts = [
  'e4',
  'Nf3',
  'My repertoire',
  '12',
  '-1',
  '0',
  '999999999999999999999',
  ' ',
  '',
  'Zoë’s Grünfeld – Réti',
  '😀👩‍👩‍👧♞',
  'שלום עולם',
  'مرحبا 1.e4',
  'CON',
  '../../etc/passwd',
  'a/b\\c:*?"<>|',
  _words1000,
  'rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1',
  '8/8/8/8/8/8/8/8 w - - 0 1',
  '1. e4 e5 (1... c5 {Sicilian}) 2. Nf3 *',
  '[Event "Pasted"]\n\n1. d4 d5 2. c4 *\n\n[Event "Two"]\n\n1. c4 *\n',
  '{ never closed',
  'https://lichess.org/study/abcd1234',
  '.*(',
];

/// What is done to My games: mostly to a sitting.
Act _mine(Rand r) => switch (r.nextInt(10)) {
  < 3 => Part(r.pick(MyGamesPart.values)),
  < 9 => Sit(r.chance(30) ? SitAct.play : r.pick(SitAct.values), r.nextInt(12)),
  _ => Mine(r.pick(GamesAct.values)),
};

Act _act(Rand r, Profile profile) {
  if (r.chance(profile == Profile.mine ? 45 : 4)) return _mine(r);
  if (r.chance(12)) return Files(r.pick(FileAct.values), r.nextInt(12));
  final n = r.nextInt(1 << 30);
  return switch (r.nextInt(100)) {
    < 33 => Any(Pick.tap, n),
    < 37 => Turn(r.pick(CardSide.values)),
    < 38 => Books(open: r.chance(70)),
    < 41 => Any(Pick.doubleTap, n),
    < 45 => Any(Pick.rightTap, n),
    < 48 => Any(Pick.hover, n),
    < 49 => Any(Pick.hold, n),
    < 56 => Any(Pick.type, n, text: r.pick(_texts)),
    < 62 => Any(Pick.move, n),
    < 64 => Any(Pick.dragPiece, n),
    < 68 => Go(r.pick(Mode.values)),
    < 70 => Open(Mode.players, r.pick(const ['p1', 'p2', 'p3', 'gone'])),
    < 71 => ToPage(Mode.players),
    < 79 => _press(r),
    < 81 => Press(AppKey.closeDialog),
    < 84 => Sweep(
      r.between(1, 9) / 10,
      r.between(1, 9) / 10,
      r.between(-6, 6) / 10,
      r.between(-6, 6) / 10,
      wheel: r.nextBool(),
    ),
    < 87 => switch (r.pick(windowSizes)) {
      (final width, final height) => Resize(width, height),
    },
    < 88 => TextScale(r.pick(const [1.0, 1.3, 1.5, 2.0])),
    < 96 => Wait(r.pick(_waits)),
    _ => Happens(r.chance(30) ? Outside.reopen : r.pick(Outside.values)),
  };
}

Press _press(Rand r) {
  final key = r.pick(AppKey.values);
  return Press(key, r.nextInt(waysToPress(key)));
}

/// How many acts [key] has: its keys, or as many moves as a board may have.
int waysToPress(AppKey key) => key == AppKey.typeMove ? 40 : key.keys.length;

/// Sittings of up to [most] acts.
Generator<Sitting> sittings({int most = 24}) => Generator((r) {
  final profile = r.pick(Profile.values);
  return Sitting(profile, hurried: r.nextBool(), [
    for (var i = r.between(most ~/ 3, most); i > 0; i--) _act(r, profile),
  ]);
}, shrinker: _smaller);

Iterable<Sitting> _smaller(Sitting sitting) sync* {
  final acts = sitting.acts;
  if (acts.any((act) => !act.named)) {
    yield sitting.played;
    return;
  }
  // Halves, then quarters, down to single acts, the later ones first: the
  // failure is at the end, and what set it up is mostly near it.
  for (var size = acts.length ~/ 2; size >= 1; size ~/= 2) {
    for (var at = 0; at + size <= acts.length; at += size) {
      yield sitting._doing([...acts.take(at), ...acts.skip(at + size)]);
    }
  }
  for (final (i, act) in acts.indexed) {
    final simpler = switch (act) {
      Type(:final text, :final nth, :final enter) when text.length > 8 => Type(
        text.substring(0, text.length ~/ 2),
        nth,
        enter,
      ),
      On(pick: Pick.doubleTap, :final label, :final nth) => On(
        Pick.tap,
        label,
        nth,
      ),
      _ => null,
    };
    if (simpler != null) {
      yield sitting._doing([...acts.take(i), simpler, ...acts.skip(i + 1)]);
    }
  }
  if (sitting.hurried) yield Sitting(sitting.profile, acts);
  if (sitting.profile != Profile.empty) {
    yield Sitting(Profile.empty, acts, hurried: sitting.hurried);
  }
}

final _readingKeys = {
  AppKey.settings,
  AppKey.fullScreen,
  AppKey.historyBack,
  AppKey.historyForward,
  AppKey.closeDialog,
  AppKey.back,
  AppKey.forward,
  AppKey.start,
  AppKey.end,
  AppKey.leave,
  AppKey.flip,
  AppKey.nextTab,
  AppKey.previousTab,
  AppKey.play,
  AppKey.nextGame,
  AppKey.previousGame,
};

final _readingLabels = RegExp(
  r'^(Start|Back|Forward|End|Actions|Cancel|Close|Dismiss|Settings|'
  r'Hide|Show|Flip|Search|Engine|Expectimax settings|Explorer|Moves|'
  r'Chapters|Repertoires|Read|Edit|Train|Open tools|Find a mode|All players|Groups|'
  r'Previous player|Next player|Positions|Games|Findings|As White|As Black|'
  r'Filters|About)\b',
);

/// Looking is not writing: going somewhere, opening a list or a menu,
/// resizing and waiting leave every file as it was.
bool mayWrite(Act act) => switch (act) {
  Go() ||
  Open() ||
  ToPage() ||
  Turn() ||
  Books() ||
  Part() ||
  Wait() ||
  Resize() ||
  TextScale() ||
  Any() => false,
  Press(:final key) => !_readingKeys.contains(key),
  Sweep(:final wheel) => !wheel,
  On(pick: Pick.hover) => false,
  On(:final label) => !_readingLabels.hasMatch(label),
  Happens(:final what) => what == Outside.fileEdited,
  Files(:final what) => what.writes,
  Type() || Move() || Sit() || Mine() => true,
};

final _deleting = RegExp('delete|remove', caseSensitive: false);

/// Whether what was used names a deletion.
bool saysDelete(Act act) => switch (act) {
  On(:final label) => _deleting.hasMatch(label),
  Files(:final what) => what == FileAct.delete,
  _ => false,
};
