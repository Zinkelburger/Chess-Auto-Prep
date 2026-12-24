import 'package:flutter/widgets.dart';

import 'text_scale.dart';
import 'theme.dart';

/// What a dialog shows, in one of its three widths ([dialogNarrow],
/// [dialogMedium], [dialogWide]).
///
/// The width, and the height of one that holds a list, are for the normal
/// text size and grow with it, so larger words get the same room; the
/// window keeps both inside itself.
class DialogContent extends StatelessWidget {
  const DialogContent({
    super.key,
    this.width = dialogNarrow,
    this.height,
    required this.child,
  });

  final double width;
  final double? height;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scale = textScaleOf(context);
    return SizedBox(
      width: width * scale,
      height: height == null ? null : height! * scale,
      child: child,
    );
  }
}
