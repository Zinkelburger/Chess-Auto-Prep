import 'package:flutter/material.dart';

/// [name] on one line, cut before what parts it from the names whose first
/// [start] letters are the same, when that is far enough along to be cut off:
/// past what [fits].
Widget alikeName(
  String name,
  int start, {
  int fits = longStart,
  TextStyle? style,
}) {
  var end = start < fits ? 0 : name.lastIndexOf(' ', start);
  // `2` alone says little: `Part 2`.
  if (end > 0 && name.length - end <= _shortEnd) {
    end = name.lastIndexOf(' ', end - 1);
  }
  return end <= 0
      ? Text(
          name,
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.ellipsis,
          style: style,
        )
      : CutName(name.substring(0, end), name.substring(end), style: style);
}

/// A start shorter than this is told from the next by what fits in a row.
const longStart = 16;

const _shortEnd = 5;

/// A name that others near it start the same way, cut before its [end],
/// which is what tells it from them: `LTR King's I… 2 - Gawain Jones`.
class CutName extends StatelessWidget {
  const CutName(this.start, this.end, {super.key, this.style});

  final String start;
  final String end;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) => Semantics(
    label: '$start$end',
    excludeSemantics: true,
    child: LayoutBuilder(
      builder: (context, room) => Row(
        children: [
          Flexible(
            child: Text(
              start,
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.ellipsis,
              style: style,
            ),
          ),
          // A long end leaves the start enough to be known by.
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: room.maxWidth * _endAtMost),
            child: Text(
              end,
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.ellipsis,
              style: style,
            ),
          ),
        ],
      ),
    ),
  );

  static const _endAtMost = 0.7;
}
