import 'package:chessground/chessground.dart';
import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/material.dart';
import 'package:multi_split_view/multi_split_view.dart';

/// Spacing scale. Every gap in the app is one of these.
abstract final class Space {
  static const xs = 4.0;
  static const s = 8.0;
  static const m = 12.0;
  static const l = 16.0;
  static const xl = 24.0;
}

/// The room around the smallest labels: a move in an engine line, `sit`, a
/// pocket's count. One step under [Space.xs], which would part them too far.
const tightInset = 3.0;

/// How wide a mode's list starts out: room for a game's two players or a
/// chapter's name on one row. The divider takes it down to [paneMinWidth].
const listColumnWidth = 260.0;

/// Below this width, library and chapters share a navigation column so the
/// board and Repertoires' two reading/tool panes retain useful space.
/// The breakpoint follows the text scale.
const navigationSideBySideMinWidth = 1480.0;

/// A reading pane needs room for a sentence, not only a legal move token.
const movesPaneComfortWidth = 280.0;

/// How wide the chapter outline between the list and the board starts out:
/// 220 leaves Repertoires' two tool panes their room at 1280px.
const outlineColumnWidth = 220.0;

/// How tall one row of the outline is, and how far a line sits in under the
/// chapter it belongs to.
const outlineRowHeight = 30.0;
const outlineIndent = 14.0;

/// The line under a chapter's name that says where it starts, and how its
/// moves are set: mono at the small size.
const outlineRootHeight = 16.0;
const outlineRootText = TextStyle(
  fontFamily: 'SourceCodePro',
  fontFamilyFallback: figurineFont,
  fontSize: 12,
);

/// The three widths a dialog comes in. Narrow asks for a name or a few
/// values: wide enough for a long chapter name, narrow enough not to fill
/// the window. Medium holds a form of several fields or a short list.
/// Wide puts a list beside what it shows, or a long form of rows.
const dialogNarrow = 360.0;
const dialogMedium = 480.0;
const dialogWide = 640.0;

/// How tall a dialog is that shows a list with room to scroll, such as a
/// file's earlier versions or the players read from pasted text.
const dialogListHeight = 420.0;

/// The list down the side of a wide dialog, beside what its row shows.
const dialogSideListWidth = 220.0;

/// Room for action labels with shortcuts in a separate right-hand gutter.
const actionMenuWidth = 260.0;

/// A menu row, in the top bar's menus and the right-click menus alike.
const menuRowHeight = 32.0;

/// How tall a dialog that asks the user to pick from a list is. Fixed, so the
/// list does not grow and shrink under the pointer as the search narrows it.
const choiceDialogHeight = 280.0;

/// The widest a typeable choice field's suggestions grow.
const choiceFieldMenuWidth = 280.0;

/// The Explorer's database box, when the databases do not fit side by side.
const explorerSourceFieldWidth = 160.0;

/// How wide a filter rule's rule box is, beside a field box that takes the
/// rest of the line.
const filterRuleWidth = 120.0;

/// How wide a filter rule's field box is when the rule is on one line.
const filterFieldWidth = 150.0;

/// The narrowest pane a filter rule's field, rule and value share a line
/// in; under it the value goes on a line of its own.
const filterRowWidth = 440.0;

/// How tall the line that counts the games a filter keeps is: a text
/// button's height, so `Clear` coming and going moves nothing under it.
const filterCountHeight = 40.0;

/// How wide the mark of the colour a player had is, in a list of their
/// games.
const sideMarkSize = 10.0;

/// The tallest the box of an engine's own output grows under a failed
/// registration before it scrolls: about a dozen mono lines.
const engineOutputHeight = 200.0;

/// How big an icon is. Icons sit with the text they label, so they follow
/// the type scale rather than Material's default 24.
abstract final class IconSize {
  /// In a button beside body text.
  static const action = 18.0;

  /// The tick in a menu row, and the gap held for it where there is none.
  static const menu = 16.0;

  /// The arrow beside the column a table is sorted by, at the small size.
  static const sort = 12.0;
}

/// The bundled chess figurines (♔♕♖♗♘), drawn where the text face has none,
/// so moves in figurine notation look the same on every machine.
const figurineFont = ['NotoSansSymbols2'];

/// Moves, FENs and evaluations share one monospace style.
const monoText = TextStyle(
  fontFamily: 'SourceCodePro',
  fontFamilyFallback: figurineFont,
  fontSize: 13,
);

/// The reading column's own two sizes: moves in mono at 16 with its line
/// height, prose upright in the text face. A comment is read, so it gets a
/// book's measure rather than the column's width.
const readingMoveText = TextStyle(
  fontFamily: 'SourceCodePro',
  fontFamilyFallback: figurineFont,
  fontSize: 16,
  height: 1.7,
);

/// The main line's moves among its variations': the same face, a step
/// bolder.
const mainLineWeight = TextStyle(fontWeight: FontWeight.w600);
const readingProseText = TextStyle(fontSize: 16, height: 1.55);

/// What a move's glyph means, beside the move under the board: the prose
/// face a step down, so it reads as a gloss rather than a second move.
const readingGlossText = TextStyle(fontSize: 14, height: 1.55);
const proseMaxWidth = 640.0;

/// The room around one move in the moves: enough that the eye parts the
/// tokens, little enough that a line still reads as a line.
const moveTokenPadding = EdgeInsets.symmetric(horizontal: 4, vertical: 1);

/// The same in a side line, whose notes run on between its moves: the lines
/// stay as far apart as prose does, with the prose's own spaces between.
const moveInTextPadding = EdgeInsets.symmetric(horizontal: 2);

/// A move's number, drawn in towards the move so that the two read as one:
/// a whole monospaced space, after a full stop with most of its width empty,
/// parts them further than one move is from the next.
TextStyle moveNumberGap(TextStyle move) => TextStyle(
  letterSpacing: -0.08 * move.fontSize!,
  wordSpacing: -0.25 * move.fontSize!,
);

/// The corners of a move's tint, under the pointer or for the move shown.
const moveTokenRadius = BorderRadius.all(Radius.circular(3));

/// The accent seen through, in three strengths: under the pointer (a move
/// hovered, a row dragged lines would land on, a focused tab), one of
/// several picked (lines picked with Ctrl or Shift, a switch that is on)
/// and the move at the cursor. A selected row is not tinted: it is filled in
/// Selection Grey ([ColorScheme.secondaryContainer]).
final hoverTint = _accent.withValues(alpha: 0.1);
final selectedTint = _accent.withValues(alpha: 0.25);
final cursorTint = _accent.withValues(alpha: 0.35);

/// The border of the pane the keys go to when there are several: a
/// brighter grey than the others', not a colour.
final activePaneBorder = _muted.withValues(alpha: 0.55);

/// The reading column is a card: its corners, and the room between its
/// edge and the words. A pane narrower than [readingRoomyWidth] keeps half
/// of it, or a third of the pane would be margin.
const readingCardRadius = 8.0;
const readingCardInset = Space.xl;
const readingNarrowInset = Space.m;
const readingRoomyWidth = 360.0;
double readingInsetIn(double width) =>
    width < readingRoomyWidth ? readingNarrowInset : readingCardInset;

/// Where a page of moves holds still: a move the cursor reaches between
/// these heights of the pane stays put; one outside them is brought to
/// [readingBroughtTo], with what follows it below.
const readingStillFrom = 0.08;
const readingStillTo = 0.7;
const readingBroughtTo = 0.25;

/// A diagram drawn in a comment: a position the author put there to be
/// looked at, so bigger than a hover board and smaller than the board.
const diagramSize = 160.0;

/// Below this side the board is too small to play on: in a window that
/// short it takes the room kept for the note under it.
const boardCrampedSide = 300.0;

/// While the engine is off a quiet board smaller than this grows into the
/// engine's room, no further: a larger one keeps its size either way.
const boardComfortSide = 480.0;

/// The narrowest the rows under the board get, however small it is: the
/// move field, the game counter and the engine.
const underBoardMinWidth = 280.0;

/// The least room under the board worth showing the move's note in: its
/// move row and two lines of prose.
const moveNoteMinHeight = 120.0;

/// How far a variation block sits in from the line it interrupts, and how
/// much of the page the nested ones may take: deeper lines keep the last
/// indent, so a course eleven lines deep still has room for its words.
const variationIndent = 14.0;
const variationsShare = 0.2;

/// The row of first / back / forward / end buttons under the moves.
const navRowHeight = 36.0;

/// The least height the card's panes keep over the edit strip: a pane's tabs
/// and a few lines under them.
const cardPanesMinHeight = 3 * paneTabHeight;

/// What one of that row's buttons takes, and `Read | Edit` before them at
/// the normal text size: with less room the buttons go on a row of their own.
const navButtonWidth = 40.0;
const navSwitchWidth = 170.0;

/// The same for `Read | Edit | Train`.
const navTrainSwitchWidth = 230.0;

/// The compact engine header: a small switch and status, then one row per
/// line, each with a gutter this
/// wide for the score and the moves after it. The score is read there and
/// nowhere larger.
const engineBarHeight = 40.0;
const engineSwitchHeight = 18.0;

/// One engine line, chess or bughouse.
const engineRowHeight = 28.0;
const engineScoreWidth = 54.0;

/// The tab strip at the top of a pane whose content the user can switch —
/// Moves, Replies, Search in the reading card: the tabs share its width,
/// each one a target as big as a button, the chosen one filled. The line
/// is what shows where a dragged tab will land.
const paneTabHeight = 34.0;
const paneTabInset = 4.0;
const paneTabMaxWidth = 220.0;
const paneTabCloseSize = 26.0;
const paneTabRadius = 6.0;
const paneTabUnderline = 2.0;

/// The Search tab: its number fields, the table's header and rows, and
/// the columns for how often a reply is played and for the two values.
///
/// A pane narrower than its tab's least width scrolls sideways rather than
/// squeezing it: [actionPaneMinWidth] for most tabs, less for the two the
/// builder shows side by side, which are laid out to fit narrower.
const actionPaneMinWidth = 320.0;

/// The Audit tab's controls, its status and a finding or two; in a lower
/// pane they scroll as one.
const auditPaneMinHeight = 200.0;
const searchPaneMinWidth = 240.0;

/// How much of Repertoires' card the moves start with, beside Expectimax:
/// at the default 1280px window with the outline open that leaves the
/// Expectimax table its three value columns.
const builderMovesShare = 0.45;

const reviewGraphHeight = 160.0;

/// The room the review's button, its progress and `Annotate PGN` need on one
/// line; in less, the tick goes under the button.
const reviewControlsBreak = 340.0;

/// The review's marks, as the old viewer coloured them: blue ?!, amber ?,
/// red ??. The graph fills White's advantage light and Black's dark.
abstract final class ReviewColors {
  static const inaccuracy = Color(0xFF56B4E9);
  static const mistake = Color(0xFFE69F00);
  static const blunder = Color(0xFFE5534B);
  static const line = Color(0xFFD08030);
  static const whiteArea = Color(0xFFD6D6D8);
  static const blackArea = Color(0xFF080808);
  static const plot = Color(0xFF2E2E32);
}

const searchPaneMinHeight = 360.0;
const searchRecoveryMinHeight = 440.0;

/// The Expectimax tab's bar and the status line under it keep their height
/// and the button its width whatever it says, so nothing under or beside
/// them moves when a search starts, pauses or fails.
const searchBarHeight = 56.0;
const searchStatusHeight = 32.0;
const searchRunWidth = 148.0;
const searchDepthWidth = 84.0;

/// The bar's `Replies from` field sits beside the depth when the pane has
/// room for all controls at the current text size; otherwise it moves below.
const searchRepliesWidth = 176.0;
const searchRepliesRowHeight = 52.0;

const searchHeaderHeight = 24.0;
const searchRowHeight = 32.0;
const searchShareWidth = 48.0;
const searchValueWidth = 64.0;

/// The least the move's own column keeps: a pane with less to spare than
/// this leaves out Played.
const searchMoveWidth = 64.0;

/// The value before the search's line over the table: room for `+12.34`.
const searchLineScoreWidth = 52.0;

/// The Replies table: a row per move the model expects, as tall as an
/// engine row, with its share in a gutter as wide as an engine score.
const replyRowHeight = engineRowHeight;
const repliesStatusHeight = 44.0;
const replyShareWidth = engineScoreWidth;
const repliesMaxWidth = 440.0;

/// How many rows a line opens out to when its chevron is pressed.
const engineExpandedRows = 6;

/// How wide the board that floats beside a hovered move's pane is, and how
/// far from the pane it sits.
const previewBoardSize = 200.0;
const previewBoardGap = 6.0;

/// The pointer rests on a move this long before its board appears, so
/// sweeping across a line does not flash every position in it.
const previewDelay = Duration(milliseconds: 80);

/// The colours arrows and circles are drawn in: Lichess's four, a little
/// translucent. Green with no key held, red with Shift, blue with Alt, yellow
/// with Ctrl; the engine's threat is red too.
const shapeGreen = Color(0xCC15781B);
const shapeRed = Color(0xCCCC2222);
const shapeBlue = Color(0xCC003088);
const shapeYellow = Color(0xCCE6A800);

/// An engine's moves drawn on its board as lila draws them: its choice in
/// lila's pale blue, the moves close behind it in pale grey, each arrow as
/// wide as [engineArrowWidth] or thinner the further behind it is.
const engineBestArrow = Color(0x66003088);
const engineOtherArrow = Color(0x594A4A4A);

/// lila's engine arrow widths in sixty-fourths of a square: its choice
/// 15, another move 12 when level with it down to 2, and none drawn once
/// a move is [engineArrowCutoff] behind (half the difference in winning
/// chances).
const engineArrowWidth = 15.0;
const engineArrowCutoff = 0.2;

/// The board editor: its board, the column of controls beside it, the
/// and the width of a side's name before its castling boxes.
const editorBoardSize = 320.0;
const editorControlsWidth = 280.0;
const editorSideLabelWidth = 48.0;

/// The small board beside a FEN field that shows the position it holds.
const setupPreviewSize = 120.0;

/// What a dialog takes around its content: Material's inset from the window
/// and the dialog's own padding, on both sides.
const dialogRoom = 2 * (40.0 + 24.0);

/// How the board looks, resolved from the theme so a light theme can swap
/// it. The board itself is Lichess's `chessground`; this is the one place
/// that says what it draws with.
final class BoardTheme extends ThemeExtension<BoardTheme> {
  const BoardTheme({
    required this.lightSquare,
    required this.darkSquare,
    required this.lastMove,
    required this.selected,
    required this.validMove,
  });

  final Color lightSquare;
  final Color darkSquare;

  /// Laid over the from and to squares of the move just played.
  final Color lastMove;

  /// Laid over the square the user has picked a piece up from. Stronger
  /// than [lastMove], which it wins over.
  final Color selected;

  /// Full-square tint behind a selected piece's legal destinations.
  final Color validMove;

  /// How long a piece takes to slide to its square when the position
  /// changes. The route and menu motion is 150 ms and 100 ms; a piece is a
  /// smaller thing moving a shorter way.
  static const animation = Duration(milliseconds: 120);

  /// Everything the board is given: colours, pieces, and how it behaves
  /// under a mouse. Both sides may move, there are no premoves, and a
  /// dragged piece stays its own size under the pointer rather than
  /// growing above a finger. [coordinates] is the user's setting.
  ChessboardSettings settings({required bool coordinates}) =>
      ChessboardSettings(
        colorScheme: _colors,
        animationDuration: animation,
        // BoardView paints full-square hints behind the pieces.
        showValidMoves: false,
        dragTargetKind: DragTargetKind.none,
        enableCoordinates: coordinates,
        enablePremoves: false,
        dragFeedbackScale: 1,
        dragFeedbackOffset: Offset.zero,
      );

  /// The small board that floats under a hovered engine move: the same
  /// colours and pieces, no animation because it shows one position.
  StaticChessboardSettings get previewSettings => StaticChessboardSettings(
    colorScheme: _colors,
    animationDuration: Duration.zero,
  );

  ChessboardColorScheme get _colors {
    final plain = SolidColorChessboardBackground(
      lightSquare: lightSquare,
      darkSquare: darkSquare,
    );
    return ChessboardColorScheme(
      lightSquare: lightSquare,
      darkSquare: darkSquare,
      background: plain,
      whiteCoordBackground: SolidColorChessboardBackground(
        lightSquare: lightSquare,
        darkSquare: darkSquare,
        coordinates: true,
      ),
      blackCoordBackground: SolidColorChessboardBackground(
        lightSquare: lightSquare,
        darkSquare: darkSquare,
        coordinates: true,
        orientation: Side.black,
      ),
      lastMove: HighlightDetails(solidColor: lastMove),
      selected: HighlightDetails(solidColor: selected),
      validMoves: validMove,
      validPremoves: validMove,
    );
  }

  @override
  BoardTheme copyWith({
    Color? lightSquare,
    Color? darkSquare,
    Color? lastMove,
    Color? selected,
    Color? validMove,
  }) => BoardTheme(
    lightSquare: lightSquare ?? this.lightSquare,
    darkSquare: darkSquare ?? this.darkSquare,
    lastMove: lastMove ?? this.lastMove,
    selected: selected ?? this.selected,
    validMove: validMove ?? this.validMove,
  );

  @override
  BoardTheme lerp(BoardTheme? other, double t) {
    if (other == null) return this;
    return BoardTheme(
      lightSquare: Color.lerp(lightSquare, other.lightSquare, t)!,
      darkSquare: Color.lerp(darkSquare, other.darkSquare, t)!,
      lastMove: Color.lerp(lastMove, other.lastMove, t)!,
      selected: Color.lerp(selected, other.selected, t)!,
      validMove: Color.lerp(validMove, other.validMove, t)!,
    );
  }

  static BoardTheme of(BuildContext context) =>
      Theme.of(context).extension<BoardTheme>()!;
}

/// The bar between two panes the user can drag: one pixel of line, with a
/// grab strip either side of it so it can be found with a mouse.
const paneDividerWidth = 1.0;
const paneDividerGrab = 4.0;

/// Narrower than this and a list is unreadable, a board unplayable, a
/// paragraph a ribbon.
const paneMinWidth = 180.0;
const boardPaneMinWidth = 320.0;

const readingPaneMinWidth = 300.0;

/// The board and the card beside it: the least the columns left of them
/// leave.
const workspaceMinWidth =
    boardPaneMinWidth + paneDividerWidth + readingPaneMinWidth;

/// The room the edit strip needs to stay on one line: its own buttons and
/// the save state, and those with Discard and Save after them. In less, they
/// go under each other.
const editStripBreak = 200.0;
const editStripHeldBreak = 360.0;

/// One of the six glyph buttons in the edit strip.
const glyphButtonWidth = 36.0;
const glyphButtonHeight = 30.0;

/// The six on one line, with the rules between and around them.
const glyphRowWidth = 6 * glyphButtonWidth + 7;

/// What the dividers between panes look like: the outline colour, the
/// accent while one is being dragged.
MultiSplitViewThemeData paneTheme(ColorScheme scheme) =>
    MultiSplitViewThemeData(
      dividerThickness: paneDividerWidth,
      dividerHandleBuffer: paneDividerGrab,
      dividerPainter: DividerPainters.background(
        color: scheme.outline,
        highlightedColor: scheme.primary,
      ),
    );

/// Charcoal surfaces with a bright cornflower blue accent, colour kept for meaning.
const _surface = Color(0xFF1B1B1D);
const _panel = Color(0xFF242427);
const _selection = Color(0xFF38383D);

/// The reading card, near black under the moves: what gives the reading
/// pane its look.
const _reading = Color(0xFF0C0C0E);
const _outline = Color(0xFF3A3A3E);
const _text = Color(0xFFE6E6E8);
const _muted = Color(0xFF9A9AA0);

/// Slate blue, not signal blue: it marks what can be clicked without
/// pulling the eye to it (owner, 2026-09-28).
const _accent = Color(0xFF8EAAD2);

/// A muted deep blue under light words: the primary action still reads
/// first, without shouting (5.8:1 for the label).
const _accentFill = Color(0xFF3A5A85);

/// A control that cannot be used now: legible at 4:1, plainly not on.
const _disabledFill = Color(0xFF2C2C30);
const _disabledText = Color(0xFF8A8A90);
const _buttonOutline = Color(0xFF5A5A60);

const _board = BoardTheme(
  lightSquare: Color(0xFFF0D9B5),
  darkSquare: Color(0xFFB58863),
  lastMove: Color(0x559BC700),
  selected: Color(0x669BC700),
  validMove: Color(0x4014551E),
);

/// The dark workspace. Type is Inter at 14/13/12 with Source Code Pro for
/// moves.
ThemeData darkTheme() {
  const scheme = ColorScheme.dark(
    surface: _surface,
    onSurface: _text,
    primary: _accent,
    onPrimary: _surface,
    secondary: _accent,
    outline: _outline,
    outlineVariant: _outline,
    surfaceContainerLow: _surface,
    surfaceContainer: _surface,
    surfaceContainerHigh: _panel,
    surfaceContainerHighest: _panel,
    surfaceContainerLowest: _reading,
    onSurfaceVariant: _muted,
    secondaryContainer: _selection,
    onSecondaryContainer: _text,
  );
  final base = ThemeData(
    colorScheme: scheme,
    fontFamily: 'Inter',
    fontFamilyFallback: figurineFont,
    scaffoldBackgroundColor: _surface,
    dividerColor: _outline,
    useMaterial3: true,
    splashFactory: NoSplash.splashFactory,
    highlightColor: Colors.transparent,
  );
  return base.copyWith(
    textTheme: _sized(base.textTheme),
    filledButtonTheme: FilledButtonThemeData(style: _filled),
    outlinedButtonTheme: OutlinedButtonThemeData(style: _outlined),
    textButtonTheme: TextButtonThemeData(style: _textButton),
    menuTheme: MenuThemeData(
      style: MenuStyle(
        backgroundColor: const WidgetStatePropertyAll(_panel),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(vertical: Space.xs),
        ),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(readingCardRadius),
            side: const BorderSide(color: _outline),
          ),
        ),
      ),
    ),
    // Every field is an outlined box with its name on the border: the
    // search, choice and number controls and a dialog's text fields alike.
    inputDecorationTheme: const InputDecorationTheme(
      isDense: true,
      border: OutlineInputBorder(),
    ),
    popupMenuTheme: _popupMenu(_sized(base.textTheme)),
    dialogTheme: _dialog(_sized(base.textTheme)),
    // A selected tile is filled in Selection Grey, its words in ink: the
    // same as every other selected row, not words in the accent.
    listTileTheme: const ListTileThemeData(
      selectedTileColor: _selection,
      selectedColor: _text,
    ),
    menuButtonTheme: MenuButtonThemeData(
      style: ButtonStyle(
        minimumSize: const WidgetStatePropertyAll(
          Size(actionMenuWidth, menuRowHeight),
        ),
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: Space.l),
        ),
        textStyle: WidgetStatePropertyAll(_sized(base.textTheme).bodySmall),
        visualDensity: VisualDensity.standard,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
    ),
    sliderTheme: _slider,
    // The snackbar is pale, and the default action colour is paler still.
    extensions: const [_board],
  );
}

/// A slider sits in a row as tall as an engine line: a thin grey track,
/// a light round thumb, no tick marks and no bubble, since the row writes
/// its value beside it.
final _slider = SliderThemeData(
  trackHeight: 2,
  activeTrackColor: _muted,
  inactiveTrackColor: _outline,
  thumbColor: _text,
  overlayColor: const Color(0x14E6E6E8),
  thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
  overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
  tickMarkShape: SliderTickMarkShape.noTickMark,
  showValueIndicator: ShowValueIndicator.never,
);

/// Button words are medium weight at the body size: thin words in a thin
/// outline are what made the old buttons look switched off. A button's style
/// replaces the text around it instead of adding to it, so it names the font.
const _buttonLabel = TextStyle(
  fontFamily: 'Inter',
  fontFamilyFallback: figurineFont,
  fontSize: 14,
  fontWeight: FontWeight.w600,
);

/// Filled: white on the darker accent.
final _filled = ButtonStyle(
  textStyle: const WidgetStatePropertyAll(_buttonLabel),
  backgroundColor: _whenOn(_accentFill, _disabledFill),
  foregroundColor: _whenOn(_text, _disabledText),
);

WidgetStateProperty<Color> _whenOn(Color on, Color off) =>
    WidgetStateProperty.resolveWith(
      (states) => states.contains(WidgetState.disabled) ? off : on,
    );

/// Outlined: near-white words in a grey line that can be seen.
final _outlined = ButtonStyle(
  textStyle: const WidgetStatePropertyAll(_buttonLabel),
  foregroundColor: WidgetStateProperty.resolveWith(
    (states) => states.contains(WidgetState.disabled) ? _disabledText : _text,
  ),
  side: WidgetStateProperty.resolveWith(
    (states) => BorderSide(
      color: states.contains(WidgetState.disabled)
          ? _disabledFill
          : _buttonOutline,
    ),
  ),
);

/// Text buttons stay in the accent, at the medium weight.
final _textButton = ButtonStyle(
  textStyle: const WidgetStatePropertyAll(_buttonLabel),
  foregroundColor: WidgetStateProperty.resolveWith(
    (states) => states.contains(WidgetState.disabled) ? _disabledText : null,
  ),
);

/// The type scale, sized from the styles the theme built rather than from
/// bare ones: a fresh TextStyle carries no family, and a style put into the
/// theme without one is text in whatever font the platform falls back to.
TextTheme _sized(TextTheme base) => base.copyWith(
  titleMedium: base.titleMedium?.copyWith(
    fontSize: 18,
    fontWeight: FontWeight.w600,
  ),
  bodyMedium: base.bodyMedium?.copyWith(fontSize: 14),
  bodySmall: base.bodySmall?.copyWith(fontSize: 13, color: _muted),
  labelSmall: base.labelSmall?.copyWith(fontSize: 12, color: _muted),
);

/// The small body size in ink rather than muted, for a detail that is the
/// row's content: a name or a value the row exists to show.
TextStyle? bodySmallInk(ThemeData theme) =>
    theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurface);

/// The settings dialog: full-width search above categories and a scrollable
/// settings list. Rows stack their controls when text needs more room.
const settingsDialogWidth = 760.0;
const settingsDialogHeight = 440.0;
const settingsListWidth = 180.0;
const settingRowHeight = 52.0;
const settingInlineWidth = 420.0;
const settingNumberWidth = 64.0;
const settingSecretWidth = 200.0;

/// A typeable choice in a settings row: wide enough for an engine's name.
const settingChoiceWidth = 240.0;

/// How tall one row of a list is — a study, its chapters, the games of a
/// file. Small enough that a long list is one screen, tall enough to hit.
const listRowHeight = 34.0;

/// A row of two lines: a name over what is known of it.
const twoLineRowHeight = 44.0;

/// The box the puzzle filters take a number of days in.
const dayCountWidth = 44.0;

/// The Puzzle tab's feedback lines and its star row keep these heights
/// whether they hold anything or not, so the buttons under them never move.
const feedbackLineHeight = 40.0;
const starRowHeight = 36.0;

/// How wide the number in front of a game in a list is: room for four
/// digits, which a downloaded collection needs.
const gameOrdinalWidth = 40.0;

/// How wide the typeable game number under the board is: four digits.
const gameNumberWidth = 52.0;

/// The typed-move field under the board: room for `exd8=Q+` and no more,
/// so the game counter beside it fits on a board 280 pixels wide.
const moveFieldWidth = 112.0;

/// The Explorer tab's table: the move gutter, the games gutter, the header
/// row over them, and the height of one filter chip. The result bar sits after the
/// games, no wider than [explorerBarMaxWidth]: a bar across the whole card
/// is a stripe the eye reads before the moves.
const explorerMoveWidth = 64.0;
const explorerGamesWidth = 96.0;

/// The widest the end of the Explorer tab's source row grows — the
/// filters' summary or what a source on this machine is over — so the
/// databases keep the rest of the row.
const explorerTrailingMaxWidth = 220.0;
const explorerBarMaxWidth = 220.0;

/// The narrowest table with room for a result bar; in less, the move takes
/// the rest of the row.
const explorerBarBreak = 240.0;
const explorerBarHeight = 16.0;
const explorerHeaderHeight = 22.0;
const explorerChipHeight = 32.0;

/// The explorer Book's table: the lines gutter and the files column; the move
/// gutter is the explorer's, and how the line goes on takes the rest.
const treeLinesWidth = 56.0;
const treeFilesWidth = 140.0;

/// The three parts of a result bar, kept dimmer than the moves beside them:
/// White's wins a soft grey, draws a mid grey, Black's wins a step above
/// the reading card. Each part's number is in its own ink, quiet on all
/// three.
const resultBarWhite = Color(0xFFA4A4AA);
const resultBarWhiteInk = Color(0xFF1B1B1D);
const resultBarDraw = Color(0xFF55555B);
const resultBarDrawInk = Color(0xFFC4C4C8);
const resultBarBlack = Color(0xFF2A2A2E);
const resultBarBlackInk = Color(0xFF9A9AA0);

/// The number in a bar part: mono at the small size.
const resultBarText = TextStyle(fontFamily: 'SourceCodePro', fontSize: 12);

/// The Bughouse mode's boards, as large as the window leaves room for
/// between these: one board alone may grow larger than two side by side.
const labBoardMin = 200.0;
const labBoardMax = 480.0;
const labOneBoardMax = 720.0;

/// What the board column needs with both boards besides the boards and
/// their hands: the board's name above and the engine's rows under it.
const labBoardChrome = labBoardLabelHeight + 3 * engineRowHeight + 9;
const labBoardLabelHeight = 22.0;

/// The narrowest the right-hand panel may become before the boards shrink,
/// and the widest it grows beside both boards and beside board 1 alone,
/// where its engine lines can use the room.
const labPanelMinWidth = 440.0;
const labPanelMaxWidth = 480.0;
const labOneBoardPanelMaxWidth = 640.0;

/// The gap between the two boards, and between the boards and the panel.
const labBoardGap = 20.0;
const labColumnGap = 16.0;

/// A hand beside a board: the turn dot, the seat's letter with both boards,
/// then the pocket, its pieces as large as the board's squares, and the
/// room around them.
const labSeatPadding = 8.0;

/// Half of [labSeatPadding]: a seat's hands take it above and below.
const labSeatInset = labSeatPadding / 2;
const labTurnDot = 11.0;

/// A seat's clock, at the end of its hand's row under the player's name:
/// mono at the reading size, as a clock is read at a glance. A hand shorter
/// than [labSeatTwoLines] has the name beside the clock instead.
const labClockText = TextStyle(
  fontFamily: 'SourceCodePro',
  fontSize: 16,
  fontWeight: FontWeight.w600,
  height: 1.2,
);
const labSeatTwoLines = 40.0;

/// The row over the Bughouse moves that says which game they are, and the
/// room its `‹ n of N ›` takes at the row's start.
const labGameRowHeight = 36.0;
const labGameStepperWidth = 168.0;

/// The − and + in a pocket slot's upper corners while the pointer is over
/// it: a dark chip with a white sign, about two fifths of the slot
/// within these bounds.
const labHandStepMin = 16.0;
const labHandStepMax = 24.0;
const labHandStep = Color(0xE01B1B1D);
const labHandStepInk = Color(0xFFFFFFFF);

/// A bughouse engine line's score gutter.
const labScoreWidth = 60.0;

/// The Bughouse table of what one more piece in hand is worth: a gap over
/// it, its title, a header of piece images and a row each for White and
/// Black, the side's name in a gutter before five value columns. It keeps
/// its whole height while the engine is on, values or not.
const labValuesTitleHeight = 20.0;
const labValuesRowHeight = 24.0;
const labValuesPiece = 20.0;
const labValuesSideWidth = 44.0;

/// Narrower than [labValuesWordsWidth] (two boards in the panel), the
/// rows name their colour by its dot in [labValuesDotWidth], leaving the
/// values room at [labValuesText], the label size in mono.
const labValuesWordsWidth = 260.0;
const labValuesDotWidth = 16.0;
const labValuesText = TextStyle(
  fontFamily: 'SourceCodePro',
  fontFamilyFallback: figurineFont,
  fontSize: 12,
);

/// The widest the table grows: compact beside the lines, as lila's own
/// tables are, rather than spread across the panel.
const labValuesMaxWidth = 300.0;
const labValuesHeight = Space.s + labValuesTitleHeight + 3 * labValuesRowHeight;

/// The engine's score beside its switch, in mono at the title size.
const labPearlWidth = 72.0;
const labPearlText = TextStyle(
  fontFamily: 'SourceCodePro',
  fontSize: 18,
  fontWeight: FontWeight.w600,
);

/// The turn dot of the seat to move: White's plain white, Black's black in
/// a grey ring so it shows on the dark panel. A fact, not decoration.
const labWhiteDot = Color(0xFFFFFFFF);
const labBlackDot = Color(0xFF000000);
const labBlackDotRing = Color(0xFF5A5A60);

/// A move pointed at in a table, or the squares a picked-up reserve piece
/// can be dropped on: Lichess's pale blue.
const labHintColor = Color(0x99003088);

/// A player's reserve, drawn as lila's crazyhouse pocket: five piece slots
/// in a mid-grey well, shaded along its top edge as lila's inset pocket is,
/// a slot brighter under the pointer when its piece can be dropped. An
/// empty slot keeps its place with a faint piece.
const labPocketWell = LinearGradient(
  begin: Alignment.topCenter,
  end: Alignment.bottomCenter,
  stops: [0, 0.14],
  colors: [Color(0xFF5F5F5F), Color(0xFF888888)],
);
const labPocketHover = Color(0xFFAAAAAA);
const labPocketEmptyOpacity = 0.1;

/// A reserve piece's count: white bold on lila's orange accent, in the
/// slot's lower right corner. It is the number the player reads while
/// choosing a drop.
const labPocketCount = Color(0xFFD64F00);
const labPocketCountText = TextStyle(
  color: Color(0xFFFFFFFF),
  fontWeight: FontWeight.w700,
  height: 1,
  shadows: [Shadow(offset: Offset(0, 1), blurRadius: 1)],
);

/// The count's text for a slot [slot] pixels wide: about a quarter of the
/// slot, never under the 12px floor.
TextStyle labPocketCountStyle(double slot) =>
    labPocketCountText.copyWith(fontSize: (slot * 0.28).clamp(12, 17));

/// The opening books: a repertoire's or a chapter's row, and how far a
/// chapter sits in from its repertoire.
const bookRowHeight = 36.0;
const bookChapterIndent = 28.0;

/// A person’s column in Players: room for a line of moves beside its two
/// number gutters, and for the three names of its list switch.
const double playerColumnWidth = 300;

/// A choice held at the top of that column while its lists scroll.
const pinnedChoiceHeight = 40.0;

/// The gutters of the positions table: how many games reached a position,
/// and how the player scored from it.
const positionGamesWidth = 56.0;
const positionScoreWidth = 52.0;

/// The Players page: how wide its list grows in a wide window, the
/// search box at the head of its actions, the column a person's saved games
/// are written in and their Prepared tick's, and the row width under which
/// the games go below the name instead of beside it.
const playersPageWidth = 1040.0;
const playersSearchWidth = 320.0;
const personGamesWidth = 280.0;
const personPreparedWidth = 104.0;
const personRowBreak = 720.0;

/// A named control on one line of a column or a dialog: the row, and the
/// width a typeable choice takes at its end, which is a number stepper's.
const fieldRowHeight = 36.0;

/// The Databases page's rules column: a rule's field, rule and value on
/// one line ([filterRowWidth]) with room to spare.
const databaseFiltersWidth = 460.0;

/// The narrowest Databases page that puts the rules beside the games;
/// under it they stack.
const databaseColumnsWidth = 900.0;
const fieldControlWidth = 144.0;

/// The bar that says a download or an engine pass is running: a line, not
/// a stripe.
const progressLineHeight = 2.0;

/// The line that says what could not be done: two lines of small text, so
/// a long reason is cut rather than pushing what is under it down.
const problemLineHeight = 36.0;

/// The mark on the move a puzzle is about, in the review's colours: the
/// same blue, amber and red the game review draws them in.
Color mistakeColor(String glyph) => switch (glyph) {
  '??' => ReviewColors.blunder,
  '?' => ReviewColors.mistake,
  '?!' => ReviewColors.inaccuracy,
  _ => _text,
};

/// The move numbers of a game read in the card: there to count by, so a
/// step quieter than the moves.
const readingNumberColor = _muted;

/// Keyboard cursor on a chessboard square.
const boardFocusWidth = 3.0;

const double moveFeedbackHeight = 36;

/// A dialog is a raised panel like a menu: graphite, a 1px outline and the
/// reading card's radius, with no shadow and no tint, titled in the 18px
/// title style.
DialogThemeData _dialog(TextTheme text) => DialogThemeData(
  backgroundColor: _panel,
  surfaceTintColor: Colors.transparent,
  shadowColor: Colors.transparent,
  elevation: 0,
  shape: RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(readingCardRadius),
    side: const BorderSide(color: _outline),
  ),
  titleTextStyle: text.titleMedium,
);

/// The right-click menus, drawn like the top bar's menus.
PopupMenuThemeData _popupMenu(TextTheme text) => PopupMenuThemeData(
  color: _panel,
  surfaceTintColor: Colors.transparent,
  menuPadding: const EdgeInsets.symmetric(vertical: Space.xs),
  shape: RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(readingCardRadius),
    side: const BorderSide(color: _outline),
  ),
  labelTextStyle: WidgetStateProperty.resolveWith(
    (states) => text.bodySmall?.copyWith(
      color: states.contains(WidgetState.disabled) ? _disabledText : _text,
    ),
  ),
);
