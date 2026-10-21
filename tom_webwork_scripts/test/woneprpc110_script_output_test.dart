/// woneprpc110 — a run's `stdout` and `stderr`, interleaved and bounded.
///
/// D33 §5.4 asks for the two streams **in arrival order, streaming while the
/// run is in flight**. Two facts about the interpreter decided how:
///
///  1. **`print` reaches the enclosing zone.** d4rt's `print` is a
///     `NativeFunction` that calls Dart's, which routes through
///     `Zone.current.print` — so wrapping `execute` in a zone captures it. That
///     was measured before it was relied on.
///  2. **`dart:io` is refused unless the host grants it.** A bare interpreter
///     answers *"Access to dart:io requires FilesystemPermission"*; the host
///     grants it (D-D32-5), and redirects `dart:io`'s `stdout`/`stderr` into
///     the transcript with `IOOverrides`, so a script reaches the two streams
///     through D32 §4.1's sinks or through `dart:io` and both land here.
///
/// Every producer calls the same emitter in the worker, which is why
/// interleaving is a *fact* here rather than a reconstruction: both streams
/// arrive through one call, in one order, over a port that preserves it.
library;

import 'package:test/test.dart';
import 'package:tom_basics/diagnostics.dart';
import 'package:tom_basics/utilities.dart';
import 'package:tom_d4rt/d4rt.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_scripts/tom_webwork_scripts.dart';

const idRoot = '7f3c9e21-1111-4a5b-8c6d-000000000601';
const idNote = '7f3c9e21-2222-4a5b-8c6d-000000000602';

WebworkDocument doc() {
  final d = WebworkDocument.of(rootId: idRoot, sections: [
    WebworkSection(
      id: idRoot,
      headline: 'Handbook',
      type: WebworkSectionType.container,
      children: [WebworkChild(ref: WebworkRef(sectionId: idNote))],
    ),
    WebworkSection(
      id: idNote,
      headline: 'Notes',
      type: WebworkSectionType.text,
    ),
  ]);
  d.markClean();
  return d;
}

Future<WebworkScriptResult> run(
  WebworkD4rtScriptHost host,
  String source, {
  void Function(TomOutputLine)? onOutput,
  WebworkDocument? document,
}) => host.run(
  WebworkScriptRun(
    document: document ?? doc(),
    source: WebworkScriptSource(source: source),
    onOutput: onOutput,
  ),
);

/// `[stream]:[text]`, which is what every assertion below compares.
List<String> tagged(Iterable<TomOutputLine> lines) => [
  for (final line in lines) '${line.stream.name}:${line.text}',
];

void main() {
  late WebworkD4rtScriptHost host;

  setUp(() => host = WebworkD4rtScriptHost());
  tearDown(() => host.dispose());

  // ───────────────────────────────────────────────────────────────────────
  group('R1 both streams, one order', () {
    test(
      'WONEPRPC110-1: stdout and stderr interleave in arrival order [0923]',
      () async {
        // The DONE-WHEN's first clause. A transcript assembled from two buffers
        // could put these in either stream's own order and be wrong about the
        // only order that matters.
        final result = await run(host, '''
import 'package:webwork/webwork.dart';

int main() {
  print('one');
  stderr.writeln('two');
  print('three');
  stdout.writeln('four');
  stderr.write('five');
  return 5;
}
''');

        expect(result.error?.message, isNull);
        expect(result.value, 5);
        expect(tagged(result.output.lines), [
          'stdout:one',
          'stderr:two',
          'stdout:three',
          'stdout:four',
          'stderr:five',
        ]);
        expect(result.output.truncated, isFalse);
      },
      timeout: const Timeout(Duration(seconds: 90)),
    );

    test(
      'WONEPRPC110-2: the sinks take what a `StringSink` takes [0923]',
      () async {
        final result = await run(host, '''
import 'package:webwork/webwork.dart';

int main() {
  stdout.write(42);
  stdout.writeln();
  stdout.writeAll(['a', 'b', 'c'], '-');
  stderr.write(null);
  return 0;
}
''');

        expect(result.error?.message, isNull);
        expect(tagged(result.output.lines), [
          'stdout:42',
          'stdout:',
          'stdout:a-b-c',
          // Not an empty line: a script that printed `null` said something, and
          // a transcript that showed nothing would hide the bug it is about.
          'stderr:null',
        ]);
      },
      timeout: const Timeout(Duration(seconds: 90)),
    );

    test('WONEPRPC110-3: a bare interpreter still refuses `dart:io`, which is '
        'why the host grants it [1001]', () {
      // The interpreter's own default, pinned. The host's grant
      // (`webworkGrantScriptPermissions`) exists because of it; the day the
      // default changes is the day this fails, and the grant can be revisited
      // rather than silently becoming redundant.
      expect(
        () => D4rt().execute(
          source: """
import 'dart:io';

String main() => Platform.pathSeparator;
""",
        ),
        throwsA(predicate((e) => '$e'.contains('FilesystemPermission'))),
      );
    });
  });

  // ───────────────────────────────────────────────────────────────────────
  group('R2 it streams', () {
    test('WONEPRPC110-4: every line reaches the caller before the run ends '
        '[0923]', () async {
      // §5.4 streams rather than buffering to completion. Asserting that the
      // settled transcript matches would pass for a host that gathered
      // everything and handed it over at the end, so the discriminator is that
      // the caller *already had* the lines when the future completed.
      final live = <String>[];
      var seenBeforeDone = 0;
      final result = await run(
        host,
        '''
import 'package:webwork/webwork.dart';

int main() {
  for (var i = 0; i < 5; i++) {
    print('line \$i');
  }
  return 5;
}
''',
        onOutput: (line) {
          live.add('${line.stream.name}:${line.text}');
          seenBeforeDone = live.length;
        },
      );

      expect(result.error?.message, isNull);
      expect(
        seenBeforeDone,
        5,
        reason: 'the last line arrived before `run` completed',
      );
      expect(
        live,
        tagged(result.output.lines),
        reason:
            'and the live sink and the settled transcript agree — one '
            'source, not two',
      );
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('WONEPRPC110-5: a caller that wants no lines still gets the '
        'transcript [0923]', () async {
      final result = await run(host, '''
import 'package:webwork/webwork.dart';

int main() {
  print('quiet');
  return 0;
}
''');
      expect(tagged(result.output.lines), ['stdout:quiet']);
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('WONEPRPC110-6: a run that FAILED still reports what it printed '
        '[0923]', () async {
      // The commonest reason anybody reads a transcript. The lines have to
      // survive the rollback, which is why the collector is owned by `run`
      // rather than by the execute path that throws.
      final document = doc();
      final result = await run(host, '''
import 'package:webwork/webwork.dart';

int main() {
  print('before');
  document.require('$idNote').headline = 'Renamed';
  stderr.writeln('about to fail');
  throw StateError('boom');
}
''', document: document);

      expect(result.status, ScriptRunStatus.failed);
      expect(tagged(result.output.lines), [
        'stdout:before',
        'stderr:about to fail',
      ]);
      expect(
        document.sections[idNote]!.headline,
        'Notes',
        reason:
            'and the write it made was rolled back — the transcript is '
            'what is left of a run that did nothing',
      );
    }, timeout: const Timeout(Duration(seconds: 90)));
  });

  // ───────────────────────────────────────────────────────────────────────
  group('R3 it is bounded, and says so', () {
    test(
      'WONEPRPC110-7: a runaway is capped and the drop is counted [0923]',
      () async {
        // The case a transcript must not turn into an out-of-memory, and the
        // case somebody is most likely reading one about. The cap is enforced in
        // the **worker**: a host-side cap would still have paid the port for
        // every line.
        final result = await run(host, '''
import 'package:webwork/webwork.dart';

int main() {
  for (var i = 0; i < ${TomOutputTranscript.maxLines + 25}; i++) {
    print('spam \$i');
  }
  return 0;
}
''');

        expect(result.error?.message, isNull);
        expect(
          result.output.lines,
          hasLength(TomOutputTranscript.maxLines),
        );
        expect(result.output.droppedLines, 25);
        expect(result.output.truncated, isTrue);
        // The **oldest** are kept: a transcript is read forwards, and the first
        // thing a runaway prints is what explains it.
        expect(result.output.lines.first.text, 'spam 0');
        expect(
          result.output.lines.last.text,
          'spam ${TomOutputTranscript.maxLines - 1}',
        );
      },
      timeout: const Timeout(Duration(seconds: 120)),
    );

    test('WONEPRPC110-8: one enormous line is clipped, and says how much '
        '[0923]', () async {
      // A single write can defeat a line cap on its own — a script that prints
      // a whole document body makes one.
      final result = await run(host, '''
import 'package:webwork/webwork.dart';

int main() {
  print('x' * ${TomOutputTranscript.maxLineLength + 130});
  return 0;
}
''');

      final line = result.output.lines.single.text;
      expect(line, startsWith('x' * 100));
      expect(
        line,
        contains('130 more characters'),
        reason:
            'the clipping is stated in the line, so a suspiciously round '
            'length is explained rather than guessed at',
      );
      expect(line.length, lessThan(TomOutputTranscript.maxLineLength + 60));
    }, timeout: const Timeout(Duration(seconds: 90)));
  });

  // ───────────────────────────────────────────────────────────────────────
  group('R4 the transcript never reaches the log', () {
    test(
      'WONEPRPC110-9: `toDiagnostics` carries no output [0923]',
      () async {
        // D3 §7.1 logs locators and never contents, and a transcript is content
        // by definition — it is whatever the program chose to say. The rule holds
        // structurally: the transcript is on the *result*, and the log is written
        // from the *record*.
        final log = TomInMemoryDiagnostics();
        final logging = WebworkD4rtScriptHost(diagnostics: log);
        addTearDown(logging.dispose);

        final result = await logging.run(
          WebworkScriptRun(
            document: doc(),
            source: WebworkScriptSource(
              source: '''
import 'package:webwork/webwork.dart';

int main() {
  print('SECRET_TRANSCRIPT_LINE');
  stderr.writeln('SECRET_TRANSCRIPT_LINE');
  return 0;
}
''',
            ),
          ),
        );

        expect(tagged(result.output.lines), hasLength(2));
        expect(
          '${result.toDiagnostics()}',
          isNot(contains('SECRET_TRANSCRIPT_LINE')),
        );
        final logged = log.events.map((e) => '${e.toMap()}').join('\n');
        expect(logged, contains('script.run'), reason: 'the run was logged');
        expect(
          logged,
          isNot(contains('SECRET_TRANSCRIPT_LINE')),
          reason: 'and nothing it printed was',
        );
      },
      timeout: const Timeout(Duration(seconds: 90)),
    );

    test('WONEPRPD151-1: the `script.run` line counts what a run wrote and '
        'what was dropped, and carries none of it [1001]', () async {
      // A count is not a line: "printed nothing" and "printed two thousand
      // lines and was truncated" are facts about the run, and without them a
      // silent run and a runaway look identical in the log.
      final log = TomInMemoryDiagnostics();
      final logging = WebworkD4rtScriptHost(diagnostics: log);
      addTearDown(logging.dispose);

      Future<Map<String, Object?>> logged(String body) async {
        log.clear();
        await logging.run(
          WebworkScriptRun(
            document: doc(),
            source: WebworkScriptSource(
              source:
                  """
import 'package:webwork/webwork.dart';

int main() {
$body
  return 0;
}
""",
            ),
          ),
        );
        return log.events
            .singleWhere((e) => e.operation == 'script.run')
            .toMap();
      }

      final silent = await logged('');
      expect(silent['outputLines'], 0);
      expect(silent['droppedOutputLines'], 0);

      final chatty = await logged("""
  print('SECRET_TRANSCRIPT_LINE');
  stderr.writeln('SECRET_TRANSCRIPT_LINE');
""");
      expect(chatty['outputLines'], 2);
      expect(chatty['droppedOutputLines'], 0);
      expect('$chatty', isNot(contains('SECRET_TRANSCRIPT_LINE')));

      final total = TomOutputTranscript.maxLines + 500;
      final runaway = await logged("""
  for (var i = 0; i < $total; i++) {
    print('SECRET_TRANSCRIPT_LINE \$i');
  }
""");
      expect(runaway['outputLines'], total);
      expect(runaway['droppedOutputLines'], 500);
      expect('$runaway', isNot(contains('SECRET_TRANSCRIPT_LINE')));
    }, timeout: const Timeout(Duration(seconds: 120)));
  });
}
