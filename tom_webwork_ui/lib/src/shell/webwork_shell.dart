import 'package:flutter/material.dart';

import '../collaboration/annotation_indicator.dart';
import '../controller/workspace_controller.dart';
import 'app_state.dart';
import 'desktop_shell.dart';
import 'phone_shell.dart';

/// The root Webwork shell (spec_app_shell §1.1): picks the desktop/tablet or
/// phone layout by the **shortest window side** against the 600-lp breakpoint,
/// so a rotated tablet stays on the desktop shell but a phone (either
/// orientation) gets the phone shell.
///
/// Provide the [WebworkAppState] with [WebworkAppScope] above this widget (the
/// standalone app host does this in `main`).
///
/// Stateful for one reason: it is the shell's only permanent widget, so it is
/// the one place that can raise a dialog for something that failed *between*
/// frames. D11 §5 requires an unopenable collaboration store to be reported
/// rather than silently swapped for the other backend, and the failure happens
/// inside an async open the user did not initiate from a button — there is no
/// call site with a `BuildContext` to raise it from.
class WebworkShell extends StatefulWidget {
  const WebworkShell({super.key});

  /// The layout mode for a window of [size] (§1.1).
  static WebworkLayoutMode layoutFor(Size size) =>
      size.shortestSide < kWebworkPhoneBreakpoint
          ? WebworkLayoutMode.phone
          : WebworkLayoutMode.desktop;

  @override
  State<WebworkShell> createState() => _WebworkShellState();
}

class _WebworkShellState extends State<WebworkShell> {
  WebworkAppState? _app;

  /// True while a dialog is on screen, so the listener does not stack a second
  /// one behind it. `reportWebworkAnnotationErrors` drains the whole queue, so
  /// re-entering while it runs would show every error twice.
  bool _reporting = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final app = WebworkAppState.of(context);
    if (identical(app, _app)) return;
    _app?.annotations?.removeListener(_onAnnotationsChanged);
    _app = app;
    app.annotations?.addListener(_onAnnotationsChanged);
  }

  /// Reports whatever the controller could not open.
  ///
  /// Driven by the controller's own notification rather than by the open call,
  /// because a folder is opened once for many documents (D11 §1.1) and the
  /// document that triggered the open is not necessarily the one still on
  /// screen when it fails.
  void _onAnnotationsChanged() {
    final controller = _app?.annotations;
    if (controller == null || _reporting || controller.errors.isEmpty) return;
    _reporting = true;
    // Deferred to the next frame: this runs inside `notifyListeners`, and
    // `showDialog` during a notification would build a route while the widget
    // tree that owns the navigator is still being told about the change.
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        if (mounted) await reportWebworkAnnotationErrors(context, controller);
      } finally {
        _reporting = false;
      }
    });
  }

  @override
  void dispose() {
    _app?.annotations?.removeListener(_onAnnotationsChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, constraints) {
          final size = Size(constraints.maxWidth, constraints.maxHeight);
          return switch (WebworkShell.layoutFor(size)) {
            WebworkLayoutMode.desktop => const WebworkDesktopShell(),
            WebworkLayoutMode.phone => const WebworkPhoneShell(),
          };
        },
      );
}
