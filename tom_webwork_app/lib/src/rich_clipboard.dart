/// The desktop host's answer to D5 §7's "both flavors always".
///
/// Flutter's own `Clipboard` carries plain text and nothing else, so the rich
/// flavor has to come from the platform. This is the one place in the product
/// that shells out to do it, and it is a composition root, which is where host
/// IO belongs.
///
/// **Per-platform honesty, not a per-platform hack.** macOS can place both
/// flavors in one act, so it does. X11/Wayland and Windows both *can* in
/// principle — `xclip` sets one target per invocation and Windows needs a
/// CF_HTML descriptor header — but neither is something to write blind on a
/// platform this build is not exercised on: an untested clipboard path does
/// not fail loudly, it produces a corrupt paste that looks like the document's
/// fault. So those two report [WebworkClipboardPlacement.plainTextOnly], which
/// the §7 flow then *says*. Closing them is `woneprpd23`, and the likely answer
/// is D21's already-chosen `super_clipboard` rather than more shell-outs.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

/// Places both §7 flavors, returning what the platform actually accepted.
Future<WebworkClipboardPlacement> placeWebworkClipboard({
  required String html,
  required String text,
}) async {
  // The plain flavor first and unconditionally, so that every path below —
  // including the ones that fail — leaves the clipboard holding something the
  // user can paste. On macOS the AppleScript below replaces the whole
  // pasteboard with *both* flavors, so this is not a partial write it has to
  // undo; it is the floor.
  try {
    await Clipboard.setData(ClipboardData(text: text));
  } on PlatformException {
    return WebworkClipboardPlacement.failed;
  }

  if (!Platform.isMacOS) return WebworkClipboardPlacement.plainTextOnly;
  return await _placeOnMacOS(html: html, text: text)
      ? WebworkClipboardPlacement.both
      : WebworkClipboardPlacement.plainTextOnly;
}

/// `set the clipboard to {string:…, «class HTML»:«data HTML<hex>»}` — the one
/// AppleScript form that sets two pasteboard flavors in a single act, which is
/// what the clipboard's last-writer-wins rule requires.
///
/// Written to a file rather than passed with `-e`: a script argument goes
/// through `ARG_MAX`, and the hex encoding doubles an HTML document that was
/// already the size of a chapter.
Future<bool> _placeOnMacOS({
  required String html,
  required String text,
}) async {
  Directory? scratch;
  try {
    scratch = await Directory.systemTemp.createTemp('webwork_clip_');
    final script = File('${scratch.path}/clip.applescript');
    await script.writeAsString(
      webworkAppleScriptClipboardProgram(html: html, text: text),
    );
    final result = await Process.run('osascript', [script.path]);
    return result.exitCode == 0;
  } on ProcessException {
    // No `osascript` — a stripped image, or a sandbox that withholds it. The
    // plain flavor is already placed, so the honest answer is "one flavor",
    // not "the copy failed".
    return false;
  } on FileSystemException {
    return false;
  } finally {
    // Best effort: a leftover temp directory is litter, not a failure, and
    // deleting it must not turn a successful copy into a reported one.
    try {
      await scratch?.delete(recursive: true);
    } on FileSystemException {
      // ignored — see above.
    }
  }
}

/// The AppleScript that places both flavors — built separately from the
/// process that runs it, because this is the part that can be *wrong*.
///
/// Escaping and hex encoding are testable; a pasteboard is not, at least not
/// without clobbering the clipboard of whoever is running the suite, which is
/// a real cost to pay for a weaker assertion than this one.
String webworkAppleScriptClipboardProgram({
  required String html,
  required String text,
}) =>
    'set the clipboard to {string:"${_appleScriptString(text)}", '
    '«class HTML»:«data HTML${_hex(html)}»}\n';

/// Escapes [value] for an AppleScript string literal.
///
/// Backslash first, or the escape character introduced by the second rule
/// would be escaped by the first on a later pass.
String _appleScriptString(String value) => value
    .replaceAll(r'\', r'\\')
    .replaceAll('"', r'\"')
    .replaceAll('\r\n', r'\n')
    .replaceAll('\n', r'\n')
    .replaceAll('\r', r'\n');

/// UTF-8 bytes of [value] as lowercase hex — the payload form of an
/// AppleScript `«data …»` literal.
///
/// UTF-8 explicitly, not the system encoding: the document declares
/// `<meta charset="utf-8">`, so bytes in any other encoding would be read
/// back through the wrong one for every character above ASCII.
String _hex(String value) {
  final buffer = StringBuffer();
  for (final byte in utf8.encode(value)) {
    buffer.write(byte.toRadixString(16).padLeft(2, '0'));
  }
  return buffer.toString();
}
