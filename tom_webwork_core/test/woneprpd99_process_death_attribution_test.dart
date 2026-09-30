/// woneprpd99 — the live-run harness names a child ended by a signal instead
/// of saying "the process may have died".
///
/// The mechanism is pinned in `tom_webwork_app`'s
/// `woneprpd99_process_death_test.dart` (SIGKILL to the `flutter test` tool:
/// no `[E]`, no stderr, a test host left running). This is the runner's half:
/// what it writes when `Process.run` hands back a negative exit code.
@Timeout(Duration(minutes: 1))
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:tom_webwork_testkit/dart_cli.dart';

import '../tool/live_test_log.dart';

/// The app section of the 2026-09-22 run that died, as the runner captured it:
/// the last reporter lines, then nothing.
const _observed = '''
00:00 +0: loading /x/tom_webwork_app/test/woneprpc63_annotation_factory_live_test.dart
00:27 +2: /x/tom_webwork_app/test/woneprpc63_annotation_factory_live_test.dart: WONEPRPC63-L3: disposing the annotation folder
00:29 +3: loading /x/tom_webwork_app/test/woneprpc66_annotation_panel_live_test.dart
00:30 +3: /x/tom_webwork_app/test/woneprpc66_annotation_panel_live_test.dart: WONEPRPC66-L1: the comment lifecycle runs through the widget
''';

void main() {
  group('woneprpd99 a signal is named, not guessed at', () {
    test('D99-A1: a clean or failing exit is not a process death [0930]', () {
      expect(describeProcessDeath(package: 'p', exitCode: 0, output: ''),
          isNull);
      expect(describeProcessDeath(package: 'p', exitCode: 1, output: ''),
          isNull,
          reason: 'a non-zero exit is a test failure the reporter described');
    });

    test('D99-A2: the observed death names SIGKILL, the test that was running '
        'and the host that outlived the tool [0930]', () {
      final death = describeProcessDeath(
        package: 'tom_webwork_app',
        exitCode: -9,
        output: _observed,
        leakedTesters: 1,
      )!;
      expect(death.test, contains('SIGKILL'));
      expect(death.test, contains('tom_webwork_app'));
      expect(death.detail, contains('WONEPRPC66-L1: the comment lifecycle'),
          reason: 'the last test that STARTED, not the last loading line');
      expect(death.detail, contains('outlived it'));
      expect(death.detail, contains('cannot be caught'));
    });

    test('D99-A3: a real child killed on demand is attributed the same way '
        '[0930]', () async {
      // A real SIGKILL, captured through Process.start as the runner captures
      // it — the fast half of the reproduction, run on every `dart test`.
      final dir = Directory.systemTemp.createTempSync('woneprpd99');
      addTearDown(() => dir.deleteSync(recursive: true));
      final script = File('${dir.path}/child.dart')
        ..writeAsStringSync('''
import 'dart:io';
Future<void> main() async {
  stdout.writeln('00:00 +0: T1: the running test');
  await stdout.flush();
  await Future<void>.delayed(const Duration(seconds: 30));
}
''');
      final child =
          await Process.start(
              requireWebworkDartCli('run a child script'), [script.path]);
      final out = <int>[];
      final err = <int>[];
      final outDone = child.stdout.listen(out.addAll).asFuture<void>();
      final errDone = child.stderr.listen(err.addAll).asFuture<void>();
      while (!utf8.decode(out).contains('T1:')) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      Process.killPid(child.pid, ProcessSignal.sigkill);
      final code = await child.exitCode;
      await Future.wait([outDone, errDone]);

      final text = decodeProcessOutput(out, err);
      final death =
          describeProcessDeath(package: 'child', exitCode: code, output: text);
      expect(code, -9);
      expect(utf8.decode(err), isEmpty, reason: 'SIGKILL leaves no stderr');
      expect(death, isNotNull);
      expect(death!.test, contains('SIGKILL'));
      expect(death.detail, contains('T1: the running test'));
    }, skip: Platform.isWindows ? 'POSIX signals' : null);

    test('D99-A4: the runner puts the death among the failures it re-prints '
        'last [0930]', () {
      // Read out of the runner's source: the attribution is worthless if it
      // lands only in the log file, because the reader who lost the first
      // assertion was reading the END of the runner's own output.
      final flat = File('tool/run_live_tests.dart')
          .readAsStringSync()
          .replaceAll(RegExp(r'\s+'), '');
      expect(flat, contains('describeProcessDeath('));
      expect(flat, contains('final found = [...extractFailures(output), ...deaths];'
          .replaceAll(' ', '')));
    });
  });
}
