import 'package:flutter/material.dart';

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
class WebworkShell extends StatelessWidget {
  const WebworkShell({super.key});

  /// The layout mode for a window of [size] (§1.1).
  static WebworkLayoutMode layoutFor(Size size) =>
      size.shortestSide < kWebworkPhoneBreakpoint
          ? WebworkLayoutMode.phone
          : WebworkLayoutMode.desktop;

  @override
  Widget build(BuildContext context) {
    // Ensure the app scope is present (asserts otherwise).
    WebworkAppState.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = Size(constraints.maxWidth, constraints.maxHeight);
        return switch (layoutFor(size)) {
          WebworkLayoutMode.desktop => const WebworkDesktopShell(),
          WebworkLayoutMode.phone => const WebworkPhoneShell(),
        };
      },
    );
  }
}
