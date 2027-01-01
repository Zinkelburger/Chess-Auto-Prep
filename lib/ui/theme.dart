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

/// How tall one row of the outline is, and how far a line sits in under the
/// chapter it belongs to.
const outlineRowHeight = 30.0;
const outlineIndent = 14.0;

/// The mark beside a chapter's name that folds the chapters in it.
const outlineFoldWidth = 20.0;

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

/// The top bar without the room around it: as tall as a button on it with the
/// room to press it.
const topBarHeight = 48.0;

/// A button of the top bar that opens a menu.
const menuButtonHeight = 30.0;

/// A menu row, in the top bar's menus and the right-click menus alike.
const menuRowHeight = 32.0;

/// How tall a dialog that asks the user to pick from a list is. Fixed, so the
/// list does not grow and shrink under the pointer as the search narrows it.
const choiceDialogHeight = 280.0;

/// The widest a typeable choice field's suggestions grow.
const choiceFieldMenuWidth = 280.0;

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

/// How wide one character of [monoText] is.
const monoCharacterWidth = 7.8;

/// The reading page, set as a chess book is: moves and words in one face, so
/// that a line of analysis and what is said of it read on as one text. In
/// tables and engine lines, where moves stand in columns, they are
/// [monoText].
const readingMoveText = TextStyle(
  fontFamily: 'Inter',
  fontFamilyFallback: figurineFont,
  fontSize: 16,
  height: 1.7,
);

/// The main line's moves among its comments and variations: a step bolder.
const mainLineWeight = TextStyle(fontWeight: FontWeight.w600);
const readingProseText = TextStyle(fontSize: 16, height: 1.55);

/// A side line, its moves and the notes among them: a step smaller than the
/// main line, and [sideLineInk] for its moves, muted ink for its words.
const sideLineText = TextStyle(
  fontFamily: 'Inter',
  fontFamilyFallback: figurineFont,
  fontSize: 15,
  height: 1.55,
);
final sideLineInk = Color.lerp(_text, _muted, 0.25)!;

/// What a move's glyph means, beside the move under the board: the prose
/// face a step down, so it reads as a gloss rather than a second move.
const readingGlossText = TextStyle(fontSize: 14, height: 1.55);
const proseMaxWidth = 600.0;

/// The room around one move in the moves: enough that the eye parts the
/// tokens, little enough that a line still reads as a line.
const moveTokenPadding = EdgeInsets.symmetric(horizontal: 4, vertical: 1);

/// The same in a side line, set in one text with its notes.
const moveInTextPadding = EdgeInsets.symmetric(horizontal: 2);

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

/// The reading card's corners, and the room between its edge and the words.
const readingCardRadius = 8.0;
const readingCardInset = Space.xl;

/// A diagram drawn in a comment: a position the author put there to be
/// looked at, so bigger than a hover board and smaller than the board.
const diagramSize = 160.0;

/// How far a variation block sits in from the line it interrupts. In a line
/// already [variationsWide] deep the next sits in by less, so that each of
/// eleven has a rule of its own and the words still have their room.
const variationIndent = 14.0;
const deepVariationIndent = 8.0;
const variationsWide = 3;

/// The row of first / back / forward / end buttons under the moves.
const navRowHeight = 36.0;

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

/// The strip of tabs over the window and at the top of a pane: how far a tab
/// is from its top, the corners of the chosen one, and the line that shows
/// where a dragged tab will land.
const paneTabHeight = 34.0;

/// What a line of the small body text takes, in a row that grows with larger
/// text by its words and not by the room around them.
const smallLineHeight = 18.0;
const paneTabInset = 4.0;
const paneTabMaxWidth = 220.0;
const paneTabCloseSize = 26.0;
const paneTabRadius = 6.0;
const paneTabUnderline = 2.0;

/// The dot of a tab with unsaved changes, in the place of its close button.
const unsavedDotSize = 8.0;

/// The arrows at the ends of a strip that scrolls, and how long one of them
/// takes to turn it.
const tabArrowWidth = 28.0;
const tabSlide = Duration(milliseconds: 120);

/// The Audit tab's controls, its status and a finding or two; in a lower
/// pane they scroll as one.
const auditPaneMinHeight = 200.0;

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
  static const plot = Color(0xFF363D45);
}

const searchPaneMinHeight = 360.0;
const searchRecoveryMinHeight = 440.0;

/// The Expectimax tab's bar and the status line under it keep their height
/// and the button its width whatever it says, so nothing under or beside
/// them moves when a search starts, pauses or fails. `Traps` beside it takes
/// at most so much.
const searchBarHeight = 56.0;
const searchStatusHeight = 32.0;
const searchRunWidth = 148.0;
const searchTrapsDoorWidth = 80.0;

/// The tab's Settings: the heading's line, a setting's, the boxes that hold
/// `until paused` and a database's name, and the widths below which the two
/// goals stand under each other and a value under its name.
const searchHeadingHeight = 40.0;
const searchSettingHeight = 32.0;
const searchDepthWidth = 124.0;
const searchRepliesWidth = 176.0;
const searchGoalsBreak = 400.0;
const searchSettingsBreak = 280.0;

const searchHeaderHeight = 24.0;
const searchRowHeight = 32.0;
const searchShareWidth = 48.0;
const searchValueWidth = 56.0;

/// The move, the likeliest reply, how much of that is how often, the button that says how many
/// traps a move sets with and without its word, how wide the move's column is
/// before it says whose turn it is, and the score before the line.
const searchMoveWidth = 56.0;
const searchReplyWidth = 92.0;
const searchOftenWidth = 32.0;
const searchTrapsWidth = 80.0;
const searchTrapCountWidth = 40.0;
const searchTurnWidth = 68.0;
const searchLineScoreWidth = 52.0;

/// The Replies table: a row per move the model expects, as tall as an
/// engine row, with its share in a gutter as wide as an engine score.
const replyRowHeight = engineRowHeight;
const repliesStatusHeight = 44.0;

/// The narrowest Replies line with room for the symbol on `Next gap`.
const repliesStatusBreak = 280.0;

/// The narrowest gap strip with its words and its buttons on one line.
const gapStripBreak = 360.0;
const replyShareWidth = engineScoreWidth;
const replyCoveredWidth = 48.0;

/// How many rows a line opens out to when its chevron is pressed.
const engineExpandedRows = 6;

/// The board floated beside a hovered move's pane, and its gap from it.
const previewBoardSize = 200.0;
const previewBoardGap = 6.0;

/// The pointer rests on a move this long before its board appears, so
/// sweeping across a line does not flash every position in it.
const previewDelay = Duration(milliseconds: 80);

/// The board editor's board, controls beside it and castling side names.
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
  /// growing above a finger. [coordinates] is the user's setting; [slide] is
  /// how long a move takes when it is not [animation].
  ChessboardSettings settings({
    required bool coordinates,
    Duration slide = animation,
  }) => ChessboardSettings(
    colorScheme: _colors,
    animationDuration: slide,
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

/// The card with one pane, the margin at its right included.
const readingPaneMinWidth = 320.0 + Space.l;

/// The board and the card beside it: the least the columns left of them
/// leave.
const workspaceMinWidth =
    boardPaneMinWidth + paneDividerWidth + readingPaneMinWidth;

/// The room the edit strip needs for what became of the words and the
/// buttons that answer it to be on one line. In less, they go under each
/// other.
const editStripBreak = 320.0;

/// One of the buttons in the edit strip, a square, and the corner of the
/// outline they share, which is that of the note's box under them.
const glyphButtonExtent = 28.0;
const glyphButtonRadius = 4.0;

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

/// Blue-grey surfaces, dark but not black, with colour kept for meaning.
const _surface = Color(0xFF1D2024);
const _panel = Color(0xFF2E333A);
const _selection = Color(0xFF3B434D);

/// The reading card, a step lighter than the window: a page lying on the
/// desk, not a hole in it.
const _reading = Color(0xFF252A2F);
const _outline = Color(0xFF414953);
const _text = Color(0xFFE8EAED);
const _muted = Color(0xFFAAB1BB);

/// A clear, light blue for what has the focus, is on, or is picked. Never
/// for words: those are ink, or muted.
const _accent = Color(0xFF93BDEB);

/// The same blue under light words, for the one primary action (4.7:1 for
/// the label).
const _accentFill = Color(0xFF356A9F);

/// A control that cannot be used now: legible at 4:1, plainly not on.
const _disabledFill = Color(0xFF2B3036);
const _disabledText = Color(0xFF9199A2);
const _buttonOutline = Color(0xFF6E7885);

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
    inputDecorationTheme: _field,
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

/// Every field is an outlined box with its name on the border: the search,
/// choice and number controls and a dialog's text fields alike. A field of
/// several lines has its name on the first, where the words will go, not in
/// the middle of the box.
final _field = InputDecorationTheme(
  isDense: true,
  border: const OutlineInputBorder(),
  alignLabelWithHint: true,
  floatingLabelStyle: WidgetStateTextStyle.resolveWith(
    (states) =>
        TextStyle(color: states.contains(WidgetState.error) ? null : _muted),
  ),
);

/// A slider sits in a row as tall as an engine line: a thin grey track,
/// a light round thumb, no tick marks and no bubble, since the row writes
/// its value beside it.
final _slider = SliderThemeData(
  trackHeight: 2,
  activeTrackColor: _muted,
  inactiveTrackColor: _outline,
  thumbColor: _text,
  overlayColor: const Color(0x14E8EAED),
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

/// An outlined button in a table's row: low enough for the row, its words the
/// size of a detail.
final rowButtonStyle = _outlined.copyWith(
  textStyle: WidgetStatePropertyAll(_buttonLabel.copyWith(fontSize: 12)),
  minimumSize: const WidgetStatePropertyAll(Size(0, Space.l)),
  padding: const WidgetStatePropertyAll(
    EdgeInsets.symmetric(horizontal: Space.s),
  ),
  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
  visualDensity: VisualDensity.standard,
);

/// Text buttons: words in ink on a faint fill, which says they can be clicked
/// without a line around them or words in a colour.
final _textButton = ButtonStyle(
  textStyle: const WidgetStatePropertyAll(_buttonLabel),
  foregroundColor: _whenOn(_text, _disabledText),
  iconColor: _whenOn(_muted, _disabledText),
  backgroundColor: _whenOn(_quietFill, Colors.transparent),
  overlayColor: WidgetStatePropertyAll(_text.withValues(alpha: 0.1)),
  shape: const WidgetStatePropertyAll(_InsetStadium()),
);

/// A stadium drawn a little inside its button, so that text buttons side by
/// side, whose words are kept apart by their padding, are seen apart too.
class _InsetStadium extends StadiumBorder {
  const _InsetStadium({super.side});

  static const _inset = 2.0;

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) =>
      super.getOuterPath(rect.deflate(_inset), textDirection: textDirection);

  @override
  StadiumBorder copyWith({BorderSide? side}) =>
      _InsetStadium(side: side ?? this.side);
}

/// The fill of a text button, over the window and a dialog alike.
final _quietFill = _text.withValues(alpha: 0.07);

/// Words in a table or a text that go somewhere when clicked: a line under
/// them, in the ink they stand in.
const linkText = TextStyle(
  decoration: TextDecoration.underline,
  decorationColor: _muted,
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
/// settings list. Tall enough for every place and for most places' rows at
/// once; it grows with the text as far as the window goes, and keeps
/// [settingsWindowGap] around it. Rows stack their controls when text needs
/// more room.
const settingsDialogWidth = 760.0;
const settingsDialogHeight = 600.0;
const settingsWindowGap = Space.xl;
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

/// The Traps list: the board on a row, and the most its way back to the
/// repertoire takes of the line that names the list.
const findBoardSize = 72.0;
const findsBackWidth = 132.0;

/// A row of two lines: a name over what is known of it.
const twoLineRowHeight = 44.0;

/// The box the puzzle filters take a number of days in.
const dayCountWidth = 44.0;

/// The Puzzle tab's feedback lines and its star row keep these heights
/// whether they hold anything or not, so the buttons under them never move.
const feedbackLineHeight = 40.0;
const starRowHeight = 36.0;

/// How wide the typeable game number under the board is: four digits.
const gameNumberWidth = 52.0;

/// A digit of the small body text, for a longer number than that.
const gameDigitWidth = 9.0;

/// The words of a move being typed: room for `exd8=Q+!` and no more.
const moveFieldWidth = 80.0;

/// The Explorer tab's table: the move gutter, the games gutter, the header
/// row over them, and the height of one filter chip. The result bar sits after the
/// games, no wider than [explorerBarMaxWidth]: a bar across the whole card
/// is a stripe the eye reads before the moves.
const explorerMoveWidth = 64.0;
const explorerGamesWidth = 96.0;

/// The mark after a row where it may be the word `gap` rather than a tick.
const explorerGapWidth = 28.0;

/// How wide a tooltip with a player's own note in it gets.
const tooltipMaxWidth = 320.0;

/// The widest the end of the Explorer tab's source row grows — the
/// filters' summary or what a source on this machine is over — so the
/// databases keep the rest of the row.
const explorerTrailingMaxWidth = 220.0;
const explorerBarMaxWidth = 220.0;

/// The narrowest table with room for a result bar; in less, the move takes
/// the rest of the row.
const explorerBarBreak = 240.0;

/// The narrowest table with room for each move's share beside its count and
/// the bar; in less, the count stands alone in [explorerCountWidth].
const explorerShareBreak = 300.0;
const explorerCountWidth = 44.0;
const explorerBarHeight = 16.0;
const explorerHeaderHeight = 22.0;
const explorerChipHeight = 32.0;

/// The explorer Book's table: the lines gutter and the files column; the move
/// gutter is the explorer's, and how the line goes on takes the rest.
const treeLinesWidth = 56.0;
const treeFilesWidth = 140.0;

/// The three parts of a result bar, kept dimmer than the moves beside them:
/// White's wins a soft grey, draws a mid grey, Black's wins well under
/// the reading card. Each part's number is in its own ink, quiet on all
/// three.
const resultBarWhite = Color(0xFFB4BAC2);
const resultBarWhiteInk = Color(0xFF1D2024);
const resultBarDraw = Color(0xFF5B636D);
const resultBarDrawInk = Color(0xFFE8EAED);
const resultBarBlack = Color(0xFF14171A);
const resultBarBlackInk = Color(0xFFAAB1BB);

/// The number in a bar part: mono at the small size.
const resultBarText = TextStyle(fontFamily: 'SourceCodePro', fontSize: 12);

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
/// how the player scored from it, and what the engine gives it.
const positionGamesWidth = 56.0;
const positionScoreWidth = 48.0;
const positionEvalWidth = 60.0;

/// The least room for a position's moves beside its numbers.
const positionMovesLeast = 72.0;

/// The gutters of the likely lines table: how often they go into a line and
/// how far the book goes there.
const likelyChanceWidth = 56.0;
const likelyBookWidth = 72.0;

/// The narrowest pane with a column for the games of each likely line.
const likelyCountBreak = 360.0;

/// The Players page: how wide its table grows in a wide window, the search
/// box over it, the columns of its numbers, its dates and its Prepared
/// ticks, its header, and the row width under which a person's accounts go
/// below the name instead of beside it.
const playersPageWidth = 1040.0;
const playersSearchWidth = 280.0;
const playersNumberWidth = 64.0;
const playersDateWidth = 96.0;
const playersTickWidth = 72.0;
const playersHeaderHeight = 32.0;
const personRowBreak = 560.0;

/// The people found for a name being typed: one of them, how many are in
/// sight at once, and the room to type another username beside the first.
const foundRowHeight = 48.0;
const foundRowsShown = 5;
const accountTypedWidth = 140.0;

/// A named control on one line of a column or a dialog: the row, and the
/// width a typeable choice takes at its end, which is a number stepper's.
const fieldRowHeight = 36.0;
const fieldControlWidth = 144.0;

/// The tournament setup: how wide a choice's box is at the end of its row,
/// and the least room its two columns of rows stand side by side in.
const tournamentChoiceWidth = 160.0;
const tournamentColumnsWidth = 560.0;

/// A tournament's games: the board of a last position, and the least room a
/// game stands beside another in.
const tournamentBoardSize = 92.0;
const tournamentGameWidth = 320.0;

/// A tick and its words.
const checkRowHeight = 32.0;

/// The Databases page: the part of its width the board may take, and in what
/// is left the table of moves beside the games. Where both do not fit side by
/// side the table is over them, with that part of the height; a game looked
/// at takes its own part of the table's column. Then the widest the player's
/// box grows, the least room beside it for its button and what is being done,
/// and how much of the rules shows before they scroll.
const databaseBoardShare = 0.44;
const databaseMovesShare = 0.44;
const databasePanesWidth = 620.0;
const databaseStackedShare = 0.42;
const databaseGameShare = 0.48;
const databasePlayerWidth = 360.0;
const databaseStatusWidth = 240.0;
const databaseRulesShare = 0.4;

/// The least room a row of games says three moves of each side in; in less
/// it says two.
const databaseLongRowWidth = 480.0;

/// The widest a page's sentence about what is not there yet runs.
const emptyPageWidth = 440.0;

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
