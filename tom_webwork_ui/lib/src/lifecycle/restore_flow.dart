/// D4 §2.2: the pane and tab arrangement "restore[s] on start".
library;

import 'package:tom_basics/diagnostics.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import '../controller/workspace_controller.dart';
import '../shell/app_state.dart';

/// Re-opens the documents [layout] remembers, through the lifecycle, lays out
/// their tabs as they were, and then starts writing layout changes (see
/// `WebworkLayoutPersistence`).
///
/// **A restore never prompts.** A document opens only if the keys and tokens
/// this device already holds open it — a default key, a key remembered for the
/// file, a stored token. One that would need a key or a token typed is
/// skipped with a notice, as is one that cannot be opened at all (moved,
/// deleted, offline): its tabs are dropped and the rest are restored. A start
/// that raised a dialog per encrypted document before the window had been
/// looked at would be asking for keys to documents nobody has asked to see,
/// in an order nobody chose; opening the document is one click in the
/// Explorer's LOCATIONS, and that open asks as every open does.
///
/// Null [layout] — a device that states none, a first start — restores
/// nothing and arms the writer.
Future<void> restoreWebworkWorkspace(
  WebworkAppState app,
  WebworkWorkspaceLayout? layout,
) async {
  if (layout != null) {
    final opened = <WebworkOpenDocument>[];
    for (final locator in {...layout.documents}) {
      if (app.workspace.handleFor(locator) != null) continue;
      final String? why;
      try {
        opened.add(await app.lifecycle.open(locator));
        continue;
      } on TomKeyRequiredException {
        why = 'It needs its key, and a start does not ask for one; open it to '
            'enter the key.';
      } on TomTokenRequiredException {
        why = 'It needs an access token, and a start does not ask for one; '
            'open it to enter the token.';
      } on Exception catch (error) {
        why = _sentence(locator, error);
      } on StateError catch (error) {
        why = _sentence(locator, error);
      }
      final notice = TomDiagnosticNotice(
        operation: 'workspace.restore.skipped',
        fields: {'locator': locator},
        message: '"$locator" was not reopened. $why',
      );
      app.diagnostics.log(notice.event);
      app.reportNotice(notice);
    }
    // D36 §5.4: a remembered file or view comes back when its root still
    // holds it, and is dropped when the root does not — or when this root
    // registered no Workspace browser to draw it.
    final host = app.workspaceHost;
    final present = <(String, String)>{};
    if (host != null) {
      for (final pane in layout.panes) {
        for (final tab in pane.tabs) {
          final (String, String)? target = switch (tab) {
            WebworkFileTabLayout(:final root, :final path) => (root, path),
            WebworkViewTabLayout(:final root, :final path) => (root, path),
            _ => null,
          };
          if (target != null && await host.exists(target.$1, target.$2)) {
            present.add(target);
          }
        }
      }
    }
    app.workspace.restoreLayout(
      opened,
      layout,
      fileExists: host == null
          ? null
          : (root, path) => present.contains((root, path)),
    );
  }
  app.layoutPersistence.arm();
}

String _sentence(String locator, Object error) => webworkStorageFailureNotice(
      step: WebworkStorageStep.open,
      locator: locator,
      error: error,
    ).message;
