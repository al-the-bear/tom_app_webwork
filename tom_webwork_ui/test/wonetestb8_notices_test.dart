/// wonetestb8 — notices go away on their own and do not queue behind one of
/// their kind (D4 §6.1, `webworkShowNotice`).
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_testkit/workspace_roots.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const _root = 'b8000000-0000-4000-8000-000000000001';
const _a = 'b8000000-0000-4000-8000-000000000002';
const _b = 'b8000000-0000-4000-8000-000000000003';

Widget _host() => const MaterialApp(home: Scaffold(body: SizedBox.expand()));

ScaffoldMessengerState _messenger(WidgetTester tester) =>
    tester.state<ScaffoldMessengerState>(find.byType(ScaffoldMessenger));

void main() {
  testWidgets('WONETESTB8-N1: two creations in a row show the second at once '
      'and nothing is left after its duration [1013]', (tester) async {
    await tester.pumpWidget(_host());
    final context = tester.element(find.byType(SizedBox));
    final document = WebworkDocument.of(rootId: _root, sections: [
      WebworkSection(
          id: _root, headline: 'Root', type: WebworkSectionType.container),
      WebworkSection(id: _a, headline: 'Plan', type: WebworkSectionType.text),
      WebworkSection(id: _b, headline: 'Budget', type: WebworkSectionType.text),
    ]);

    showWebworkCreatedSectionNotice(context, null,
        section: document.sections[_a]!, message: 'Created "Plan".');
    await tester.pumpAndSettle();
    showWebworkCreatedSectionNotice(context, null,
        section: document.sections[_b]!, message: 'Created "Budget".');
    await tester.pumpAndSettle();

    expect(find.text('Created "Budget".'), findsOneWidget,
        reason: 'the latest creation is on screen at once');
    expect(find.text('Created "Plan".'), findsNothing,
        reason: 'it replaced the first rather than waiting behind it');

    await tester.pump(webworkNoticeDuration('Created "Budget".'));
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsNothing,
        reason: 'nothing was queued behind it');
  });

  testWidgets('WONETESTB8-N2: a notice with an action still times out '
      '[1013]', (tester) async {
    await tester.pumpWidget(_host());
    webworkShowNotice(
      _messenger(tester),
      kind: 'k',
      message: 'With an action',
      action: SnackBarAction(label: 'Open', onPressed: () {}),
    );
    await tester.pumpAndSettle();
    expect(find.text('Open'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('WONETESTB8-N3: notices of other kinds still queue; a waiting '
      'one of the same kind is replaced in its place [1013]', (tester) async {
    await tester.pumpWidget(_host());
    final messenger = _messenger(tester);
    webworkShowNotice(messenger, kind: 'export', message: 'Printed.');
    webworkShowNotice(messenger, kind: 'created', message: 'Created one.');
    webworkShowNotice(messenger, kind: 'created', message: 'Created two.');
    await tester.pumpAndSettle();

    expect(find.text('Printed.'), findsOneWidget,
        reason: 'another kind is not replaced');
    await tester.pump(webworkNoticeDuration('Printed.'));
    await tester.pumpAndSettle();
    expect(find.text('Created two.'), findsOneWidget);
    expect(find.text('Created one.'), findsNothing);
    await tester.pump(webworkNoticeDuration('Created two.'));
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsNothing);
  });

  test('WONETESTB8-N4: a sentence stays four seconds, a long one longer, '
      'never more than ten [1013]', () {
    expect(webworkNoticeDuration('Created "Plan".'),
        const Duration(seconds: 4));
    expect(webworkNoticeDuration(List.filled(32, 'word').join(' ')),
        const Duration(seconds: 6));
    expect(webworkNoticeDuration(List.filled(400, 'word').join(' ')),
        const Duration(seconds: 10));
  });

  test('WONETESTB8-N5: no Webwork package shows a snack bar except through '
      'webworkShowNotice [1013]', () {
    final packages = findWebworkRepoRoot()
        .listSync()
        .whereType<Directory>()
        .where((d) => d.uri.pathSegments
            .lastWhere((s) => s.isNotEmpty)
            .startsWith('tom_webwork_'))
        .toList();
    expect(packages.length, greaterThan(10), reason: 'the walk found nothing');
    final offenders = <String>[];
    for (final package in packages) {
      final lib = Directory('${package.path}/lib');
      if (!lib.existsSync()) continue;
      for (final file in lib.listSync(recursive: true).whereType<File>()) {
        if (!file.path.endsWith('.dart')) continue;
        if (file.path.endsWith('lib/src/shell/notices.dart')) continue;
        final text = file.readAsStringSync();
        if (text.contains('.showSnackBar(')) offenders.add(file.path);
      }
    }
    expect(offenders, isEmpty);
  });
}
