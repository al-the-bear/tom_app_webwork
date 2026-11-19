/// The documents the probe shows: a small one, a review document with every
/// kind of inline mark, and a large SOM document of tens of thousands of
/// lines.
library;

/// A small document: headings, a list, a table, a question block.
const String smallDocument = '''# The MD Browser in Webwork

This page is the Tom AI extension's MD Browser page, shown by a Dart host.

## What the host does

- publishes `window.__tomVscodeApi`
- answers every message of protocol version 1
- decides the text through the TomSpecs runtime

| Message | Direction |
| --- | --- |
| `webviewReady` | page → host |
| `mdContent` | host → page |

## A question

> **❓ PQ-1 — the transport:** Which transport carries page → host messages?
> - (a) **`callHandler`**
> - (b) `postWebMessage`
>
> **Answer:**

[Back to the top](#the-md-browser-in-webwork)
''';

/// The review document: one line per mark kind, and a change by `bob`.
const String reviewDocument = '''# Review fixture

Line one {++added++} here.

Line two {--removed--} here.

Line three {~~old~>new~~} here.

A comment {>>a note<<} here.

A highlight {==text==}{>>why<<} here.

By Bob {++bob's text++}{@bob} and by Ann {++ann's text++}{@ann} here.

An answer field:

> **❓ RQ-1 — the round:** Does the review round close on Friday?
> - (a) **yes**
> - (b) no
>
> **Answer:**
''';

/// A SOM-shaped document of about [sections] × 100 lines: a docspec header,
/// headings with section ids, prose, lists, tables, code, comments, question
/// blocks and inline marks.
String largeSomDocument({int sections = 300}) {
  final out = StringBuffer()
    ..writeln('<!-- docspec: probe-large/1.0 -->')
    ..writeln('# <!--[PROBE]--> The large probe document')
    ..writeln();
  for (var s = 1; s <= sections; s++) {
    out
      ..writeln('## <!--[SEC-$s]--> Section $s')
      ..writeln();
    for (var sub = 1; sub <= 3; sub++) {
      out
        ..writeln('### <!--[SEC-$s-$sub]--> Part $s.$sub')
        ..writeln();
      for (var p = 0; p < 4; p++) {
        out.writeln(
          'Paragraph $p of part $s.$sub: the requirement holds when the '
          'store answers within the bound, and the view shows the item with '
          'its home, its types and its reminders. ${p == 1 ? '{++An added clause.++}' : ''}'
          '${p == 2 ? ' {~~old wording~>new wording~~}' : ''}',
        );
        out.writeln();
      }
      out
        ..writeln('- the first point of $s.$sub')
        ..writeln('- the second point, with `code` and a [link](#sec-$s)')
        ..writeln('- the third point')
        ..writeln()
        ..writeln('| Field | Value | Note |')
        ..writeln('| --- | --- | --- |');
      for (var r = 0; r < 6; r++) {
        out.writeln('| field_$r | value $s.$sub.$r | note $r |');
      }
      out
        ..writeln()
        ..writeln('```dart')
        ..writeln(
          'final item = TomItem(id: \'s$s-$sub\', headline: \'Part $s.$sub\');',
        )
        ..writeln('print(item.types());')
        ..writeln('```')
        ..writeln()
        ..writeln(
          '> ⬆️ **C-${s * 10 + sub}** (probe, 2026-11-19T10:00+01:00): '
          'A review comment on part $s.$sub.',
        )
        ..writeln();
    }
    if (s % 5 == 0) {
      out
        ..writeln('> **❓ LQ-$s — section $s:** Is section $s complete?')
        ..writeln('> - (a) **yes**')
        ..writeln('> - (b) no, it needs another round')
        ..writeln('>')
        ..writeln('> **Answer:**')
        ..writeln();
    }
  }
  return out.toString();
}
