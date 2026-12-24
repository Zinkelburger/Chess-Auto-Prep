import 'dart:math';

/// The tabs a row shows, from the [first] on, and how wide each is.
typedef TabFit = ({int first, List<double> widths});

/// Fits tabs that would like to be [natural] wide into [room], as a browser
/// does: all of them whole while they fit; else the others give way evenly,
/// down to [least], to the [selected] one, which is always there and whole;
/// else as many as fit in a run around it, the rest behind a button [more]
/// wide. A null [least] never cuts a tab short: names of one word read
/// better whole behind the button than halved in the row.
///
/// [from] is where the run started before; it moves only as far as brings
/// the selected tab into it, so picking a tab in sight moves none.
TabFit fitTabs(
  List<double> natural, {
  required int selected,
  required double room,
  required double more,
  double? least,
  int from = 0,
}) {
  final total = natural.fold(0.0, (sum, width) => sum + width);
  if (total <= room) return (first: 0, widths: natural);
  final whole = min(natural[selected], room);
  if (least != null) {
    final others = _shrunk(natural, selected, whole, room - whole, least);
    if (others != null) return (first: 0, widths: others);
  }
  double widthOf(int index) => index == selected
      ? min(natural[index], max(0, room - more))
      : min(natural[index], least ?? natural[index]);
  // The run from [first] that fits beside the button.
  int endOf(int first) {
    var used = 0.0;
    var end = first;
    while (end < natural.length && used + widthOf(end) <= room - more) {
      used += widthOf(end++);
    }
    return end;
  }

  var first = min(from, selected);
  while (first < selected && endOf(first) <= selected) {
    first++;
  }
  // No gap at the end while tabs before the run would fill it.
  while (first > 0 && endOf(first - 1) == natural.length) {
    first--;
  }
  final end = max(endOf(first), selected + 1);
  final run = natural.sublist(first, end);
  final at = selected - first;
  final given = room - more;
  return (
    first: first,
    widths: least == null
        ? [for (var i = first; i < end; i++) widthOf(i)]
        : _shrunk(run, at, widthOf(selected), given - widthOf(selected), 0) ??
              run,
  );
}

/// The widths with every tab but [selected] cut to one most that makes them
/// fill [room]; null when that would be under [least].
List<double>? _shrunk(
  List<double> natural,
  int selected,
  double whole,
  double room,
  double least,
) {
  final others = [
    for (final (i, width) in natural.indexed)
      if (i != selected) width,
  ]..sort();
  var left = room;
  var most = double.infinity;
  for (final (i, width) in others.indexed) {
    final share = left / (others.length - i);
    if (width > share) {
      most = share;
      break;
    }
    left -= width;
  }
  if (most < least) return null;
  return [
    for (final (i, width) in natural.indexed)
      i == selected ? whole : min(width, most),
  ];
}
