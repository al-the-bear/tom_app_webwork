import 'package:flutter/widgets.dart';

/// The document-lifecycle commands the shell chrome (icon bar, phone overlay
/// cluster, hamburger drawer) invokes. The standalone app host implements them
/// with real file IO + native pickers; tests can supply a fake. When no
/// implementation is provided the corresponding buttons are disabled.
///
/// Implementations own the UI flow (pickers, the create dialog W10, the key
/// prompt W11, the strip warning W13, the close-dirty dialog) — the shell only
/// triggers the command with the current [BuildContext].
abstract class WebworkShellActions {
  /// New document: run the create dialog, then create + open it.
  Future<void> newDocument(BuildContext context);

  /// Open document: pick a locator, then open it (running the key flow for
  /// KDBX targets).
  Future<void> openDocument(BuildContext context);

  /// Save the active document to its current locator/format.
  Future<void> saveActiveDocument(BuildContext context);

  /// Switch/close between open documents (phone overlay: switch-document).
  Future<void> switchDocument(BuildContext context);
}
