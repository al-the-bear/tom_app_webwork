/// woneprpc20 — the macOS rich-clipboard program this root builds.
///
/// The pasteboard itself is deliberately not asserted: reading it back means
/// writing to it, and a suite that destroys the clipboard of whoever runs it is
/// paying a real cost for a weaker claim than the one below. What can be wrong
/// here is the *program* — an unescaped quote truncates the plain flavor, a
/// mis-encoded byte corrupts every character above ASCII — and that is a pure
/// function of two strings.
///
/// **Deadline.** This file spawns a child — it names the clipboard placement, which runs a platform program — so it states its own
/// harness bound (seam TEST-DEADLINE).
@Timeout(Duration(seconds: 60))
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_desktop/tom_webwork_desktop.dart';

void main() {
  test('WONEPRPC20-21: both flavors are in one statement [0918]', () {
    final program = webworkAppleScriptClipboardProgram(
      html: '<h1>Hi</h1>',
      text: '# Hi',
    );
    // One `set the clipboard to`, because that is what makes the placement
    // atomic: a clipboard is last-writer-wins, so two statements would be two
    // placements and the second would erase the first.
    expect('set the clipboard to'.allMatches(program), hasLength(1));
    expect(program, contains('string:"# Hi"'));
    expect(program, contains('«class HTML»:«data HTML'));
  });

  test('WONEPRPC20-22: a quoted, backslashed, multi-line plain flavor '
      'survives escaping [0918]', () {
    final program = webworkAppleScriptClipboardProgram(
      html: '<p>x</p>',
      text: 'He said "hi"\nC:\\path\r\nend',
    );
    // A bare quote would end the literal early and take the rest of the
    // document with it — the failure that looks like "copy only copied the
    // first line".
    expect(program, contains(r'string:"He said \"hi\"\nC:\\path\nend"'));
    expect(program, isNot(contains('\n\nend')));
  });

  test('WONEPRPC20-23: the HTML flavor is UTF-8 hex, not the system '
      'encoding [0918]', () {
    const html = '<p>Grüße — π</p>';
    final program =
        webworkAppleScriptClipboardProgram(html: html, text: 'Grüße');
    final hex = RegExp(r'«data HTML([0-9a-f]+)»').firstMatch(program)!.group(1)!;
    final bytes = [
      for (var i = 0; i < hex.length; i += 2)
        int.parse(hex.substring(i, i + 2), radix: 16),
    ];
    // The document declares `<meta charset="utf-8">`, so bytes in any other
    // encoding would be read back through the wrong one for every character
    // above ASCII — which is exactly the range this string is made of.
    expect(utf8.decode(bytes), html);
    expect(hex.length.isEven, isTrue);
  });
}
