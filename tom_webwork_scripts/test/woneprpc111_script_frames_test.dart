/// woneprpc111 — where a failed run points, and where it refuses to.
///
/// The item asked for "the D4rt stack mapped back to script source positions".
/// **There is no such stack.** Measured against `tom_d4rt` as this workspace
/// resolves it:
///
///  * a script `throw` reaches the host as the **thrown value itself**
///    (`Bad state: boom`), carrying the *interpreter's* Dart trace —
///    `throwAsHostFacingError` unwraps and rethrows deliberately;
///  * no `D4rtException` subtype carries an `AstNode`, an offset or a line, and
///    the interpreter tracks no interpreted call stack anywhere;
///  * only a **parse** failure states a position at all, and it states it as
///    prose inside the message: `(line 2, column 11)`.
///
/// So the frame list has exactly one producer, and it is not the interpreter:
/// it is the syntactic analyzer already sitting in front of a run, which knows
/// every parse error's exact offset. Everything else honestly has no position,
/// which is what §5.4's "degrade to the message alone" means here — reached by
/// there being nothing to show rather than by a check.
///
/// What this replaces is worse than nothing: the line used to be scraped out of
/// the message with `RegExp(r'[Ll]ine[: ]\s*(\d+)')`, which found the right
/// number for a parse diagnostic and would equally have found one a user wrote
/// into their own error text.
library;

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_scripts/tom_webwork_scripts.dart';

const idRoot = '7f3c9e21-1111-4a5b-8c6d-000000000901';

WebworkDocument doc() => WebworkDocument(rootId: idRoot)
  ..adoptSection(WebworkSection(
      id: idRoot, headline: 'Root', type: WebworkSectionType.container))
  ..markClean();

Future<WebworkScriptResult> run(WebworkD4rtScriptHost host, String source) =>
    host.run(WebworkScriptRun(
      document: doc(),
      source: WebworkScriptSource(source: source),
    ));

void main() {
  late WebworkD4rtScriptHost host;

  setUp(() => host = WebworkD4rtScriptHost());
  tearDown(() => host.dispose());

  // ───────────────────────────────────────────────────────────────────────
  group('R1 a parse failure knows exactly where it is', () {
    test('WONEPRPC111-1: every parse error is a frame, in source order [0923]',
        () async {
      final result = await run(host, '''
String main() {
  var a = ;
  var b = ;
  return 'x';
}
''');

      expect(result.status, ScriptRunStatus.failed);
      expect(result.error!.kind, 'parse');
      expect([for (final f in result.error!.frames) '${f.line}:${f.column}'],
          ['2:11', '3:11'],
          reason: 'exact offsets through the analyzer\'s `lineInfo`, not line '
              'numbers lifted out of d4rt\'s prose');
      // Source order **is** innermost-first for a parse failure: the first
      // thing the parser could not read is the thing to look at, and
      // everything after it is a consequence.
      expect(result.error!.line, 2);
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('WONEPRPC111-2: `line` is derived from the frames, never a second '
        'field [0923]', () {
      // Two answers to one question is how a panel comes to show one position
      // and jump to another.
      const error = WebworkScriptError('boom', frames: [
        WebworkScriptFrame(line: 7, column: 3),
        WebworkScriptFrame(line: 2),
      ]);
      expect(error.line, 7);
      expect(const WebworkScriptError('boom').line, isNull);
      expect('$error', 'boom (line 7:3)');
      expect('${const WebworkScriptError("boom")}', 'boom');
    });
  });

  // ───────────────────────────────────────────────────────────────────────
  group('R2 a runtime failure has no position, and says none', () {
    test('WONEPRPC111-3: a nested throw carries no frames [0923]', () async {
      // The case the item was written for, and the one that cannot be served:
      // d4rt hands the host the thrown value with the interpreter's own Dart
      // trace, and tracks no interpreted call stack to map.
      final result = await run(host, '''
void deep() { throw StateError('boom'); }
void middle() { deep(); }
String main() { middle(); return 'x'; }
''');

      expect(result.status, ScriptRunStatus.failed);
      expect(result.error!.message, contains('boom'));
      expect(result.error!.frames, isEmpty);
      expect(result.error!.line, isNull,
          reason: '§5.4 degrades to the message alone — by there being nothing '
              'to show, not by a check that could be forgotten');
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('WONEPRPC111-4: a message that mentions a line does not become one '
        '[0923]', () async {
      // The regression the regex made possible. `line 999` is the user's own
      // prose; pointing the panel at it would send a reader to a line that has
      // nothing to do with the failure — and in a shorter script, to one that
      // does not exist.
      final result = await run(host, '''
String main() {
  throw StateError('failed at line 999 of the input');
}
''');

      expect(result.status, ScriptRunStatus.failed);
      expect(result.error!.message, contains('line 999'));
      expect(result.error!.frames, isEmpty);
      expect(result.error!.line, isNull);
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('WONEPRPC111-5: an undefined name is a runtime failure too [0923]',
        () async {
      // `parseString` accepts it — it is a *resolution* error, not a syntax
      // one — so this is the case that proves the frames come from the parser
      // rather than from "the run failed".
      final result = await run(host, '''
String main() {
  return nosuchvariable;
}
''');

      expect(result.status, ScriptRunStatus.failed);
      expect(result.error!.message, contains('nosuchvariable'));
      expect(result.error!.frames, isEmpty);
    }, timeout: const Timeout(Duration(seconds: 90)));
  });

  // ───────────────────────────────────────────────────────────────────────
  group('R3 the analyzer and the run agree', () {
    test('WONEPRPC111-6: `analyze` reports the same positions a failed run '
        'does [0923]', () async {
      // One producer, so the gate in front of a run and the verdict after one
      // cannot disagree about where the problem is.
      const source = '''
String main() {
  var a = ;
  return 'x';
}
''';
      final analysis =
          await host.analyze(const WebworkScriptSource(source: source));
      final result = await run(host, source);

      expect(analysis.ok, isFalse);
      expect(
          [for (final e in analysis.errors) '${e.line}'],
          [for (final f in result.error!.frames) '${f.line}'],
          reason: 'the run\'s frames ARE the analysis, asked for again');
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('WONEPRPC111-7: the D3 §7 log carries positions and no source [0923]',
        () async {
      // §7.1 logs locators and never contents. A line number is a coordinate; a
      // function name is a fragment of the program, so `member` is on the frame
      // and deliberately not in its log form.
      const frame = WebworkScriptFrame(line: 4, column: 9, member: 'tidyUp');
      expect(frame.toDiagnostics(), {'line': 4, 'column': 9});
      expect(frame.toMap()['member'], 'tidyUp');

      final log = WebworkInMemoryDiagnostics();
      final logging = WebworkD4rtScriptHost(diagnostics: log);
      addTearDown(logging.dispose);
      await logging.run(WebworkScriptRun(
        document: doc(),
        source: const WebworkScriptSource(source: '''
String main() {
  var SECRET_IDENTIFIER = ;
  return 'x';
}
'''),
      ));

      final logged = log.events.map((e) => '${e.toMap()}').join('\n');
      expect(logged, contains('script.run'));
      expect(logged, isNot(contains('SECRET_IDENTIFIER')),
          reason: 'the message is the parser\'s, and the parser quotes the '
              'source — so a run that logs the message logs the program');
    }, timeout: const Timeout(Duration(seconds: 90)));
  });
}
