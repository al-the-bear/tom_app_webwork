/// woneprpc111 — where a failed run points, and where it refuses to.
///
/// The item asked for "the D4rt stack mapped back to script source positions".
/// The frames have two producers:
///
///  * a **parse** failure is answered by the syntactic analyzer already in
///    front of a run, which knows every parse error's exact offset — d4rt only
///    states its own as prose inside the message;
///  * a **runtime** failure is answered by the interpreter: since `tom_d4rt`
///    1.224.0 (woneqr31) `D4rt.lastErrorTrace` lists the interpreted frames the
///    error passed through, innermost first, each with the script function's
///    name and the 1-based line and column of the statement it was executing.
///    The worker carries the main program's frames over the port.
///
/// What a frame never comes from is the message. The line used to be scraped
/// out of it with `RegExp(r'[Ll]ine[: ]\s*(\d+)')`, which found the right
/// number for a parse diagnostic and would equally have found one a user wrote
/// into their own error text.
///
/// One runtime failure still carries no frames, and that is the interpreter's
/// to answer: an undefined name (WONEPRPC111-5) reaches the host with an empty
/// `lastErrorTrace`. The panel degrades to the message alone, as §5.4 asks.
library;

import 'package:test/test.dart';
import 'package:tom_basics/diagnostics.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_scripts/tom_webwork_scripts.dart';

const idRoot = '7f3c9e21-1111-4a5b-8c6d-000000000901';

WebworkDocument doc() => WebworkDocument.of(rootId: idRoot, sections: [
  WebworkSection(
  id: idRoot, headline: 'Root', type: WebworkSectionType.container),
])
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
  group('R2 a runtime failure points at the script\'s own frames', () {
    test('WONEPRPC111-3: a nested throw carries one frame per interpreted '
        'call, innermost first [1002]', () async {
      // The case the item was written for. Three interpreted calls deep, so
      // three frames: where `deep` threw, where `middle` called it, where
      // `main` called `middle`.
      final result = await run(host, '''
void deep() {
  throw StateError('boom');
}
void middle() {
  deep();
}
String main() {
  middle();
  return 'x';
}
''');

      expect(result.status, ScriptRunStatus.failed);
      expect(result.error!.message, contains('boom'));
      expect(
          [
            for (final f in result.error!.frames)
              '${f.member}@${f.line}:${f.column}'
          ],
          ['deep@2:3', 'middle@5:3', 'main@8:3'],
          reason: 'the interpreter\'s own trace, mapped to script positions '
              'and carried over the worker port');
      expect(result.error!.line, 2, reason: 'the innermost frame is the throw');
      expect(result.error!.frames.every((f) => f.sectionId == null), isTrue,
          reason: 'the host knows one source; a splice is the controller\'s '
              'to resolve');
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('WONEPRPC111-4: a message that mentions a line does not become one '
        '[1002]', () async {
      // The regression the regex made possible. `line 999` is the user's own
      // prose; the frame is where the throw actually is.
      final result = await run(host, '''
String main() {
  throw StateError('failed at line 999 of the input');
}
''');

      expect(result.status, ScriptRunStatus.failed);
      expect(result.error!.message, contains('line 999'));
      expect(
          [for (final f in result.error!.frames) '${f.member}@${f.line}:${f.column}'],
          ['main@2:3']);
      expect(result.error!.line, 2);
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('WONEPRPC111-5: an undefined name fails at run time with no frames '
        '[1002]', () async {
      // `parseString` accepts it — it is a *resolution* error, not a syntax
      // one — so the analyzer has nothing to say, and `tom_d4rt` 1.224.0
      // reports an `UndefinedNameD4rtException` with an empty
      // `lastErrorTrace`. Pinned so the day the interpreter attaches a trace
      // to it, this test says so.
      final result = await run(host, '''
String main() {
  return nosuchvariable;
}
''');

      expect(result.status, ScriptRunStatus.failed);
      expect(result.error!.message, contains('nosuchvariable'));
      expect(result.error!.kind, isNot('parse'));
      expect(result.error!.frames, isEmpty);
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('WONEPRPC111-8: a runtime frame logs its position and withholds its '
        'member [1002]', () async {
      // D3 §7.1: a line is a coordinate, a function name is program text.
      final log = TomInMemoryDiagnostics();
      final logging = WebworkD4rtScriptHost(diagnostics: log);
      addTearDown(logging.dispose);
      final result = await logging.run(WebworkScriptRun(
        document: doc(),
        source: WebworkScriptSource(source: '''
void secretHelperName() {
  throw StateError('boom');
}
String main() {
  secretHelperName();
  return 'x';
}
'''),
      ));

      expect(result.error!.frames.first.member, 'secretHelperName');
      final logged = log.events.map((e) => '${e.toMap()}').join('\n');
      expect(logged, contains('line: 2'));
      expect(logged, isNot(contains('secretHelperName')));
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
          await host.analyze(WebworkScriptSource(source: source));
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

      final log = TomInMemoryDiagnostics();
      final logging = WebworkD4rtScriptHost(diagnostics: log);
      addTearDown(logging.dispose);
      await logging.run(WebworkScriptRun(
        document: doc(),
        source: WebworkScriptSource(source: '''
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
