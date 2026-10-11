/// wonetesta8 — the `:ui` stage: the golden suites and the UI flows, run by
/// hand on macOS and skipped with a reason elsewhere, found by their tags.
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_webwork_build/tom_webwork_build.dart';

void main() {
  group('WONETESTA8 the :ui stage', () {
    test('WONETESTA8-1: :all takes :ui on macOS only, after :licences; named '
        'on its own it runs on any host [1011]', () {
      final mac = resolveWebworkCiStages(['all'], host: 'macos');
      expect(mac, contains('ui'));
      expect(mac.indexOf('ui'), mac.indexOf('licences') + 1);
      expect(resolveWebworkCiStages(['all'], host: 'linux'),
          isNot(contains('ui')));
      expect(resolveWebworkCiStages(['all'], host: 'windows'),
          isNot(contains('ui')));
      expect(resolveWebworkCiStages(['ui'], host: 'linux'), ['ui']);
      expect(webworkCiStageDescriptions['ui'], contains('macOS'));
    });

    test('WONETESTA8-2: the UI packages are found by the tags their tests '
        'declare [1011]', () {
      final ws = WebworkCiWorkspace.find();
      final ui = {
        for (final e in ws.uiPackages().entries) e.key.name: e.value,
      };
      expect(ui['tom_webwork_app'], ['golden', 'ui-flow']);
      expect(ui.containsKey('tom_webwork_core'), isFalse);
      expect(ui.containsKey('tom_webwork_build'), isFalse,
          reason: 'its own test quotes the annotation in a string');
      expect(ws.uiTagsOf(ws.package('tom_webwork_core')), isEmpty);
    });

    test('WONETESTA8-3: a tag declared in dart_test.yaml but used by no test '
        'is not a UI suite — an empty selection would read as green '
        '[1011]', () {
      final root = Directory.systemTemp.createTempSync('wonetesta8_');
      addTearDown(() => root.deleteSync(recursive: true));
      final pkg = Directory(p.join(root.path, 'tom_webwork_fake'))
        ..createSync();
      File(p.join(pkg.path, 'pubspec.yaml'))
          .writeAsStringSync('name: tom_webwork_fake\n');
      File(p.join(pkg.path, 'dart_test.yaml'))
          .writeAsStringSync('tags:\n  golden: {}\n');
      Directory(p.join(pkg.path, 'test')).createSync();
      final testFile = File(p.join(pkg.path, 'test', 'a_test.dart'))
        ..writeAsStringSync("void main() {}\n");
      final ws = WebworkCiWorkspace(repoRoot: root.path);
      final fake = ws.package('tom_webwork_fake');
      expect(ws.uiTagsOf(fake), isEmpty);

      testFile.writeAsStringSync("@Tags(['ui-flow'])\nlibrary;\n");
      expect(ws.uiTagsOf(fake), ['ui-flow']);

      // Text in a string is not an annotation.
      testFile.writeAsStringSync(
          "void main() { print(\"@Tags(['golden'])\"); }\n");
      expect(ws.uiTagsOf(fake), isEmpty);
    });

    test('WONETESTA8-4: a skipped step is green, and the summary counts it '
        'apart [1011]', () {
      WebworkCiOutcome o(String subject, {bool skipped = false}) =>
          WebworkCiOutcome(
            stage: 'ui',
            subject: subject,
            ok: true,
            logPath: p.join('/r', 'x', '$subject.log'),
            skipped: skipped,
          );
      final line = webworkCiSummaryLine(
        stages: ['test', 'ui'],
        outcomes: [o('a'), o('ui', skipped: true)],
        elapsed: const Duration(seconds: 3),
        runDir: '/r/x',
        relativeTo: '/r',
      );
      expect(line, startsWith('CI GREEN: test ui — 2 steps, 0 red, 1 skipped'));
    });
  });
}
