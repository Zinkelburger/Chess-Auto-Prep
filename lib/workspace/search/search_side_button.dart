import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/material.dart';

import '../../ui/app_icons.dart';
import '../../ui/app_keys.dart';
import '../../ui/theme.dart';
import '../document/document_session.dart';

/// The side a search is for, which is the bottom of the board, as a button
/// that turns the board to the other.
class SearchSideButton extends StatelessWidget {
  const SearchSideButton({
    super.key,
    required this.session,
    required this.enabled,
  });

  final DocumentSession session;

  /// Off while a search runs, which keeps the side it was started for.
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final white = session.orientation == Side.white;
    return Tooltip(
      message: AppKey.flip.tip(
        'Search for ${white ? 'Black' : 'White'} and turn the board',
      ),
      child: TextButton.icon(
        style: TextButton.styleFrom(
          visualDensity: VisualDensity.compact,
          padding: const EdgeInsets.symmetric(horizontal: Space.xs),
        ),
        onPressed: enabled ? session.flip : null,
        icon: const Icon(AppIcons.flip, size: IconSize.action),
        label: Text(
          white ? 'White' : 'Black',
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.ellipsis,
        ),
      ),
    );
  }
}
