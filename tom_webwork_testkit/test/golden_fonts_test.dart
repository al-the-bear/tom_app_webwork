/// wonetestb21 — the bundled emoji font resolves through the package
/// configuration and is the monochrome Noto Emoji with its licence beside it.
library;

import 'package:test/test.dart';
import 'package:tom_webwork_testkit/golden_fonts.dart';

void main() {
  test('WONETESTB21-F1: the emoji font file resolves, is a TrueType font, '
      'and its OFL licence sits beside it [1019]', () {
    final font = goldenEmojiFontFile();
    final bytes = font.readAsBytesSync();
    expect(bytes.length, greaterThan(100000));
    // The sfnt version of a TrueType font: 0x00010000.
    expect(bytes.sublist(0, 4), [0, 1, 0, 0]);
    final licence = font.parent.listSync().map((e) => e.uri.pathSegments.last);
    expect(licence, contains('OFL.txt'));
  });
}
