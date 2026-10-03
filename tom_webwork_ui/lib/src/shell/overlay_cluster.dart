import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../controller/workspace_controller.dart';
import 'app_state.dart';
import 'document_switcher.dart';

extension on WebworkOverlayCorner {
  Alignment get alignment => switch (this) {
    WebworkOverlayCorner.topLeft => Alignment.topLeft,
    WebworkOverlayCorner.topRight => Alignment.topRight,
    WebworkOverlayCorner.bottomLeft => Alignment.bottomLeft,
    WebworkOverlayCorner.bottomRight => Alignment.bottomRight,
  };
}

/// The floating overlay button cluster (spec_app_shell §3.2, W8): hamburger,
/// switch-document and create-document, lower right and a column until the
/// user says otherwise.
///
/// The interaction contract, all of it on one gesture recognizer so a tap on
/// a button and a hold on the cluster cannot both fire:
///
/// - **tap** activates the button under the finger;
/// - **hold, then move** relocates the cluster, which follows the finger and
///   snaps to the nearest corner on release;
/// - **hold for [holdToToggle] without moving** toggles row ↔ column;
/// - **[idleDim] without a touch** dims the cluster to [dimmedOpacity]; a
///   touch restores it — and still activates what it touched, because a dimmed
///   cluster is a quieter one, not a disabled one.
///
/// Corner and arrangement are the workspace controller's, so they persist as
/// device settings through `WebworkLayoutPersistence` exactly as the side
/// panel's width does.
///
/// The buttons carry semantic labels rather than tooltips: a Material tooltip
/// is itself a long-press recognizer, and on the cluster it would win the
/// gesture arena against the hold that relocates it.
class WebworkOverlayCluster extends StatefulWidget {
  /// How long the cluster waits without a touch before it dims.
  static const idleDim = Duration(seconds: 3);

  /// How long a hold without moving lasts before it toggles the arrangement.
  static const holdToToggle = Duration(seconds: 2);

  /// The cluster's opacity while dimmed (§3.2: "~40 %").
  static const dimmedOpacity = 0.4;

  /// The gap between the cluster and the edges of the area it overlays.
  static const margin = 16.0;

  const WebworkOverlayCluster({super.key});

  @override
  State<WebworkOverlayCluster> createState() => _WebworkOverlayClusterState();
}

class _WebworkOverlayClusterState extends State<WebworkOverlayCluster> {
  Timer? _idle;
  Timer? _hold;
  bool _dimmed = false;

  /// Where the finger took hold, in this widget's coordinates.
  Offset _grab = Offset.zero;

  /// How far the finger has carried the cluster from its corner; null while
  /// it sits there. A translation rather than a re-parenting, so the gesture
  /// that is dragging the cluster keeps its recognizer to the end.
  Offset? _dragBy;
  bool _dragging = false;

  @override
  void initState() {
    super.initState();
    _armIdle();
  }

  @override
  void dispose() {
    _idle?.cancel();
    _hold?.cancel();
    super.dispose();
  }

  void _armIdle() {
    _idle?.cancel();
    _idle = Timer(WebworkOverlayCluster.idleDim, () {
      if (mounted) setState(() => _dimmed = true);
    });
  }

  void _wake() {
    if (_dimmed) setState(() => _dimmed = false);
    _armIdle();
  }

  WebworkWorkspaceController get _workspace =>
      WebworkAppState.of(context).workspace;

  Offset _local(Offset global) {
    final box = context.findRenderObject() as RenderBox?;
    return box?.globalToLocal(global) ?? global;
  }

  void _holdStarted(LongPressStartDetails details) {
    // No dimming in the middle of a hold: the hand is on the cluster.
    _idle?.cancel();
    _grab = _local(details.globalPosition);
    _hold?.cancel();
    // The recognizer accepts after the platform's long-press timeout, so the
    // rest of the two seconds is measured from here.
    _hold = Timer(WebworkOverlayCluster.holdToToggle - kLongPressTimeout, () {
      if (!mounted || _dragging) return;
      final ws = _workspace;
      ws.setOverlayArrangement(
        ws.overlayArrangement == WebworkOverlayArrangement.column
            ? WebworkOverlayArrangement.row
            : WebworkOverlayArrangement.column,
      );
    });
  }

  void _holdMoved(LongPressMoveUpdateDetails details) {
    if (!_dragging) {
      if (details.offsetFromOrigin.distance <= kTouchSlop) return;
      _dragging = true;
      _hold?.cancel();
    }
    setState(() => _dragBy = _local(details.globalPosition) - _grab);
  }

  void _holdEnded(LongPressEndDetails details) {
    _hold?.cancel();
    if (_dragging) {
      final box = context.findRenderObject() as RenderBox?;
      final size = box?.size ?? Size.zero;
      final at = _local(details.globalPosition);
      final left = at.dx < size.width / 2;
      final top = at.dy < size.height / 2;
      _workspace.setOverlayCorner(switch ((top, left)) {
        (true, true) => WebworkOverlayCorner.topLeft,
        (true, false) => WebworkOverlayCorner.topRight,
        (false, true) => WebworkOverlayCorner.bottomLeft,
        (false, false) => WebworkOverlayCorner.bottomRight,
      });
    }
    setState(() {
      _dragging = false;
      _dragBy = null;
    });
    _armIdle();
  }

  void _holdCancelled() {
    _hold?.cancel();
    if (_dragging || _dragBy != null) {
      setState(() {
        _dragging = false;
        _dragBy = null;
      });
    }
    _armIdle();
  }

  @override
  Widget build(BuildContext context) {
    final ws = WebworkAppState.of(context).workspace;
    final cluster = Listener(
      onPointerDown: (_) => _wake(),
      child: RawGestureDetector(
        gestures: {
          LongPressGestureRecognizer:
              GestureRecognizerFactoryWithHandlers<LongPressGestureRecognizer>(
                LongPressGestureRecognizer.new,
                (recognizer) => recognizer
                  ..onLongPressStart = _holdStarted
                  ..onLongPressMoveUpdate = _holdMoved
                  ..onLongPressEnd = _holdEnded
                  ..onLongPressCancel = _holdCancelled,
              ),
        },
        child: AnimatedOpacity(
          key: const Key('webwork-overlay-cluster'),
          opacity: _dimmed ? WebworkOverlayCluster.dimmedOpacity : 1,
          duration: const Duration(milliseconds: 200),
          child: _Buttons(arrangement: ws.overlayArrangement),
        ),
      ),
    );

    return Align(
      alignment: ws.overlayCorner.alignment,
      child: Padding(
        padding: const EdgeInsets.all(WebworkOverlayCluster.margin),
        child: Transform.translate(
          offset: _dragBy ?? Offset.zero,
          child: cluster,
        ),
      ),
    );
  }
}

class _Buttons extends StatelessWidget {
  final WebworkOverlayArrangement arrangement;

  const _Buttons({required this.arrangement});

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    final actions = app.actions;
    Widget button({
      required String id,
      required String label,
      required IconData icon,
      required VoidCallback? onPressed,
    }) => Semantics(
      label: label,
      button: true,
      child: FloatingActionButton.small(
        key: Key('webwork-overlay-$id'),
        heroTag: 'webwork-overlay-$id',
        onPressed: onPressed,
        child: Icon(icon),
      ),
    );

    final scaffold = Scaffold.maybeOf(context);
    final buttons = <Widget>[
      button(
        id: 'menu',
        label: 'Menu',
        icon: Icons.menu,
        onPressed: scaffold != null && scaffold.hasEndDrawer
            ? scaffold.openEndDrawer
            : null,
      ),
      // The switcher is the shell's own (W9): it needs no host, only the open
      // documents, so it is enabled whether or not one is bound.
      button(
        id: 'switch',
        label: 'Switch document',
        icon: Icons.swap_horiz,
        onPressed: () => showWebworkDocumentSwitcher(context),
      ),
      button(
        id: 'new',
        label: 'New document',
        icon: Icons.add,
        onPressed: actions == null ? null : () => actions.newDocument(context),
      ),
    ];
    final spaced = <Widget>[
      for (var i = 0; i < buttons.length; i++) ...[
        if (i > 0) const SizedBox.square(dimension: 8),
        buttons[i],
      ],
    ];
    return arrangement == WebworkOverlayArrangement.column
        ? Column(mainAxisSize: MainAxisSize.min, children: spaced)
        : Row(mainAxisSize: MainAxisSize.min, children: spaced);
  }
}
