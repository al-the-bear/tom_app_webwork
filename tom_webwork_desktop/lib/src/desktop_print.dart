/// The desktop hosts' answer to D5 §8's "render the same HTML-equivalent layout
/// via the platform/print backend".
library;

import 'dart:convert';
import 'dart:io';

/// Hands the §8 rendering to the platform's own print pipeline — a
/// `WebworkPrintHtml` for the shell's print flow.
///
/// The mechanism is deliberately the boring one: write the self-contained
/// document to a scratch file and open it with the OS opener, which lands in
/// the default browser, whose print dialog both prints and saves a PDF. That
/// is what §8 means by "render the same HTML-equivalent layout via the
/// platform/print backend" — one rendering, laid out by the platform. A
/// second Dart-side PDF writer would be a second layout engine for a format
/// the platform already renders from the first.
///
/// The file is *not* deleted afterwards: the opener returns as soon as the
/// handoff succeeds, long before the browser has read the file, and deleting
/// it here is a race whose loser is a blank print preview. It lands in the
/// OS scratch directory, which is the OS's to reclaim.
///
/// Answers where the job went, or null when the handoff failed.
Future<String?> printWebworkHtml(String jobTitle, String html) async {
  final opener = switch (Platform.operatingSystem) {
    'macos' => ('open', <String>[]),
    'windows' => ('cmd', <String>['/c', 'start', '']),
    _ => ('xdg-open', <String>[]),
  };
  try {
    final scratch = await Directory.systemTemp.createTemp('webwork_print_');
    final file = File('${scratch.path}/print.html');
    await file.writeAsString(html, encoding: utf8, flush: true);
    final result = await Process.run(opener.$1, [...opener.$2, file.path]);
    if (result.exitCode != 0) return null;
    return 'your browser — print or save as PDF from there';
  } on ProcessException {
    return null;
  } on FileSystemException {
    return null;
  }
}
