/// WONEPRPD51 — the root hands the storage tiers its diagnostics sink.
///
/// The storage's default sink discards, so a root that forgets the argument
/// behaves identically and logs nothing: a replica that lagged past the
/// window, or a cache below its working set, would be reported to nobody.
/// Nothing at run time can show the difference, so the source is read.
///
/// The GitHub tier is built by `tom_webwork_desktop`'s
/// `webworkDesktopStorageTiers` since woneqrc1; that the builder hands the
/// sink on to every storage it constructs is that package's WONEPRPD51-R.
/// What this root owes is the one call: the sink has to go in.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
      'WONEPRPD51-R: the storage tiers this root builds are given the '
      "root's diagnostics sink [0929]", () {
    final source = File('lib/main.dart').readAsStringSync();
    final built =
        RegExp(r'webworkDesktopStorageTiers\(').allMatches(source).toList();
    expect(built, isNotEmpty,
        reason: 'this root builds the storage tiers; if it no longer does in '
            'lib/main.dart, point this test at the file that does');

    for (final match in built) {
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
