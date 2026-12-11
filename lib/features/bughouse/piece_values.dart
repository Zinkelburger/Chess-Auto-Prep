import 'package:chessground/chessground.dart';
import 'package:dartchess/dartchess.dart' show Piece, Role, Side;
import 'package:flutter/material.dart';

import '../../chess/bughouse/hypebeast.dart';
import '../../chess/bughouse/table.dart';
import '../../ui/theme.dart';

/// What one more piece in hand is worth on [board], as HypeBeast measured
/// it: a column per piece, pawn to queen under the pieces the hands show, a
/// row for White and one for Black, each cell how much better that side
/// stands with one more of the piece, in pawns (`+1.6`, `+13`), `Mate` when
/// the piece makes a mate possible, `…` while the first values are awaited
/// ([awaiting]) and `—` when the engine gave none. Each cell says it in
/// words on hover. It is always [labValuesHeight] tall, so nothing under it
/// moves when values arrive.
///
/// On a board where the side to move is checkmated ([mated]) there is no
/// move to value: every cell is `–` whatever the engine sent, and a line
/// under the title says why, which makes the table that much taller from
/// the first frame on.
class PieceValuesTable extends StatelessWidget {
  const PieceValuesTable({
    super.key,
    required this.board,
    required this.values,
    required this.awaiting,
    this.mated,
  });

  final BoardNumber board;
  final PieceValues? values;
  final bool awaiting;

  /// The side to move on [board] when it is checkmated there; null when it
  /// is not.
  final Side? mated;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final label = theme.textTheme.labelSmall;
    return SizedBox(
      height: mated == null ? labValuesHeight : null,
      child: Padding(
        padding: const EdgeInsets.only(top: Space.s),
        child: Align(
          alignment: Alignment.topLeft,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: labValuesMaxWidth),
            child: LayoutBuilder(
              builder: (context, room) => _rows(
                label: label,
                muted: muted,
                words: room.maxWidth >= labValuesWordsWidth,
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// The title, the pieces and a row per colour, the colour named in
  /// [words] when there is room, else by its dot.
  Widget _rows({
    required TextStyle? label,
    required Color muted,
    required bool words,
  }) {
    final side = words ? labValuesSideWidth : labValuesDotWidth;
    final mated = this.mated;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: labValuesTitleHeight,
          child: Text(
            'One more piece in hand',
            style: label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        if (mated != null)
          Text(matedNote(mated), style: label?.copyWith(color: muted)),
        SizedBox(
          height: labValuesRowHeight,
          child: Row(
            children: [
              SizedBox(width: side),
              for (final role in handRoles)
                Expanded(
                  child: Semantics(
                    label: _name(role),
                    child: ExcludeSemantics(
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: PieceWidget(
                          piece: Piece(color: Side.white, role: role),
                          size: labValuesPiece,
                          pieceAssets: PieceSet.cburnettAssets,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        for (final colour in Side.values)
          SizedBox(
            height: labValuesRowHeight,
            child: Row(
              children: [
                SizedBox(
                  width: side,
                  child: words
                      ? Text(_side(colour), style: label, maxLines: 1)
                      : _ColourDot(colour),
                ),
                for (final role in handRoles)
                  Expanded(child: _cell(colour, role, muted)),
              ],
            ),
          ),
      ],
    );
  }

  Widget _cell(Side side, Role role, Color muted) {
    final checkmated = mated != null;
    final values = checkmated ? null : this.values;
    final gain = values?.gain(side, role);
    final text = switch (gain) {
      PieceGain(mate: true) => 'Mate',
      PieceGain(:final cp?) => pawnsText(cp),
      _ when checkmated => '–',
      _ when values == null && awaiting => '…',
      _ => '—',
    };
    final shown = Padding(
      padding: const EdgeInsets.only(left: tightInset),
      child: Align(
        alignment: Alignment.centerRight,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerRight,
          child: Text(
            text,
            style: labValuesText.copyWith(
              color: gain == null ? muted : null,
              fontWeight: gain?.mate ?? false ? FontWeight.w600 : null,
            ),
            maxLines: 1,
          ),
        ),
      ),
    );
    // The line under the title says why a mated board's cells are empty.
    if (text == '…' || checkmated) return shown;
    return Tooltip(
      message: valueHint(side, role, board, gain, values?.depth),
      waitDuration: previewDelay,
      child: shown,
    );
  }
}

/// Centipawns as pawns to one decimal, with a sign (`+1.6`, `-0.4`), `0.0`
/// for what rounds to nothing, and whole pawns from ten up (`+13`, `-40`),
/// so no value is wider than `Mate` and two boards' narrow columns keep a
/// gap between them. The hover keeps the decimal.
String pawnsText(int cp) {
  final tenths = (cp / 10).round();
  if (tenths == 0) return '0.0';
  final text = tenths.abs() >= 100
      ? '${(cp.abs() / 100).round()}'
      : (tenths.abs() / 10).toStringAsFixed(1);
  return tenths > 0 ? '+$text' : '-$text';
}

/// Why a board where [side] is to move and checkmated has no values.
String matedNote(Side side) =>
    '${_side(side)} is checkmated, so there is no move to value.';

/// A cell of the table in words: what one more [role] in [side]'s hand
/// does on [board], and how deep it was measured.
String valueHint(
  Side side,
  Role role,
  BoardNumber board,
  PieceGain? gain,
  int? depth,
) {
  final who = _side(side);
  final where = board.label.toLowerCase();
  final piece = _name(role).toLowerCase();
  final measured = depth == null ? '' : ' Measured to depth $depth.';
  if (gain == null) {
    return 'HypeBeast gave no value for one more $piece for $who.';
  }
  if (gain.mate) {
    return '$who can mate on $where with one more $piece in hand.$measured';
  }
  final tenths = (gain.cp! / 10).round();
  if (tenths == 0) {
    return '$who stands no better on $where with one more $piece in '
        'hand.$measured';
  }
  final pawns = (tenths.abs() / 10).toStringAsFixed(1);
  final unit = pawns == '1.0' ? 'pawn' : 'pawns';
  final way = tenths > 0 ? 'better' : 'worse';
  return '$who stands $pawns $unit $way on $where with one more $piece '
      'in hand.$measured';
}

/// A colour by its dot, as the hands mark the player on move: white, or
/// black in a grey ring.
class _ColourDot extends StatelessWidget {
  const _ColourDot(this.side);

  final Side side;

  @override
  Widget build(BuildContext context) => Semantics(
    label: _side(side),
    child: Align(
      alignment: Alignment.centerLeft,
      child: Container(
        width: labTurnDot,
        height: labTurnDot,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: side == Side.white ? labWhiteDot : labBlackDot,
          border: side == Side.black
              ? Border.all(color: labBlackDotRing)
              : null,
        ),
      ),
    ),
  );
}

String _side(Side side) => side == Side.white ? 'White' : 'Black';

String _name(Role role) => switch (role) {
  Role.pawn => 'Pawn',
  Role.knight => 'Knight',
  Role.bishop => 'Bishop',
  Role.rook => 'Rook',
  Role.queen => 'Queen',
  Role.king => 'King',
};
