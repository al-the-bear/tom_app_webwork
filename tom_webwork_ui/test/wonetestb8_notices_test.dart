/// wonetestb8 — Webwork's notices go away on their own and do not queue
/// behind one of their kind (D4 §6.1): a burst of section creations shows the
/// latest, and no Webwork package shows a snack bar except through
/// `tom_ui_support`'s `tomShowNotice`, whose own behaviour is tested there.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_ui_support/tom_ui_support.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_test_support/roots.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const _root = 'b8000000-0000-4000-8000-000000000001';
const _a = 'b8000000-0000-4000-8000-000000000002';
const _b = 'b8000000-0000-4000-8000-000000000003';

Widget _host() => const MaterialApp(home: Scaffold(body: SizedBox.expand()));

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

    await tester.pump(tomNoticeDuration('Created "Budget".'));
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsNothing,
        reason: 'nothing was queued behind it');
  });

  test('WONETESTB8-N5: no Webwork package shows a snack bar except through '
      'tomShowNotice [1013]', () {
    final packages = tomFindRepositoryRoot()
        .listSync()
        .whereType<Directory>()
        .where((d) => d.uri.pathSegments
            .lastWhere((s) => s.isNotEmpty)
            .startsWith('tom_webwork_'))
        .toList();
    expect(packages.length, greaterThan(10), reason: 'the walk found nothing');
    final offenders = <String>[];
    for (final package in packages) {
      // A probe or fixture with the build tools' skip marker is no product
      // package (the MD Browser probe draws its own scaffold).
      if (File('${package.path}/buildkit_skip.yaml').existsSync()) continue;
      final lib = Directory('${package.path}/lib');
      if (!lib.existsSync()) continue;
      for (final file in lib.listSync(recursive: true).whereType<File>()) {
        if (!file.path.endsWith('.dart')) continue;
        final text = file.readAsStringSync();
        if (text.contains('.showSnackBar(')) offenders.add(file.path);
      }
    }
    expect(offenders, isEmpty);
  });
}
