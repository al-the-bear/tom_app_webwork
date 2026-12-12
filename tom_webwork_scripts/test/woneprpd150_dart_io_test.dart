/// woneprpd150 — a script reaches `dart:io` under every profile.
///
/// D-D32-5 decides that scripts are unrestricted **by policy**, and the
/// documents built on it say that a script under any resolved set reaches
/// `dart:io` — which is why withholding the dcli corpus "removes an ergonomic
/// path, not a capability". Measured, that was false: the interpreter refuses
/// `dart:io` unless the host grants it, and the host granted nothing, so an
/// `agent` script reached no file and no process. The host now grants it; these
/// cases are the assertion the claim never had.
///
/// **Deadline.** This file spawns a child — D2 runs `Process.runSync` from a
/// script — so it states its own harness bound (seam TEST-DEADLINE).
@Timeout(Duration(seconds: 180))
library;

import 'dart:io';

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_scripts/tom_webwork_scripts.dart';
import 'package:tom_test_support/roots.dart';

const idRoot = '7f3c9e21-1111-4a5b-8c6d-000000001501';

WebworkDocument doc() => WebworkDocument.of(rootId: idRoot, sections: [
  WebworkSection(
    id: idRoot,
    headline: 'Handbook',
    type: WebworkSectionType.container,
  ),
])
  ..markClean();

Future<WebworkScriptResult> run(
  WebworkD4rtScriptHost host,
  String source,
  ScriptProfile profile,
) => host.run(
  WebworkScriptRun(
    document: doc(),
    source: WebworkScriptSource(source: source),
    profile: profile,
  ),
);

void main() {
  late WebworkD4rtScriptHost host;
  late Directory scratch;

  setUp(() {
    host = WebworkD4rtScriptHost();
    scratch = (Directory(
      '${tomWorkspaceZtmp().path}/woneprpd150',
    )..createSync(recursive: true)).createTempSync('io-');
  });
  tearDown(() async {
    await host.dispose();
    scratch.deleteSync(recursive: true);
  });

  for (final profile in ScriptProfile.values) {
    group('under `${profile.name}`', () {
      test('WONEPRPD150-1: a script writes and reads a file through dart:io '
          '[1001]', () async {
        // Into the script's source as a raw string: a Windows path's `\`
        // would otherwise be read as escapes.
        final path = '${scratch.path}/${profile.name}.txt';
        final result = await run(host, '''
import 'dart:io';

String main() {
  File(r'$path').writeAsStringSync('written by ${profile.name}');
  return File(r'$path').readAsStringSync();
}
''', profile);
        expect(result.error?.message, isNull);
        expect(result.value, 'written by ${profile.name}');
        expect(File(path).readAsStringSync(), 'written by ${profile.name}');
      });

      test('WONEPRPD150-2: a script starts a process and reads Platform, with '
          'no dcli corpus needed [1001]', () async {
        final result = await run(host, '''
import 'dart:io';

String main() {
  final echo = Process.runSync('echo', ['from a process']);
  return '\${Platform.operatingSystem}|\${(echo.stdout as String).trim()}';
}
''', profile);
        expect(result.error?.message, isNull);
        expect(result.value, '${Platform.operatingSystem}|from a process');
      }, testOn: '!windows');

      test('WONEPRPD150-3: dart:io stdout and stderr land in the transcript, '
          'in order with print [1001]', () async {
        final result = await run(host, '''
import 'dart:io';

int main() {
  print('one');
  stderr.writeln('two');
  stdout.write('three');
  stderr.write('four');
  return 4;
}
''', profile);
        expect(result.error?.message, isNull);
        expect(
          [for (final l in result.output.lines) '${l.stream.name}:${l.text}'],
          ['stdout:one', 'stderr:two', 'stdout:three', 'stderr:four'],
        );
      });
    });
  }
}
