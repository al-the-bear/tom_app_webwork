/// wonetestb20 — the golden harness's path check: a shot that names the
/// machine taking it fails, whether the path is drawn as text or held in a
/// text field, and a path relative to the package passes.
///
/// Not tagged `golden`: it compares no pixels, so it runs on every platform.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/path_check.dart';

Future<Finder> _pump(WidgetTester tester, Widget child) async {
  final key = GlobalKey();
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(body: KeyedSubtree(key: key, child: child)),
  ));
  return find.byKey(key);
}

void main() {
  final package = Directory.current.absolute.path;

  test('WONETESTB20-P1: the machine paths are the home directory and the '
      'package root [1019]', () {
    final paths = machinePaths();
    expect(paths, contains(package));
    final home = Platform.environment['HOME'];
    if (home != null && home.length > 1) expect(paths, contains(home));
    expect(machinePathIn('$package/testlog/x.log'), isNotNull);
    expect(machinePathIn('testlog/shell_goldens_data/device.webwork.yaml'),
        isNull);
    // wonetestb21: the Workspace footer's shortened form names the home too.
    expect(machinePathIn('~/Desktop/…/quest_goldens_root/ws'), '~/');
    expect(machinePathIn('Watching (~/x)'), '~/');
    // A tilde that is not a home path is not one.
    expect(machinePathIn('~1 escapes / in a JSON pointer'), isNull);
    expect(machinePathIn('a~/b'), isNull);
    // The harness's own stand-in: the package root as the home.
    expect(machinePathIn('~/testlog/quest_goldens_root/ws'), isNull);
    expect(goldenHome, package);
  });

  testWidgets('WONETESTB20-P2: a drawn absolute path fails the check '
      '[1019]', (tester) async {
    final finder = await _pump(tester, Text('Kept in $package/testlog/data'));
    expect(() => expectNoMachinePaths(tester, finder, shot: 'p2.png'),
        throwsA(isA<TestFailure>()));
  });

  testWidgets('WONETESTB20-P3: a path in a text field fails the check '
      '[1019]', (tester) async {
    final finder = await _pump(
      tester,
      TextField(controller: TextEditingController(text: '$package/trails')),
    );
    expect(() => expectNoMachinePaths(tester, finder),
        throwsA(isA<TestFailure>()));
  });

  testWidgets('WONETESTB20-P4: a path relative to the package passes '
      '[1019]', (tester) async {
    final finder = await _pump(
      tester,
      const Column(children: [
        Text('testlog/shell_goldens_data/logs/webwork.log'),
        TextField(),
      ]),
    );
    expectNoMachinePaths(tester, finder);
  });
}
