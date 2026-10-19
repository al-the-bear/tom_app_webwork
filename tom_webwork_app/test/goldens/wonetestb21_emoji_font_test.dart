/// wonetestb21 — the golden harness draws emoji, not boxes.
///
/// The test engine has no platform fallback: a glyph no loaded face holds is
/// drawn as the missing-glyph box. Each emoji the AI trail writes into its
/// headings (`WebworkLiveTrail`) is drawn here with the harness's fonts and
/// the app's theme, and compared with the drawing of a code point no face
/// holds; a match is a box. Tagged `golden` because it needs the harness's
/// macOS fonts.
@Tags(['golden'])
library;

import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

import 'support/golden_harness.dart';

/// The trail's heading emoji, as `WebworkLiveTrail` writes them.
const List<String> _trailEmoji = [
  '🚀', '🧠', '💬', '🔧', '📤', '🔁', '✅', '⚠️', '⏹️', '📊', //
];

/// A private-use code point no loaded face holds: always the box.
const String _missing = '\u{10FFFD}';

final GlobalKey _boundary = GlobalKey();

Future<List<int>> _draw(WidgetTester tester, String text) async {
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: webworkLightTheme(),
      // Under a Material, so the text takes the theme's style and its fallback.
      home: Material(
        child: Center(
          child: RepaintBoundary(
            key: _boundary,
            child: SizedBox(
              width: 64,
              height: 64,
              child: Center(
                child: Text(text, style: const TextStyle(fontSize: 32)),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  final boundary =
      _boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final bytes = await tester.runAsync(() async {
    final image = await boundary.toImage();
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    image.dispose();
    return data!.buffer.asUint8List().toList();
  });
  return bytes!;
}

void main() {
  setUpAll(loadGoldenFonts);

  testWidgets('WONETESTB21-E1: every trail heading emoji is drawn from a face, '
      'not as the missing-glyph box [1019]', (tester) async {
    final skip = goldenSkipReason;
    if (skip != null) {
      markTestSkipped(skip);
      return;
    }
    final box = await _draw(tester, _missing);
    for (final emoji in _trailEmoji) {
      final drawn = await _draw(tester, emoji);
      expect(drawn, isNot(equals(box)), reason: '$emoji is drawn as a box');
    }
  });

  testWidgets('WONETESTB21-E2: the comparison can fail — two missing glyphs '
      'draw alike [1019]', (tester) async {
    final skip = goldenSkipReason;
    if (skip != null) {
      markTestSkipped(skip);
      return;
    }
    expect(await _draw(tester, _missing), await _draw(tester, '\u{10FFFC}'));
  });
}
