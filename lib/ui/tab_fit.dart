import 'dart:math';

/// How wide each tab of a row is that would like to be [natural] wide, in
/// [room]: as a browser has them, whole while they all fit, else all cut to
/// one most, whichever is up, so that picking one moves none. None is cut
/// below [least], and with no [least] none is cut at all; what then takes more
/// than [room] scrolls.
List<double> fitTabs(
  List<double> natural, {
  required double room,
  double? least,
}) {
  final total = natural.fold(0.0, (sum, width) => sum + width);
  if (least == null || total <= room) return natural;
  var left = room;
  var most = 0.0;
  for (final (at, width) in ([...natural]..sort()).indexed) {
    most = left / (natural.length - at);
    if (width > most) break;
    left -= width;
  }
  // Whole pixels, for the lines between the tabs to be sharp.
  most = max(most.floorToDouble(), least);
  return [for (final width in natural) min(width, most)];
}
