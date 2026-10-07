/// woneqrc14 — the New-section picker keeps `password` in its list, disabled
/// in EVERY document: outside KDBX with D10 §3's explainer, inside KDBX with
/// the wave-1 read-only reason (D10, woneqrc3/woneqrc14 amendments).
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

Future<DropdownMenuItem<WebworkSectionType>> _passwordItem(
    WidgetTester tester, {required bool kdbx}) async {
  await tester.pumpWidget(MaterialApp(
    home: Builder(
      builder: (context) => Scaffold(
        body: TextButton(
          onPressed: () => showWebworkNewSectionDialog(context, kdbx: kdbx),
          child: const Text('open'),
        ),
      ),
    ),
  ));
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('webwork-new-section-type')));
  await tester.pumpAndSettle();
  return tester.widget<DropdownMenuItem<WebworkSectionType>>(
    find
        .byWidgetPredicate((w) =>
            w is DropdownMenuItem<WebworkSectionType> &&
            w.value == WebworkSectionType.password)
        .last,
  );
}

void main() {
  testWidgets('WONEQRC14-3: in a KDBX document password is listed, disabled, '
      'with the read-only reason', (tester) async {
    final item = await _passwordItem(tester, kdbx: true);
    expect(item.enabled, isFalse);
    expect(find.textContaining(webworkPasswordReadOnly), findsWidgets);
    expect(find.textContaining(webworkPasswordNeedsKdbx), findsNothing);
  });

  testWidgets('WONEQRC14-4: outside KDBX password is listed, disabled, with '
      'D10 §3\'s explainer', (tester) async {
    final item = await _passwordItem(tester, kdbx: false);
    expect(item.enabled, isFalse);
    expect(find.textContaining(webworkPasswordNeedsKdbx), findsWidgets);
  });

  testWidgets('WONEQRC14-5: every other creatable type stays enabled in a KDBX '
      'document', (tester) async {
    await _passwordItem(tester, kdbx: true);
    final items = tester
        .widgetList<DropdownMenuItem<WebworkSectionType>>(
            find.byType(DropdownMenuItem<WebworkSectionType>))
        .where((i) => i.value != WebworkSectionType.password);
    expect(items, isNotEmpty);
    expect(items.every((i) => i.enabled), isTrue);
  });
}
