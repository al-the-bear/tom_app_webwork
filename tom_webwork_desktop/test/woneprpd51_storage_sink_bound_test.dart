/// WONEPRPD51 — the tier builder hands every GitHub storage it constructs the
/// host's diagnostics sink.
///
/// The storage's default sink discards, so a builder that forgets the
/// argument behaves identically and logs nothing: a replica that lagged past
/// the window, or a cache below its working set, would be reported to nobody.
/// Nothing at run time can show the difference, so the source is read. The
/// check was the standalone root's while it built the tier itself; it moved
/// here with the construction (woneqrc1), and the root keeps the half that is
/// its own — that the sink goes into the builder call.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
      'WONEPRPD51-R: every WebworkGitHubStorage the tier builder constructs '
      "is given the host's diagnostics sink [0929]", () {
    final source = File('lib/src/storage_tiers.dart').readAsStringSync();
    final built = RegExp(r'WebworkGitHubStorage(?:\.withClient)?\(')
        .allMatches(source)
        .toList();
    expect(built, hasLength(2),
        reason: 'the builder constructs the tier two ways — over a token '
            'source and over a client; if that moved, point this test at '
            'the file that constructs it');

    for (final match in built) {
      // Its own arguments only. An argument that is itself a call has a
      // sink of its own, and that is not this one.
      var depth = 0;
      final own = StringBuffer();
      for (var i = match.end - 1; i < source.length; i++) {
        final char = source[i];
        if (char == ')' && --depth == 0) break;
        if (depth == 1) own.write(char);
        if (char == '(') depth++;
      }
      final arguments = own.toString();
      expect(arguments, contains(RegExp(r'\bdiagnostics:\s*diagnostics\b')),
          reason: 'built without the sink:\n$arguments');
      expect(arguments, contains(RegExp(r'\bcache:\s*cache\.cache\b')),
          reason: 'built without the device cache:\n$arguments');
    }
  });
}
