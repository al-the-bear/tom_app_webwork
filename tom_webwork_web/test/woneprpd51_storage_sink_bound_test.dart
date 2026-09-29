/// WONEPRPD51 — the root hands the GitHub storage its diagnostics sink.
///
/// The storage's default sink discards, so a root that forgets the argument
/// behaves identically and logs nothing: a replica that lagged past the
/// window, or a cache below its working set, would be reported to nobody.
/// Nothing at run time can show the difference, so the source is read.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
      'WONEPRPD51-R: every WebworkGitHubStorage this root builds is given the '
      "root's diagnostics sink [0929]", () {
    final source = File('lib/main.dart').readAsStringSync();
    final built = RegExp(r'WebworkGitHubStorage\(').allMatches(source).toList();
    expect(built, isNotEmpty,
        reason: 'this root builds the GitHub tier; if it no longer does in '
            'lib/main.dart, point this test at the file that does');

    for (final match in built) {
      // Its own arguments only. An argument that is itself a constructor
      // call — the cache — has a sink of its own, and that is not this one.
      var depth = 0;
      final own = StringBuffer();
      for (var i = match.end - 1; i < source.length; i++) {
        final char = source[i];
        if (char == ')' && --depth == 0) break;
        if (depth == 1) own.write(char);
        if (char == '(') depth++;
      }
      final arguments = own.toString();
      expect(arguments, contains(RegExp(r'\bdiagnostics:\s*_diagnostics\b')),
          reason: 'built without the sink:\n$arguments');
    }
  });
}
