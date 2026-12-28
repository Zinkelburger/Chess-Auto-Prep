import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../chess/players/found_player.dart';
import '../../chess/players/master_names.dart';

/// Asks who a typed name or number could be; the answers may come twice,
/// the later ones in place of the earlier.
typedef FindPlayers = Stream<PlayersFound> Function(String typed);

/// The people US Chess and FIDE have for the name being typed: asked once
/// the typing rests, and an answer that a later question has overtaken is
/// dropped.
final class NameSearch extends ChangeNotifier {
  NameSearch(this._find);

  /// Null where there is nowhere to ask: nothing is then ever found.
  final FindPlayers? _find;

  static const _rest = Duration(milliseconds: 400);
  static const _leastLetters = 3, _leastDigits = 6;

  Timer? _waiting;
  StreamSubscription<PlayersFound>? _asked;

  List<FoundPlayer> players = const [];

  /// Why there is nobody to pick, once that is known.
  String? message;

  /// What the box says now. Those found for the letters before stay as long
  /// as they still fit, so the list narrows at once.
  void typed(String text) {
    _stop();
    final words = text.trim();
    message = null;
    players = [
      for (final player in players)
        if (typedIn(words, player.name) > 0) player,
    ];
    final least = RegExp(r'^\d+$').hasMatch(words)
        ? _leastDigits
        : _leastLetters;
    if (words.length < least) {
      players = const [];
    } else if (_find case final find?) {
      _waiting = Timer(_rest, () => _ask(find, words));
    }
    notifyListeners();
  }

  void _ask(FindPlayers find, String words) {
    _asked = find(words).listen((found) {
      players = found.players;
      message = players.isNotEmpty
          ? null
          : found.unreached.isEmpty
          ? 'Nobody found at US Chess or FIDE.'
          : '${found.unreached.join(' and ')} could not be reached.';
      notifyListeners();
    });
  }

  /// Nobody is being looked for any more.
  void clear() {
    _stop();
    players = const [];
    message = null;
    notifyListeners();
  }

  void _stop() {
    _waiting?.cancel();
    unawaited(_asked?.cancel());
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }
}
