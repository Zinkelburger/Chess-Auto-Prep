import 'package:flutter/material.dart';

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

/// A dialog's fields, which scroll where the window is too low for them all.
///
/// Then a scrollbar beside them says there is more; with room for all there
/// is none. The first field's name, which sits on its border, has the room
/// it needs over it.
class DialogFields extends StatefulWidget {
  const DialogFields({super.key, required this.child});

  final Widget child;

  @override
  State<DialogFields> createState() => _DialogFieldsState();
}

class _DialogFieldsState extends State<DialogFields> {
  final _scroll = ScrollController();
  bool _more = false;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// Heard after the layout it tells of, so the scrollbar's room is made in
  /// the frame after.
  bool _measured(ScrollMetricsNotification heard) {
    final more = heard.metrics.maxScrollExtent > 0;
    if (heard.depth == 0 && more != _more) setState(() => _more = more);
    return false;
  }

  @override
  Widget build(BuildContext context) =>
      NotificationListener<ScrollMetricsNotification>(
        onNotification: _measured,
        child: Scrollbar(
          controller: _scroll,
          thumbVisibility: true,
          child: SingleChildScrollView(
            controller: _scroll,
            padding: EdgeInsets.only(
              top: Space.s * textScaleOf(context),
              right: _more ? Space.l : 0,
            ),
            child: widget.child,
          ),
        ),
      );
}
