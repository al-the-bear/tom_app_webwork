/// The golden harness's contrast check (wonetestb4): every visible text run
/// and icon in a shot is painted readably against the surface behind it.
///
/// A golden says "the same as last time"; a marker says "the content is
/// there". Neither notices a value drawn light grey on white, which is how
/// the user's first report ("spreadsheet sections render nothing") reached
/// them. This states the property on what the eye gets.
///
/// **The rule** is WCAG 2.2 AA: 4.5:1 for text, 3:1 for large text (18 pt, or
/// 14 pt bold — 24 and 18.67 logical pixels) and for icons (1.4.11, non-text
/// contrast). **Exempt**, as WCAG exempts them: a disabled control (1.4.3,
/// "inactive user interface components"), and text that is not visible —
/// offstage, outside the window, or fully transparent.
///
/// **How the colours are found.** The text colour is the one the paragraph
/// paints: the span's own style colour, inherited down the span tree. The
/// background is the nearest painted surface above the paragraph in the
/// widget tree — a `ColoredBox`, a `DecoratedBox` with a colour, a `Material`
/// that is not transparent (its own colour or the theme's for its type) —
/// composited onto the next one when it is translucent, as the screen
/// composites it. That is a model of painting, not a pixel read; it is what
/// can tell a reader which widget's colour to change.
library;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

/// WCAG relative luminance contrast of [a] on [b] (both opaque).
double webworkContrast(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  final hi = la > lb ? la : lb;
  final lo = la > lb ? lb : la;
  return (hi + 0.05) / (lo + 0.05);
}

/// [top] painted over the opaque [bottom].
Color _over(Color top, Color bottom) {
  final a = top.a;
  if (a >= 1) return top;
  return Color.from(
    alpha: 1,
    red: top.r * a + bottom.r * (1 - a),
    green: top.g * a + bottom.g * (1 - a),
    blue: top.b * a + bottom.b * (1 - a),
  );
}

/// One run that failed the rule.
class ContrastFinding {
  ContrastFinding(this.text, this.ratio, this.required, this.fg, this.bg,
      this.where);
  final String text;
  final double ratio;
  final double required;
  final Color fg;
  final Color bg;
  final String where;

  @override
  String toString() => '"$text" ${ratio.toStringAsFixed(2)}:1 '
      '(needs ${required.toStringAsFixed(1)}:1) — '
      '${_hex(fg)} on ${_hex(bg)} — in $where';

  static String _hex(Color c) =>
      '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';
}

/// The background colour painted behind [element], or null when none is
/// found below the root.
Color? _background(Element element) {
  final layers = <Color>[];
  element.visitAncestorElements((ancestor) {
    final widget = ancestor.widget;
    Color? colour;
    if (widget is ColoredBox) {
      colour = widget.color;
    } else if (widget is DecoratedBox) {
      final d = widget.decoration;
      if (d is BoxDecoration && widget.position == DecorationPosition.background) {
        colour = d.color;
      } else if (d is ShapeDecoration) {
        colour = d.color;
      }
    } else if (widget is Material && widget.type != MaterialType.transparency) {
      final theme = Theme.of(ancestor);
      colour = widget.color ??
          switch (widget.type) {
            MaterialType.card => theme.cardColor,
            _ => theme.canvasColor,
          };
    }
    if (colour != null && colour.a > 0) {
      layers.add(colour);
      if (colour.a >= 1) return false;
    }
    return true;
  });
  if (layers.isEmpty || layers.last.a < 1) return null;
  var result = layers.last;
  for (final layer in layers.reversed.skip(1)) {
    result = _over(layer, result);
  }
  return result;
}

/// Whether [element] sits in a control that is disabled or not painted.
bool _exempt(Element element) {
  var exempt = false;
  element.visitAncestorElements((ancestor) {
    final w = ancestor.widget;
    if ((w is ButtonStyleButton && !w.enabled) ||
        (w is IconButton && w.onPressed == null) ||
        (w is ListTile && !w.enabled) ||
        (w is PopupMenuItem && !w.enabled) ||
        (w is MenuItemButton && w.onPressed == null) ||
        (w is Offstage && w.offstage) ||
        (w is Opacity && w.opacity == 0) ||
        (w is Visibility && !w.visible) ||
        (w is Semantics && w.properties.enabled == false) ||
        (w is TextField && w.enabled == false) ||
        (w is FilterChip && w.onSelected == null) ||
        (w is ChoiceChip && w.onSelected == null) ||
        (w is ActionChip && w.onPressed == null) ||
        (w is Checkbox && w.onChanged == null)) {
      exempt = true;
      return false;
    }
    return true;
  });
  return exempt;
}

/// Every visible run under [within] that fails the rule.
List<ContrastFinding> findLowContrast(WidgetTester tester, Finder within) {
  final findings = <ContrastFinding>[];
  final view = tester.view.physicalSize / tester.view.devicePixelRatio;
  final screen = Offset.zero & view;
  final paragraphs = find.descendant(
    of: within,
    matching: find.byWidgetPredicate((w) => w is RichText),
  );
  for (final element in paragraphs.evaluate()) {
    final render = element.renderObject;
    if (render is! RenderParagraph || !render.attached || !render.hasSize) {
      continue;
    }
    if (render.size.isEmpty) continue;
    final rect = render.localToGlobal(Offset.zero) & render.size;
    if (!rect.overlaps(screen)) continue;
    if (_exempt(element)) continue;
    final bg = _background(element);
    if (bg == null) continue;
    var isIcon = false;
    element.visitAncestorElements((a) {
      if (a.widget is Icon) isIcon = true;
      return !isIcon && a.widget is! RichText;
    });
    void visit(InlineSpan span, TextStyle inherited) {
      final style = inherited.merge(span.style);
      if (span is TextSpan) {
        final text = span.text ?? '';
        final colour = style.foreground?.color ?? style.color;
        if (text.trim().isNotEmpty && colour != null && colour.a > 0) {
          final fg = _over(colour, bg);
          final size = style.fontSize ?? 14;
          final bold = (style.fontWeight?.value ?? 400) >= 700;
          final large = size >= 24 || (bold && size >= 18.66);
          final required = isIcon || large ? 3.0 : 4.5;
          final ratio = webworkContrast(fg, bg);
          if (ratio + 1e-6 < required) {
            findings.add(ContrastFinding(
              isIcon ? 'icon U+${text.runes.first.toRadixString(16)}' : text,
              ratio,
              required,
              fg,
              bg,
              _where(element),
            ));
          }
        }
        for (final child in span.children ?? const <InlineSpan>[]) {
          visit(child, style);
        }
      }
    }

    visit(render.text, const TextStyle());
  }
  return findings;
}

/// A short path naming the nearest keyed or named widgets above [element].
String _where(Element element) {
  final names = <String>[];
  element.visitAncestorElements((a) {
    final key = a.widget.key;
    if (key is ValueKey<String> && key.value.startsWith('webwork')) {
      names.add(key.value);
    } else {
      final type = a.widget.runtimeType.toString();
      if (type.startsWith('Webwork')) names.add(type);
    }
    return names.length < 3;
  });
  return names.isEmpty ? '(no named ancestor)' : names.join(' < ');
}

/// Fails the test when any visible run under [within] is below WCAG AA.
void expectReadable(WidgetTester tester, Finder within, {String? shot}) {
  final findings = findLowContrast(tester, within);
  expect(findings, isEmpty,
      reason: 'low contrast${shot == null ? '' : ' in $shot'}:\n'
          '${findings.map((f) => '  $f').join('\n')}');
}
