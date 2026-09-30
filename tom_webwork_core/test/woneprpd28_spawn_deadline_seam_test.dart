/// woneprpd28 — a test that spawns a child bounds itself, in every package.
///
/// A test that waits for a child is bounded twice: by the wait it states and
/// by the harness. The harness timer starts earlier, so equal bounds are not a
/// tie — the harness wins, abandons the body mid-wait and leaves a live child.
/// The rule is `harness >= 2 × the longest wait`, and it is a seam of the
/// package audit, so it covers every `tom_webwork_*` package and is part of
/// the command CI already runs.
///
/// The fixtures spell the spawn as `SPAWN` and the annotation as `BOUND`. The
/// audit reads this file too, and it matches text: written out, a fixture here
/// would make this file a spawning test that states no bound.
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../tool/package_seams.dart';
import 'package:tom_webwork_testkit/workspace_roots.dart';

String snippet(String withPlaceholders) => withPlaceholders
    .replaceAll('SPAWN', 'Process.start')
    .replaceAll('BOUND', '@Timeout');

void main() {
  late Directory scratch;
  var counter = 0;

  setUp(() {
    scratch = Directory(
      p.join(workspaceZtmp().path, 'woneprpd28_seam_${counter++}'),
    )..createSync(recursive: true);
  });
  tearDown(() => scratch.deleteSync(recursive: true));

  void write(String path, String text) => File(p.join(scratch.path, path))
    ..createSync(recursive: true)
    ..writeAsStringSync(snippet(text));

  /// Two packages: one whose library spawns, one that only uses it.
  void repository({Map<String, String> tests = const {}}) {
    write('tom_webwork_ai/pubspec.yaml', 'name: tom_webwork_ai\n');
    write('tom_webwork_ai/lib/src/transport.dart', '''
import 'dart:io';

class NodeTransport {
  NodeTransport({this.startupTimeout = const Duration(seconds: 30)});
  final Duration startupTimeout;
  Future<void> connect() async {
    await SPAWN('node', const []);
  }
}

Future<void> launchServer() => NodeTransport().connect();
''');
    write('tom_webwork_ai/lib/src/pure.dart', '''
class Codec {
  String encode(String text) => text;
}
''');
    write('tom_webwork_ai/test/support/timings.dart',
        'const startupBound = Duration(seconds: 30);\n');
    write('tom_webwork_app/pubspec.yaml', 'name: tom_webwork_app\n');
    // One well-formed spawning file of each kind, so that a fixture adding an
    // offender is judged on the offender alone.
    write('tom_webwork_ai/test/direct_ok_test.dart', '''
BOUND(Duration(seconds: 60))
library;

void main() {
  test('runs', () async {
    await SPAWN('node', const []);
  });
}
''');
    write('tom_webwork_app/test/indirect_ok_test.dart', '''
BOUND(Duration(minutes: 2))
library;

void main() {
  test('joins', () async {
    await NodeTransport(startupTimeout: const Duration(seconds: 60)).connect();
  });
}
''');
    tests.forEach(write);
  }

  List<String> messages() =>
      [for (final v in auditSpawnDeadlines(scratch.path)) v.message];

  group('woneprpd28 what counts as spawning', () {
    test(
        'WONEPRPD28-01: a test that starts a process itself is found [0929]',
        () {
      repository();
      final found = spawningTestFiles(scratch.path);
      final direct = found.singleWhere(
          (f) => f.path == 'tom_webwork_ai/test/direct_ok_test.dart');
      expect(direct.direct, isTrue);
    });

    test(
        'WONEPRPD28-02: a test that only builds something which spawns is '
        'found too — in another package than the one that declares it [0929]',
        () {
      repository();
      final indirect = spawningTestFiles(scratch.path).singleWhere(
          (f) => f.path == 'tom_webwork_app/test/indirect_ok_test.dart');
      expect(indirect.direct, isFalse);
      expect(indirect.through, ['NodeTransport']);
    });

    test(
        'WONEPRPD28-03: a top-level function of a spawning file counts as '
        'much as its class, and a test helper as much as a library [0929]',
        () {
      repository(tests: {
        'tom_webwork_app/test/support/build.dart': '''
Future<void> buildWeb() async {
  await SPAWN('flutter', const ['build', 'web']);
}
''',
        'tom_webwork_app/test/by_function_test.dart': '''
BOUND(Duration(minutes: 10))
library;

void main() {
  test('a', () => launchServer());
  test('b', () => buildWeb());
}
''',
      });
      final found = spawningTestFiles(scratch.path).singleWhere(
          (f) => f.path == 'tom_webwork_app/test/by_function_test.dart');
      expect(found.through, ['buildWeb', 'launchServer']);
      expect(messages(), isEmpty);
    });

    test(
        'WONEPRPD28-04: a test of a file that spawns nothing is not a '
        'spawning test, and a name in a comment is not a use [0929]', () {
      repository(tests: {
        'tom_webwork_ai/test/codec_test.dart': '''
// NodeTransport() is what the contract suite builds; SPAWN('x') is not here.
void main() {
  test('encodes', () => Codec().encode('a'));
}
''',
      });
      expect(
        spawningTestFiles(scratch.path).map((f) => f.path),
        isNot(contains('tom_webwork_ai/test/codec_test.dart')),
      );
      expect(messages(), isEmpty);
    });
  });

  group('woneprpd28 the rule', () {
    test(
        'WONEPRPD28-05: a new spawning file that states no bound fails, '
        'whichever package it is in and however it spawns [0929]', () {
      repository(tests: {
        'tom_webwork_app/test/new_direct_test.dart': '''
void main() {
  test('runs', () async {
    await SPAWN('open', const []);
  });
}
''',
        'tom_webwork_ai/test/new_indirect_test.dart': '''
void main() {
  test('joins', () => NodeTransport().connect());
}
''',
      });
      final found = messages();
      expect(found, hasLength(2));
      expect(
        found,
        containsAll(<Matcher>[
          allOf(
            contains('tom_webwork_app/test/new_direct_test.dart'),
            contains('spawns a child and declares no library-level'),
          ),
          allOf(
            contains('tom_webwork_ai/test/new_indirect_test.dart'),
            contains('through NodeTransport'),
          ),
        ]),
      );
    });

    test(
        'WONEPRPD28-06: a bound equal to the wait is a violation — and so is '
        'anything short of twice it [0929]', () {
      for (final (harness, passes) in [
        ('seconds: 30', false),
        ('seconds: 59', false),
        ('seconds: 60', true),
        ('minutes: 1', true),
        ('minutes: 1, seconds: 30', true),
      ]) {
        repository(tests: {
          'tom_webwork_ai/test/ordered_test.dart': '''
BOUND(Duration($harness))
library;

void main() {
  test('joins', () =>
      NodeTransport(startupTimeout: const Duration(seconds: 30)).connect());
}
''',
        });
        expect(messages(), passes ? isEmpty : hasLength(1), reason: harness);
        if (!passes) {
          expect(messages().single, contains('is not 2 times its longest wait'));
        }
      }
    });

    test(
        'WONEPRPD28-07: the wait may be a shared constant, which is read '
        'where it is declared [0929]', () {
      repository(tests: {
        'tom_webwork_ai/test/constant_test.dart': '''
BOUND(Duration(seconds: 45))
library;

void main() {
  test('joins', () =>
      NodeTransport(startupTimeout: startupBound).connect());
}
''',
      });
      expect(messages().single, contains('45.0s is not 2 times'));
      expect(messages().single, contains('30.0s'));
    });

    test(
        'WONEPRPD28-08: a wait the check cannot read is reported, not '
        'skipped [0929]', () {
      repository(tests: {
        'tom_webwork_ai/test/computed_test.dart': '''
BOUND(Duration(seconds: 90))
library;

void main() {
  test('joins', () =>
      NodeTransport(startupTimeout: boundFor(platform)).connect());
}
''',
      });
      expect(messages().single, contains('states a wait the check cannot read'));
    });

    test(
        'WONEPRPD28-09: a `.timeout(…)` on a spawned process is a wait like '
        'any other [0929]', () {
      repository(tests: {
        'tom_webwork_ai/test/run_test.dart': '''
BOUND(Duration(seconds: 100))
library;

void main() {
  test('runs', () async {
    final child = await SPAWN('dart', const ['run']);
    await child.exitCode.timeout(const Duration(seconds: 90));
  });
}
''',
      });
      expect(messages().single, contains('100.0s is not 2 times'));
    });

    test(
        'WONEPRPD28-10: a per-test timeout replaces the library bound, so it '
        'is held to the ratio for the waits in its own test [0929]', () {
      repository(tests: {
        'tom_webwork_ai/test/per_test_test.dart': '''
BOUND(Duration(minutes: 5))
library;

void main() {
  test('short', () =>
      NodeTransport(startupTimeout: const Duration(seconds: 60)).connect(),
      timeout: const Timeout(Duration(seconds: 90)));
  test('long', () =>
      NodeTransport(startupTimeout: const Duration(seconds: 60)).connect(),
      timeout: const Timeout(Duration(minutes: 3)));
  test('unrelated', () => Codec().encode('a'),
      timeout: const Timeout(Duration(seconds: 5)));
}
''',
      });
      final found = messages();
      expect(found, hasLength(1));
      expect(found.single, contains('per_test_test.dart:5'));
      expect(found.single, contains("test's own timeout 90.0s"));
    });

    test(
        'WONEPRPD28-11: a library bound that is not a duration is not a '
        'bound the rule can hold to anything [0929]', () {
      repository(tests: {
        'tom_webwork_ai/test/factor_test.dart': '''
BOUND.factor(4)
library;

void main() {
  test('joins', () => NodeTransport().connect());
}
''',
      });
      expect(messages().single, contains('declares no library-level'));
    });
  });

  group('woneprpd28 the seam', () {
    test(
        'WONEPRPD28-12: a walk that found nothing spawning, or nothing '
        'spawning indirectly, fails rather than passing empty [0929]', () {
      write('tom_webwork_core/pubspec.yaml', 'name: tom_webwork_core\n');
      write('tom_webwork_core/test/a_test.dart', 'void main() {}\n');
      expect(messages().single, contains('proved nothing'));

      write('tom_webwork_core/test/b_test.dart', '''
BOUND(Duration(seconds: 60))
library;

void main() {
  test('runs', () => SPAWN('x', const []));
}
''');
      expect(messages().single,
          contains('indirect half of the detector matched nothing'));
    });

    test(
        'WONEPRPD28-13: the seam is part of the whole audit, under its own '
        'name [0929]', () {
      repository(tests: {
        'tom_webwork_app/test/new_test.dart':
            "void main() { test('a', () => NodeTransport().connect()); }\n",
      });
      final seams = auditAllSeams(
        webworkRoot: scratch.path,
        workspaceRoot: scratch.path,
      ).where((v) => v.seam == 'TEST-DEADLINE');
      expect(seams, hasLength(1));
      expect(seams.single.message, contains('tom_webwork_app/test/new_test.dart'));
    });

    test(
        'WONEPRPD28-14: every spawning test file in the repository bounds '
        'itself [0929]', () {
      final root = findWebworkRepoRoot().path;
      expect(auditSpawnDeadlines(root).map((v) => v.message), isEmpty);
    });

    test(
        'WONEPRPD28-15: the repository\'s own spawning files are found — in '
        'more than one package, and both ways [0929]', () {
      final found = spawningTestFiles(findWebworkRepoRoot().path);
      final packages = {for (final f in found) f.path.split('/').first};
      expect(packages.length, greaterThanOrEqualTo(4));
      expect(
        found.map((f) => f.path),
        containsAll(<String>[
          // Direct.
          'tom_webwork_web/test/web_build_test.dart',
          'tom_webwork_core/test/wonecodeprpb3_web_safe_core_test.dart',
          // Indirect only: no process call in the file at all.
          'tom_webwork_ai/test/woneprp8_privacy_conformance_test.dart',
          'tom_webwork_app/test/woneprpc88_ai_join_live_test.dart',
        ]),
      );
      final privacy = found.singleWhere((f) =>
          f.path == 'tom_webwork_ai/test/woneprp8_privacy_conformance_test.dart');
      expect(privacy.direct, isFalse);
      expect(privacy.through, contains('StandaloneNodeAiTransport'));
      // And this file is not one of them: its fixtures are spelled aside.
      expect(
        found.map((f) => f.path),
        isNot(contains(
            'tom_webwork_core/test/woneprpd28_spawn_deadline_seam_test.dart')),
      );
    });
  });
}
