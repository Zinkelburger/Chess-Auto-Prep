/// The network that predicts which replies the opponent plays and how
/// often. One is chosen for the whole app: the Replies table, the gaps,
/// the Expectimax search and Player analysis all ask the same one.
enum OpponentModel {
  /// Maia 3: trained on Lichess games at every rating.
  maia('Maia'),

  /// DSC: trained on games between masters and fine-tuned on classical
  /// over-the-board play. Its makers measured it only at 2400 and above.
  dsc('DSC');

  const OpponentModel(this.label);

  /// What the app calls it wherever it is named.
  final String label;

  /// The model at one rating, as a status line names it: `Maia 2200`.
  String at(int elo) => '$label $elo';
}
