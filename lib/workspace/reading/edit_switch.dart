import 'package:flutter/material.dart';

import '../../ui/segments.dart';
import '../document/document_session.dart';

/// What is being done with the document on the board.
enum CardSide { read, edit, train }

/// `Read | Edit` at the foot of the card in the PGN Viewer and Study, and
/// `Read | Edit | Train` in Repertoires: the one control that says what is
/// being done with the document. Reading keeps what is done on the board off
/// the file until it is saved; editing opens the strip of glyphs and the
/// note, and saves every change as it is made; training asks for the moves
/// and changes nothing.
class EditSwitch extends StatelessWidget {
  const EditSwitch({
    super.key,
    required this.session,
    required this.editing,
    this.training,
    this.onTurn,
  });

  final DocumentSession session;
  final ValueNotifier<bool> editing;

  /// Whether Train is up, in the mode that has it; null where there is none.
  final bool? training;

  /// Turns the card where it has Train too. Null turns [editing].
  final ValueChanged<CardSide>? onTurn;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([session, editing]),
    builder: (context, _) {
      final turn = onTurn;
      return Segments<CardSide>(
        segments: [
          const ButtonSegment(
            value: CardSide.read,
            label: Text('Read'),
            tooltip: 'Moves played stay off the file until you save them',
          ),
          ButtonSegment(
            value: CardSide.edit,
            label: const Text('Edit'),
            tooltip: session.readOnly == null
                ? 'Moves, notes and arrows save as you go'
                : 'This file is read-only: Save puts your changes elsewhere',
          ),
          if (training != null)
            const ButtonSegment(
              value: CardSide.train,
              label: Text('Train'),
              tooltip: 'Play the lines from memory; the file does not change',
            ),
        ],
        selected: training == true
            ? CardSide.train
            : editing.value
            ? CardSide.edit
            : CardSide.read,
        // Training goes on with nothing on the board, so its way back does.
        onChanged:
            turn ??
            (session.chapter == null || session.shownTo != null
                ? null
                : (side) => editing.value = side == CardSide.edit),
      );
    },
  );
}
