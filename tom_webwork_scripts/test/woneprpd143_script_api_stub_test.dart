/// woneprpd143 — the D33 §3.2 analysis stub is the bridges, rendered.
///
/// The script editor analyses a script against `script_api/`, a package named
/// `webwork` whose two libraries declare what the interpreter's bridges
/// provide. Two things have to hold for that to mean anything: the committed
/// stub is exactly what the bridges render now — the regeneration obligation,
/// held by a test because this project runs no CI — and a real script
/// analysed against it is clean while a misspelled one is not.
@Timeout(Duration(minutes: 4))
library;

import 'dart:io';

import 'package:test/test.dart';
import 'package:tom_webwork_scripts/src/script_api_stub.dart';
import 'package:tom_webwork_testkit/dart_cli.dart';

void main() {
  test('WONEPRPD143-S1: the committed stub is what the bridges render now', () {
    for (final entry in webworkScriptApiStubs().entries) {
      final committed = File('script_api/lib/${entry.key}');
      expect(committed.existsSync(), isTrue, reason: committed.path);
      expect(
        committed.readAsStringSync(),
        entry.value,
        reason:
            '${committed.path} is stale: run '
            '`dart run tool/write_script_api.dart`, then rebuild the editor '
            'summary scope in tom_webwork_app',
      );
    }
  });

  test('WONEPRPD143-S2: a real script is clean against the stub, and a '
      'misspelled member is not', () async {
    final dart = requireWebworkDartCli('analyse scripts against the stub');
    final root = Directory.systemTemp.createTempSync('webwork-script-api-');
    addTearDown(() => root.deleteSync(recursive: true));
    final stub = Directory('script_api').absolute.path;
    File('${root.path}/pubspec.yaml').writeAsStringSync('''
name: script_under_analysis
publish_to: none
environment:
  sdk: ^3.8.0
dependencies:
  webwork:
    path: $stub
''');
    Directory('${root.path}/bin').createSync();
    File('${root.path}/bin/good.dart').writeAsStringSync('''
import 'package:webwork/webwork.dart';
import 'package:webwork/agents.dart';

int main() {
  final note = document.require('00000000-0000-4000-8000-000000000001');
  note.headline = 'Renamed';
  final created = document.createSection(
      id: 'x', type: 'text', headline: 'New', parentId: document.rootId);
  final hits = agents.invoke('webwork_find_sections', {'query': 'q'});
  stdout.writeln('\$created \$hits \${formula.sum([1, 2])}');
  return document.sections.length;
}
''');
    File('${root.path}/bin/bad.dart').writeAsStringSync('''
import 'package:webwork/webwork.dart';

void main() {
  document.requre('x');
}
''');
    final get = await Process.run(dart, [
      'pub',
      'get',
      '--offline',
    ], workingDirectory: root.path);
    expect(get.exitCode, 0, reason: '${get.stdout}\n${get.stderr}');

    final analysis = await Process.run(dart, [
      'analyze',
      '--no-fatal-warnings',
    ], workingDirectory: root.path);
    final report = '${analysis.stdout}';
    expect(report, isNot(contains('good.dart')), reason: report);
    expect(report, contains('bad.dart'));
    expect(report, contains("'requre' isn't defined for the type 'Document'"));
  });
}
