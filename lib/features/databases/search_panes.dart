import 'dart:async';

import 'package:flutter/material.dart';

import '../../chess/game_filter.dart';
import '../../storage/master_corpus.dart';
import '../../ui/listening_state.dart';
import '../../ui/segments.dart';
import '../../ui/theme.dart';
import '../../ui/toggle_chip.dart';
import '../../workspace/book/book_moves.dart';
import '../../workspace/explorer/filter_rules.dart';
import 'database_library.dart';
import 'found_moves.dart';
import 'position_board.dart';
import 'shown_game.dart';

enum _Pane { moves, filters, game }

/// Over the list of games: what they played from the position, and beside
/// it the rules or the moves of the game on the board. Where the two do not
/// fit side by side they are three answers of one switch.
///
/// While games are not indexed, the way to index them is over what they
/// played; with only one pane up it is over whichever that is, as long as
/// the search misses games for it.
///
/// A game put on the board brings its moves up, and the pane that was there
/// comes back when it goes.
class SearchPanes extends StatefulWidget {
  const SearchPanes({
    super.key,
    required this.library,
    required this.board,
    required this.book,
    required this.onOpen,
  });

  final DatabaseLibrary library;
  final PositionBoard board;
  final BookMoves book;
  final ValueChanged<CorpusGame> onOpen;

  @override
  State<SearchPanes> createState() => _SearchPanesState();
}

class _SearchPanesState extends State<SearchPanes>
    with ListeningState<SearchPanes> {
  _Pane _pane = _Pane.moves;
  _Pane _before = _Pane.moves;
  bool _shown = false;

  @override
  Listenable listenableOf(SearchPanes widget) => widget.board;

  /// The page comes back to the game that was on the board.
  @override
  void initState() {
    super.initState();
    _shown = widget.board.game != null;
    if (_shown) _pane = _Pane.game;
  }

  @override
  void changed() {
    final shown = widget.board.game != null;
    if (shown == _shown) return;
    setState(() {
      _shown = shown;
      if (shown) {
        _before = _pane;
        _pane = _Pane.game;
      } else if (_pane == _Pane.game) {
        _pane = _before;
      }
    });
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, room) {
      final beside = room.maxWidth >= databasePanesWidth;
      final up = beside && _pane == _Pane.moves ? _Pane.filters : _pane;
      final chosen = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: filterCountHeight,
            child: Align(
              alignment: Alignment.centerLeft,
              child: Segments<_Pane>(
                segments: [
                  if (!beside)
                    const ButtonSegment(
                      value: _Pane.moves,
                      label: Text('Moves'),
                    ),
                  const ButtonSegment(
                    value: _Pane.filters,
                    label: Text('Filters'),
                  ),
                  ButtonSegment(
                    value: _Pane.game,
                    label: const Text('Game'),
                    enabled: widget.board.game != null,
                  ),
                ],
                selected: up,
                onChanged: (pane) => setState(() => _pane = pane),
              ),
            ),
          ),
          if (!beside && (up == _Pane.moves || _missesGames))
            IndexPrompt(library: widget.library),
          Expanded(child: _body(up)),
        ],
      );
      if (!beside) return chosen;
      return Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: room.maxWidth * databaseMovesShare,
            child: FoundMoves(
              library: widget.library,
              board: widget.board,
              book: widget.book,
              prompts: true,
            ),
          ),
          const VerticalDivider(width: Space.l),
          Expanded(child: chosen),
        ],
      );
    },
  );

  /// Whether the search is one that skips the games not indexed.
  bool get _missesGames {
    final rules = widget.library.filter.rules;
    return rules.position != null || rules.readsShape;
  }

  Widget _body(_Pane pane) => switch (pane) {
    _Pane.moves => FoundMoves(
      library: widget.library,
      board: widget.board,
      book: widget.book,
      prompts: false,
    ),
    _Pane.filters => _Filters(library: widget.library),
    _Pane.game => ShownGame(
      library: widget.library,
      board: widget.board,
      onOpen: widget.onOpen,
    ),
  };
}

/// The rules and the order of the list.
class _Filters extends StatelessWidget {
  const _Filters({required this.library});
  final DatabaseLibrary library;

  /// The headers the database does not keep.
  static const _unkept = {'Opening'};

  @override
  Widget build(BuildContext context) {
    final filter = library.filter;
    return SingleChildScrollView(
      child: FilterRules(
        filter: filter.rules,
        fields: [
          for (final MapEntry(:key, :value) in filterFields.entries)
            if (!_unkept.contains(key)) value,
        ],
        valuesOf: (_) => const [],
        onEdit: library.editRules,
        onApply: (rules) => unawaited(library.applyRules(rules)),
        between: [
          ToggleChip(
            label: 'Strongest first',
            selected: filter.strongestFirst,
            onSelected: (value) => unawaited(
              library.search(filter.copyWith(strongestFirst: value, offset: 0)),
            ),
          ),
        ],
      ),
    );
  }
}
