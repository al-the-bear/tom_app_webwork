/// wonetestb4 — the readable-colour helpers keep a hue and move its lightness
/// until it reaches WCAG AA on its background.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

void main() {
  final light = webworkLightTheme().colorScheme;
  final dark = webworkDarkTheme().colorScheme;

  test('WONETESTB4-R1: the contrast ratio is WCAG\'s — black on white is 21, '
      'a colour on itself is 1 [1013]', () {
    expect(webworkContrastRatio(Colors.black, Colors.white),
        closeTo(21, 1e-9));
    expect(webworkContrastRatio(Colors.white, Colors.black),
        closeTo(21, 1e-9));
    expect(webworkContrastRatio(Colors.orange, Colors.orange),
        closeTo(1, 1e-9));
  });

  test('WONETESTB4-R2: a colour already readable is returned as it is '
      '[1013]', () {
    expect(webworkReadableOn(Colors.black, Colors.white), Colors.black);
  });

  test('WONETESTB4-R3: a light hue on a light surface is darkened to 4.5:1, '
      'a dark one on a dark surface lightened [1013]', () {
    final onLight = webworkReadableOn(Colors.orange, light.surface);
    expect(webworkContrastRatio(onLight, light.surface),
        greaterThanOrEqualTo(4.5));
    expect(onLight.computeLuminance(),
        lessThan(Colors.orange.computeLuminance()));
    final onDark = webworkReadableOn(Colors.indigo, dark.surface);
    expect(webworkContrastRatio(onDark, dark.surface),
        greaterThanOrEqualTo(4.5));
    expect(onDark.computeLuminance(),
        greaterThan(Colors.indigo.computeLuminance()));
  });

  test('WONETESTB4-R4: the hue survives — only the lightness moves [1013]',
      () {
    final moved = webworkReadableOn(Colors.orange, light.surface);
    expect(HSLColor.fromColor(moved).hue,
        closeTo(HSLColor.fromColor(Colors.orange).hue, 1));
  });

  test('WONETESTB4-R5: the 3:1 rule for icons and large text needs less '
      'change [1013]', () {
    final text = webworkReadableOn(Colors.orange, light.surface);
    final icon = webworkReadableOn(Colors.orange, light.surface, ratio: 3);
    expect(webworkContrastRatio(icon, light.surface),
        greaterThanOrEqualTo(3));
    expect(icon.computeLuminance(), greaterThan(text.computeLuminance()));
  });

  test('WONETESTB4-R6: a tinted chip\'s text is readable on its own '
      'background, for every Material hue, in both themes [1013]', () {
    for (final scheme in [light, dark]) {
      for (final hue in Colors.primaries) {
        final chip = webworkTintedChip(hue, scheme.surface);
        expect(webworkContrastRatio(chip.foreground, chip.background),
            greaterThanOrEqualTo(4.5),
            reason: '$hue on ${scheme.brightness}');
      }
    }
  });
}
