import 'package:chessground/chessground.dart';
import 'package:dartchess/dartchess.dart' show Piece, Role, Side;
import 'package:flutter/material.dart';

import '../../chess/bughouse/hypebeast.dart';
import '../../chess/bughouse/table.dart';
import '../../ui/theme.dart';

/// What one more piece in hand is worth on [board], as HypeBeast measured
/// it: a column per piece, pawn to queen under the pieces the hands show, a
/// row for White and one for Black, each cell how much better that side
/// stands with one more of the piece, in pawns (`+1.6`), `Mate` when the
/// piece makes a mate possible, `…` while the first values are awaited
/// ([awaiting]) and `—` when the engine gave none. Each cell says it in
/// words on hover. It is always [labValuesHeight] tall, so nothing under it
/// moves when values arrive.
class PieceValuesTable extends StatelessWidget {
  const PieceValuesTable({
    super.key,
    required this.board,
    required this.values,
    required this.awaiting,
  });

  final BoardNumber board;
  final PieceValues? values;
  final bool awaiting;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final label = theme.textTheme.labelSmall;
    return SizedBox(
      height: labValuesHeight,
      child: Padding(
        padding: const EdgeInsets.only(top: Space.s),
        child: Column(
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
            SizedBox(
              height: labValuesRowHeight,
              child: Row(
                children: [
                  const SizedBox(width: labValuesSideWidth),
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
            for (final side in Side.values)
              SizedBox(
                height: labValuesRowHeight,
                child: Row(
                  children: [
                    SizedBox(
                      width: labValuesSideWidth,
                      child: Text(_side(side), style: label, maxLines: 1),
                    ),
                    for (final role in handRoles)
                      Expanded(child: _cell(side, role, muted)),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _cell(Side side, Role role, Color muted) {
    final values = this.values;
    final gain = values?.gain(side, role);
    final text = switch (gain) {
      PieceGain(mate: true) => 'Mate',
      PieceGain(:final cp?) => pawnsText(cp),
      _ when values == null && awaiting => '…',
      _ => '—',
    };
    final shown = Align(
      alignment: Alignment.centerRight,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerRight,
        child: Text(
          text,
          style: monoText.copyWith(
            color: gain == null ? muted : null,
            fontWeight: gain?.mate ?? false ? FontWeight.w600 : null,
          ),
          maxLines: 1,
        ),
      ),
    );
    if (text == '…') return shown;
    return Tooltip(
      message: valueHint(side, role, board, gain, values?.depth),
      waitDuration: previewDelay,
      child: shown,
    );
  }
}

/// Centipawns as pawns to one decimal, with a sign (`+1.6`, `-0.4`), and
/// `0.0` for what rounds to nothing.
String pawnsText(int cp) {
  final tenths = (cp / 10).round();
  if (tenths == 0) return '0.0';
  final text = (tenths.abs() / 10).toStringAsFixed(1);
  return tenths > 0 ? '+$text' : '-$text';
}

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

String _side(Side side) => side == Side.white ? 'White' : 'Black';

String _name(Role role) => switch (role) {
  Role.pawn => 'Pawn',
  Role.knight => 'Knight',
  Role.bishop => 'Bishop',
  Role.rook => 'Rook',
  Role.queen => 'Queen',
  Role.king => 'King',
};
