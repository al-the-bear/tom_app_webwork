/// The desktop binding of core's `WebworkClipboardPort` (D3 §6): a copied
/// protected value marked concealed where the platform has a flag for it.
///
/// What each platform does:
///
/// * **macOS** — the runner places the text together with the
///   `org.nspasteboard.ConcealedType` and `org.nspasteboard.TransientType`
///   markers (nspasteboard.org), which clipboard managers honour by not
///   recording the item, and answers the pasteboard's `changeCount`. The clear
///   compares that count, so it also leaves alone the same text copied again
///   from elsewhere. Over [webworkClipboardChannel], methods `placeConcealed`
///   and `clearIfUnchanged` (`tom_webwork_app/macos/Runner/
///   MainFlutterWindow.swift`).
/// * **Windows** — plain text through Flutter's clipboard. The
///   `ExcludeClipboardContentFromMonitorProcessing` /
///   `CanIncludeInClipboardHistory` formats that would keep it out of Win+V
///   history and cloud clipboard are **not** set yet: the value can appear in
///   clipboard history until the clear replaces it.
/// * **Linux** — plain text through Flutter's clipboard. There is no
///   cross-desktop concealed flag (KDE's `x-kde-passwordManagerHint` is the
///   nearest); a clipboard manager may record the value.
/// * **A host whose runner does not answer the channel** — Tom Forge, a macOS
///   build of another application — gets the portable binding: plain text,
///   cleared while the text still matches.
///
/// Every platform clears after the configured delay, and only while the
/// clipboard still holds the copied value; that part is core's.
library;

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

import 'rich_clipboard.dart';

/// [WebworkClipboardPort] for the desktop hosts.
class WebworkDesktopClipboardPort implements WebworkClipboardPort {
  /// `Platform.operatingSystem` unless a test says otherwise.
  final String? platform;

  /// What a platform without a concealed flag, or a runner without the
  /// channel, falls back to.
  final WebworkClipboardPort fallback;

  const WebworkDesktopClipboardPort({
    this.platform,
    this.fallback = const WebworkFlutterClipboardPort(),
  });

  bool get _macOS => (platform ?? Platform.operatingSystem) == 'macos';

  @override
  Future<WebworkClipboardReceipt?> placeConcealed(String text) async {
    if (_macOS) {
      try {
        final count = await webworkClipboardChannel
            .invokeMethod<int>('placeConcealed', {'text': text});
        if (count != null) {
          return WebworkClipboardReceipt(text, generation: count);
        }
      } on MissingPluginException {
        // Not this application's runner: the portable floor below.
      } on PlatformException {
        return null;
      }
    }
    return fallback.placeConcealed(text);
  }

  @override
  Future<bool> clearIfHolding(WebworkClipboardReceipt receipt) async {
    final generation = receipt.generation;
    if (_macOS && generation != null) {
      try {
        return await webworkClipboardChannel.invokeMethod<bool>(
              'clearIfUnchanged',
              {'changeCount': generation},
            ) ??
            false;
      } on MissingPluginException {
        // Placed through the channel and cleared without it cannot happen in
        // one process; fall through to the text comparison all the same.
      } on PlatformException {
        return false;
      }
    }
    return fallback.clearIfHolding(receipt);
  }
}
