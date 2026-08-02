import 'package:flutter/widgets.dart';

/// The host-IO commands the shell chrome (icon bar, phone overlay cluster,
/// hamburger drawer) invokes. The standalone app host implements them with real
/// file IO + native pickers; tests can supply a fake. When no implementation is
/// provided the corresponding buttons are disabled.
///
/// Membership here is decided by *what a command needs*, not by what it is
/// about: everything below reaches a file the shell cannot reach on its own.
/// That is why the D9 §6.2 iCalendar import belongs alongside the
/// document-lifecycle four despite being a content operation — the picker is
/// the only part of it the shell cannot do.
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

  /// Import an `.ics` into the open calendar section (D9 §6.2): pick or paste
  /// the source, review the warnings report, then apply.
  Future<void> importICalendar(BuildContext context);
}
