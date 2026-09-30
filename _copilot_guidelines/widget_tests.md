# Widget tests

## A `findsNothing` is evidence only about what a finder can see

A finder skips **off-stage** widgets, and a row of a list that lies outside
the painted viewport is off stage — including a row the list has already
built in its cache area. So this passes whether or not the row carries a menu:

```dart
expect(find.byKey(const Key('row-7-menu')), findsNothing);
```

when row 7 is below the fold. The assertion is true, and says nothing.

The default test surface is 800 × 600. A month grid and one list row fill it.

### The rule

A `findsNothing` about something inside a list is paired with a
`findsOneWidget` on a **sibling in the same row or section**, in the same
test, after the same pump:

```dart
expect(find.byKey(const Key('row-7')), findsOneWidget);
expect(find.byKey(const Key('row-7-menu')), findsNothing);
```

If the positive fails, the row is off stage. Bring it on stage with
`tester.ensureVisible`, or give the test a surface that holds the list:

```dart
tester.view.physicalSize = const Size(1200, 2000);
tester.view.devicePixelRatio = 1;
addTearDown(tester.view.reset);
```

An action that found its target — a `tap`, an `enterText` — is a positive
too, but say it with an `expect` where the negative depends on it. The next
reader should not have to work out that a helper three lines up is what makes
the assertion mean something.

A negative about something that is **not** in a list — an icon-bar button, a
dialog, a banner — needs no partner: a `Row`, a `Column` and a
`SingleChildScrollView` build and stage all their children.

### Auditing a suite

Reading the tests does not find these; the surface decides, not the source.
Measure instead. Replace `findsNothing` with a matcher that also reports, at
the moment it runs, every lazy list with a row a finder cannot see:

```dart
Matcher probeNothing(String site) => _Probe(site);

class _Probe extends Matcher {
  _Probe(this.site);
  final String site;

  @override
  bool matches(Object? item, Map<dynamic, dynamic> matchState) {
    final ok = findsNothing.matches(item, matchState);
    print('PROBE|$site|${ok ? 'ok' : 'FAIL'}|${_hidden()}');
    return ok;
  }

  @override
  Description describe(Description d) => findsNothing.describe(d);
}

/// `onstage/total` for every lazy list with a row a finder cannot see.
String _hidden() {
  final out = <String>[];
  void walk(Element e) {
    if (e is SliverMultiBoxAdaptorElement) {
      final total = (e.widget as SliverMultiBoxAdaptorWidget)
          .delegate
          .estimatedChildCount;
      var onstage = 0;
      e.debugVisitOnstageChildren((_) => onstage++);
      // A pager of months is a lazy sliver too; it is not a list of rows.
      if (total != null && total < 1000 && onstage < total) {
        out.add('$onstage/$total');
      }
    }
    e.visitChildren(walk);
  }

  walk(WidgetsBinding.instance.rootElement!);
  return out.join(',');
}
```

Every site whose last field is not empty was asserted while a list had rows
off stage. Those are the ones to read. Count **on-stage** rows, not built
ones: a row in the cache area is built and still invisible to a finder, and a
probe that counts built rows reports a clean suite that is not.

Revert the replacement afterwards. The probe is an instrument, not a matcher
to write tests with.


## An overflow check covers what was laid out, and a list lays out one screen

`tester.takeException()` after a pump reports an overflow among the widgets
that were laid out. A `ListView` lays out what is in the viewport and a little
beyond it. So a panel that is pumped and not scrolled has been checked for its
first screenful, and the smaller the window the less of the panel that is —
which is backwards, since the small windows are where an overflow happens.

### The rule

A test that claims a scrollable surface fits **walks it to its end**, in steps
smaller than the viewport, and checks after every step. Then it requires
something near the bottom of the surface to be there.

`driveToEnd` in `tom_webwork_ui/test/qr8_shell_width_sweep_test.dart` does
both. It needs three things from the test that calls it:

- **A fixture with a fold.** A surface that fits the window scrolls nowhere,
  and the walk says so and fails. Sixty rows pass the fold at every size the
  sweep uses.
- **A marker near the bottom**, by key or by text. A surface that drew nothing
  has no overflow either.
- **The order the surface draws in.** The last row is the last in the
  surface's order, which is not always the fixture's: search hits come in the
  index's order, and ids sort as strings, so `task-9` comes after `task-10`.

A dialog scrolls at the small sizes and fits at the large ones; it passes
`mayFit: true`, which drops the first requirement and keeps the other two.
