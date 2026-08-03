import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../lifecycle/save_flow.dart';
import 'app_state.dart';

/// The four corners the phone overlay cluster can snap to (§3.2).
enum WebworkOverlayCorner { topLeft, topRight, bottomLeft, bottomRight }

extension _CornerAlignment on WebworkOverlayCorner {
  Alignment get alignment => switch (this) {
        WebworkOverlayCorner.topLeft => Alignment.topLeft,
        WebworkOverlayCorner.topRight => Alignment.topRight,
        WebworkOverlayCorner.bottomLeft => Alignment.bottomLeft,
        WebworkOverlayCorner.bottomRight => Alignment.bottomRight,
      };
}

/// The floating overlay button cluster (spec_app_shell §3.2): switch-document,
/// create-document and save, anchored lower-right by default. The cluster is
/// draggable to any corner (snap on release) and toggles between a row and a
/// column arrangement on a long press (> 2 s).
class WebworkOverlayCluster extends StatefulWidget {
  const WebworkOverlayCluster({super.key});

  @override
  State<WebworkOverlayCluster> createState() => _WebworkOverlayClusterState();
}

class _WebworkOverlayClusterState extends State<WebworkOverlayCluster> {
  WebworkOverlayCorner _corner = WebworkOverlayCorner.bottomRight;
  Axis _axis = Axis.vertical;

  void _toggleAxis() => setState(
        () => _axis = _axis == Axis.vertical ? Axis.horizontal : Axis.vertical,
      );

  void _snapTo(Offset globalOffset, Size size, BuildContext context) {
    final box = context.findRenderObject() as RenderBox?;
    final local = box?.globalToLocal(globalOffset) ?? globalOffset;
    final left = local.dx < size.width / 2;
    final top = local.dy < size.height / 2;
    setState(() {
      _corner = switch ((top, left)) {
        (true, true) => WebworkOverlayCorner.topLeft,
        (true, false) => WebworkOverlayCorner.topRight,
        (false, true) => WebworkOverlayCorner.bottomLeft,
        (false, false) => WebworkOverlayCorner.bottomRight,
      };
    });
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = Size(constraints.maxWidth, constraints.maxHeight);
        final cluster = _Buttons(axis: _axis, onLongPress: _toggleAxis);
        return Align(
          alignment: _corner.alignment,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Draggable<Object>(
              feedback: Material(color: Colors.transparent, child: cluster),
              childWhenDragging: const SizedBox.shrink(),
              onDragEnd: (details) => _snapTo(details.offset, size, context),
              child: cluster,
            ),
          ),
        );
      },
    );
  }
}

class _Buttons extends StatelessWidget {
  final Axis axis;
  final VoidCallback onLongPress;

  const _Buttons({required this.axis, required this.onLongPress});

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    final actions = app.actions;
    final buttons = <Widget>[
      FloatingActionButton.small(
        key: const Key('webwork-overlay-switch'),
        heroTag: 'webwork-overlay-switch',
        tooltip: 'Switch document',
        onPressed:
            actions == null ? null : () => actions.switchDocument(context),
        child: const Icon(Icons.swap_horiz),
      ),
      FloatingActionButton.small(
        key: const Key('webwork-overlay-new'),
        heroTag: 'webwork-overlay-new',
        tooltip: 'New document',
        onPressed: actions == null ? null : () => actions.newDocument(context),
        child: const Icon(Icons.add),
      ),
      FloatingActionButton.small(
        key: const Key('webwork-overlay-save'),
        heroTag: 'webwork-overlay-save',
        tooltip: 'Save',
        // Enabled on an active tab alone: saving needs no host (see
        // [WebworkShellActions]).
        onPressed: app.workspace.activeTab == null
            ? null
            : () => runWebworkSave(context),
        child: const Icon(Icons.save),
      ),
    ];
    final spaced = <Widget>[
      for (var i = 0; i < buttons.length; i++) ...[
        if (i > 0) const SizedBox.square(dimension: 8),
        buttons[i],
      ],
    ];

    final arranged = axis == Axis.vertical
        ? Column(mainAxisSize: MainAxisSize.min, children: spaced)
        : Row(mainAxisSize: MainAxisSize.min, children: spaced);

    // Hold > 2 s toggles the row/column arrangement (§3.2) — a longer press
    // than the default so it does not clash with a normal tap-and-hold drag.
    return RawGestureDetector(
      gestures: {
        LongPressGestureRecognizer:
            GestureRecognizerFactoryWithHandlers<LongPressGestureRecognizer>(
          () => LongPressGestureRecognizer(
            duration: const Duration(seconds: 2),
          ),
          (recognizer) => recognizer.onLongPress = onLongPress,
        ),
      },
      child: arranged,
    );
  }
}
