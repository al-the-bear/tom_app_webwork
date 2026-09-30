/// What the README example prints, asserted.
///
/// `wonecodeprpb4_package_readme_test.dart` holds the README's fences to
/// `example/readme_example.dart` verbatim, and the analyzer holds that file to
/// the API. Neither shows that the example produces what its trailing comments
/// say it produces. This does: it runs the example's own `main()` and asserts
/// the lines. The expectations are written here rather than parsed out of the
/// comments, so the test states a claim of its own and does not agree with the
/// example by construction.
///
/// **Deadline.** This file spawns a child — it runs the README example as a process, bounded at 90 s — so it states its own
/// harness bound (seam TEST-DEADLINE).
@Timeout(Duration(minutes: 3))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:tom_webwork_testkit/dart_cli.dart';

import '../example/readme_example.dart' as example;

/// Runs [body] and returns every line it printed, in order.
///
/// A zone rather than a subprocess: the point is the values, and a subprocess
/// re-resolves the package to learn them.
Future<List<String>> _printed(FutureOr<void> Function() body) async {
  final lines = <String>[];
  await runZoned(
    () async => body(),
    zoneSpecification: ZoneSpecification(
      print: (self, parent, zone, line) => lines.addAll(line.split('\n')),
    ),
  );
  return lines;
}

void main() {
  test('WONECODEPRPD11-3: the scripts example runs to `ok`, tags the one '
      'section, and prints the run record', () async {
    final lines = await _printed(() => example.main(const []));

    // One line, the record. A failed run prints a status line before it.
    expect(lines, hasLength(1));
    final record = lines.single;
    expect(record, contains('status: ok'));
    expect(record, contains('mutationCount: 1'));
    expect(record, contains('profile: full'));
    expect(record, contains('documentNarrowed: false'));
    // A hash and never the program: the record is what the log is written
    // from.
    expect(record, matches(RegExp(r'sourceHash: [0-9a-f]{64}')));
    expect(record, isNot(contains('setCategories')));
  });

  test('WONECODEPRPD11-5: run as a program, the scripts example exits', () async {
    // The one property a zone cannot see. The host holds a resident worker
    // isolate, and an isolate nobody released keeps the process alive: the
    // example printed the right record and then never returned to the shell.
    // Calling `main()` in-process returns either way, so this one is a
    // subprocess on purpose.
    final process = await Process.start(
      requireWebworkDartCli('run the README example'),
      ['run', 'example/readme_example.dart'],
    );
    final output = process.stdout.transform(utf8.decoder).join();
    unawaited(process.stderr.drain<void>());

    final exitCode = await process.exitCode.timeout(
      const Duration(seconds: 90),
      onTimeout: () {
        process.kill(ProcessSignal.sigkill);
        return -1;
      },
    );

    expect(exitCode, 0,
        reason: exitCode == -1
            ? 'the example was still running after 90 s and was killed; it '
                'printed: ${await output}'
            : 'the example failed');
    expect(await output, contains('status: ok'));
  }, timeout: const Timeout(Duration(minutes: 3)));
}
