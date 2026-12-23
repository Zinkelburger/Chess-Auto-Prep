/// The three things the My games column lists, one at a time, under one
/// switch: the games with what the book says of each, the places they keep
/// leaving the book, and the puzzles made of their mistakes.
enum MyGamesPart {
  games('Games'),
  openings('Openings'),
  puzzles('Puzzles');

  const MyGamesPart(this.label);

  final String label;
}
