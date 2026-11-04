/// The Webwork full-screen application (D37 §2): Webwork's shell as one view
/// filling Forge's content area.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:tom_forge_ui/tom_forge_ui.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart' show WebworkThemeMode;
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

/// The id of the Webwork full-screen application in Forge's registry.
const webworkApplicationId = 'webwork';

/// The view of the Webwork full-screen application: **the same shell the
/// standalone app shows** (`WebworkShell` — Explorer and the activity areas,
/// panes and tabs, the icon bar, the status line, Settings, the AI trail
/// panel) over the module's one session state, so no feature exists in only
/// one of the two (D37 §2.1).
///
/// It draws in Webwork's own themes — light or dark as the roaming
/// `preferences` group (and a device theme, when this device states one) say,
/// `system` following the brightness Forge is drawn in — so the shell looks
/// as it does standalone. Forge keeps its title bar and status bar around it
/// (D-D37-3); keys the shell does not handle reach Forge's global shortcuts.
class WebworkApplicationView extends ForgeView {
  WebworkApplicationView(this.state);

  /// The session state the shell renders; null while the module is not
  /// active.
  final ValueListenable<WebworkAppState?> state;

  @override
  final ValueListenable<String> title = ValueNotifier<String>('Webwork');

  @override
  final ValueListenable<String?> titleExtension = ValueNotifier<String?>(null);

  @override
  IconData get icon => Icons.account_tree_outlined;

  @override
  ForgeComponentSizeHints get sizeHints => const ForgeComponentSizeHints();

  @override
  Widget buildMain(BuildContext context) =>
      ValueListenableBuilder<WebworkAppState?>(
        valueListenable: state,
        builder: (context, app, _) => app == null
            ? const Center(child: Text('Webwork is not active.'))
            : _WebworkApplicationShell(app: app),
      );

  /// The shell once: a second copy would be a second set of panes over one
  /// workspace.
  @override
  Widget buildCopy(BuildContext context) => buildMain(context);
}

class _WebworkApplicationShell extends StatelessWidget {
  const _WebworkApplicationShell({required this.app});

  final WebworkAppState app;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([app.preferences, app.device]),
    builder: (context, _) {
      final mode = app.device.effectiveTheme(
        app.preferences.preferences.themeMode,
      );
      final dark = switch (mode) {
        WebworkThemeMode.light => false,
        WebworkThemeMode.dark => true,
        WebworkThemeMode.system =>
          Theme.of(context).brightness == Brightness.dark,
      };
      return Theme(
        data: dark ? webworkDarkTheme() : webworkLightTheme(),
        child: WebworkAppScope(
          state: app,
          child: const Scaffold(
            key: Key('webwork-application'),
            body: WebworkShell(),
          ),
        ),
      );
    },
  );
}
