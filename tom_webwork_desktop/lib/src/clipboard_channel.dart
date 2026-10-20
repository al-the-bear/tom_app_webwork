/// The desktop hosts' clipboard: `tom_reusable_ui`'s implementations, bound to
/// the channel the standalone application's runners answer.
///
/// The runners carry the native halves — `tom_webwork_app`'s
/// `linux/runner/webwork_clipboard_gtk.cc` and
/// `windows/runner/webwork_clipboard_win32.cpp` (`place`, both D5 §7 flavours
/// in one act) and `macos/Runner/MainFlutterWindow.swift` (`placeConcealed`,
/// `clearIfUnchanged`, the D3 §6 concealed copy). Both desktop hosts bind the
/// two values below; a host whose runner does not answer the channel — Tom
/// Forge — gets the portable fallbacks the implementations already have.
library;

import 'package:flutter/services.dart';
import 'package:tom_reusable_ui/desktop.dart';

/// The channel the runners answer.
///
/// Named for the application whose runners implement it: the name is written
/// in Dart and in all three runners, and renaming one is a
/// `MissingPluginException` on a platform nobody is looking at.
const MethodChannel webworkClipboardChannel = MethodChannel(
  'tom_webwork_app/clipboard',
);

/// Copy with formatting (D5 §7) on a desktop host.
const TomRichClipboard webworkRichClipboard = TomRichClipboard(
  channel: webworkClipboardChannel,
);

/// The protected-value clipboard binding (D3 §6) on a desktop host.
const TomDesktopClipboardPort webworkDesktopClipboardPort =
    TomDesktopClipboardPort(channel: webworkClipboardChannel);
