/// The web-safety of the default core entry point, executed rather than
/// asserted.
///
/// D3 §5 gives web a **GitHub-only** platform: a document store, the codecs,
/// the merge engine and the sync engine all run there; only the local-filesystem
/// backend does not exist. That is a link-time claim about
/// `package:tom_webwork_core/tom_webwork_core.dart`, and link-time claims rot
/// silently — one `import 'dart:io'` added for a convenience helper takes the
/// whole platform away, and nothing in a VM test run notices.
///
/// **Two guards, because neither alone is sufficient.** This is not belt and
/// braces; the two catch disjoint failures:
///
/// 1. The dart2js test runs the real compiler, which is the only thing that
///    catches codegen-level problems — most importantly integer literals above
///    2^53, which are a hard error under dart2js and a silent success on the
///    VM. It was exactly this that made the entry point unlinkable before (the
///    FNV-1a offset basis in `LocalFileSystemStorage._digest`).
/// 2. The static closure walk exists because `dart compile js` from the plain
///    Dart SDK **accepts `dart:io`** — the SDK ships a throwing stub for it.
///    Flutter's web build passes `--platform-binaries=…/flutter_web_sdk/kernel`,
///    which has no such stub, so the compile that matters in CI is not the
///    compile available here. The static walk closes that gap without depending
///    on a Flutter toolchain.
///
/// **The compiler is located, never assumed.** `Platform.resolvedExecutable`
/// is the *runner's* binary, and that is the Dart CLI only under `dart test`.
/// Under `flutter test` it is `flutter_tester`, which does not merely reject
/// `compile js` — measured, it prints three engine errors, starts a Dart VM
/// service and **never exits**, so `Process.run` waits for ever and only the
/// library timeout ends it. A guard whose wrong-runner failure is a three
/// minute hang is one people learn to distrust, and this one is load-bearing:
/// a single `dart:io` import in the default barrel takes the whole web
/// platform away. [_dartExecutable] therefore returns something named `dart`
/// or nothing at all, which closes that failure class by construction rather
/// than by a timeout.
///
/// The walk itself is [importClosureOf], shared with the woneprp5 entry-point
/// seams and the woneprpb16 package audit — see `tool/package_seams.dart` for
/// why it lives there. It is deliberately *transitive over this package only*:
/// a `dart:io` import three libraries deep is the failure mode that matters,
/// because it is the one nobody sees at the entry point; a third-party package
/// pulling in `dart:io` is a dependency decision rather than a slip, and is
/// caught by guard 1 once a Flutter web build runs it.
///
/// **Deadline.** This file spawns a child — it runs a dart2js compile — so it states its own
/// harness bound (seam TEST-DEADLINE).
@Timeout(Duration(minutes: 2))
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../tool/package_seams.dart';

/// The Dart CLI, or null when this machine has none on offer.
///
/// Split from its two inputs so both branches are reachable from a test: the
/// machine this runs on has a Dart CLI by definition, so the interesting case
/// — the one this todo exists for — could not otherwise be exercised at all.
///
/// Two sources, cheapest first. When the runner **is** the Dart CLI nothing is
/// spawned, which is why the ordinary `dart test` path costs nothing; under
/// any other runner the PATH is asked. What it will not do is hand back the
/// runner's own binary on faith — see the header for what that costs.
String? dartFrom(String running, String? Function() lookupOnPath) {
  if (p.basenameWithoutExtension(running) == 'dart') return running;
  final found = lookupOnPath();
  return (found == null || found.isEmpty) ? null : found;
}

String? _dartOnPath() {
  final found = Process.runSync(
    Platform.isWindows ? 'where' : 'which',
    const ['dart'],
    runInShell: false,
  );
  if (found.exitCode != 0) return null;
  return (found.stdout as String).trim().split('\n').first.trim();
}

String? _dartExecutable() =>
    dartFrom(Platform.resolvedExecutable, _dartOnPath);

/// Why the compile probe cannot run, or null when it can.
///
/// The **sentence is the deliverable** of this guard, not the branch: the
/// branch replaces a three-minute hang with an immediate failure, and what
/// makes that failure worth having is that it ends the investigation rather
/// than starting one. So it is a named function with a test on it, because
/// the condition itself is unreachable wherever this suite can run — a
/// machine with no Dart CLI cannot run `dart test`, and `flutter test` ships
/// one on PATH beside the runner. The case it exists for is an IDE or CI step
/// that invokes a runner by absolute path with a minimal environment.
String? missingDartReason(String? dart) => dart != null
    ? null
    : 'No Dart CLI found. This suite compiles the default entry point with '
        'dart2js, so it needs one: run it with `dart test` (tom_webwork_core '
        'is a pure-Dart package, so that is the correct invocation), or put '
        '`dart` on PATH. Under `flutter test` the runner is `flutter_tester`, '
        'which cannot compile — it does not even exit.';

void main() {
  final packageRoot = p.join(resolveWebworkRoot(Directory.current.path),
      'tom_webwork_core');

  /// Visited library (package-relative) → the `dart:` URIs it imports.
  Map<String, Set<String>> sdkImportsInClosure(String entryPoint) => {
        for (final entry in importClosureOf(entryPoint).entries)
          if (entry.value.any((uri) => uri.startsWith('dart:')))
            p.relative(entry.key, from: packageRoot): {
              ...entry.value.where((uri) => uri.startsWith('dart:')),
            },
      };

  group('WONECODEPRPC98 the compiler is located, not assumed', () {
    test('WONECODEPRPC98-1: under `dart test` the runner is the compiler, and '
        'nothing is spawned [0922]', () {
      // The property that keeps the ordinary path at ~1s: no subprocess is
      // needed to answer a question the runner already answers.
      var asked = false;
      expect(dartFrom('/sdk/bin/dart', () {
        asked = true;
        return '/elsewhere/dart';
      }), '/sdk/bin/dart');
      expect(asked, isFalse,
          reason: 'the PATH was consulted although the runner was already the '
              'Dart CLI');
    });

    test('WONECODEPRPC98-2: under another runner the PATH answers [0922]', () {
      // `flutter_tester` is the runner `flutter test` supplies. Measured, it
      // does not reject `compile js`: it prints three engine errors, starts a
      // Dart VM service and never exits. Finding a real `dart` is what turns
      // that three-minute hang into a one-second compile.
      expect(
        dartFrom('/flutter/cache/artifacts/engine/x/flutter_tester',
            () => '/sdk/bin/dart'),
        '/sdk/bin/dart',
      );
    });

    test('WONECODEPRPC98-3: with no Dart CLI anywhere the answer is null, not '
        'the runner [0922]', () {
      // The case the old code got wrong by construction: it handed back
      // whatever was running. Null is what lets the compile test fail in
      // milliseconds with a sentence instead of at a timeout with nothing.
      expect(dartFrom('/flutter/x/flutter_tester', () => null), isNull);
      expect(dartFrom('/flutter/x/flutter_tester', () => ''), isNull,
          reason: 'an empty `which` result is a miss, not a path');
    });

    test('WONECODEPRPC98-4: a missing CLI is explained, not merely refused '
        '[0922]', () {
      // What the guard is *for*. The branch itself cannot be reached where
      // this suite runs — see `missingDartReason` — so what is pinned is the
      // sentence, which is the part that has to survive an edit.
      expect(missingDartReason('/sdk/bin/dart'), isNull);

      final reason = missingDartReason(null);
      expect(reason, isNotNull);
      expect(reason, contains('dart test'),
          reason: 'the remedy has to be in it, or it is a complaint');
      expect(reason, contains('flutter_tester'),
          reason: 'naming the wrong runner is what ends the investigation — '
              'the reader is looking at a hang, not at a message');
      expect(reason, contains('pure-Dart'),
          reason: 'why `dart test` is correct here, so the remedy is not '
              'cargo-culted into a Flutter package');
    });

    test('WONECODEPRPC98-5: this machine resolves one [0922]', () {
      // Anti-vacuity for the three above: they drive a seam, and a seam whose
      // real caller is broken proves nothing.
      expect(_dartExecutable(), isNotNull);
      expect(p.basenameWithoutExtension(_dartExecutable()!), 'dart');
    });
  });

  group('WONECODEPRPB3 web-safe core', () {
    test('no library reachable from tom_webwork_core.dart imports dart:io', () {
      final entryPoint = p.join(packageRoot, 'lib', 'tom_webwork_core.dart');
      final closure = importClosureOf(entryPoint);

      // Sanity: the walk actually walked. A closure that resolved nothing would
      // pass the real assertion vacuously.
      expect(closure.length, greaterThan(10),
          reason: 'the import walk found almost nothing — it is not resolving '
              'paths, so the dart:io assertion below would pass vacuously');

      final offenders = {
        for (final entry in sdkImportsInClosure(entryPoint).entries)
          if (entry.value.contains('dart:io')) entry.key: entry.value,
      };
      expect(offenders, isEmpty,
          reason: 'D3 §5 gives web a GitHub-only platform, so the default '
              'entry point must link under dart2js. Move the offending code '
              'behind tom_webwork_io.dart instead of importing dart:io here.');
    });

    test('the io entry point is where dart:io actually lives', () {
      // The inverse of the rule above: if `dart:io` had simply been deleted
      // rather than moved, the first test would still pass and the local
      // filesystem backend would be gone. This pins the seam's other side.
      final closure = sdkImportsInClosure(
          p.join(packageRoot, 'lib', 'tom_webwork_io.dart'));
      expect(
          closure.entries
              .where((e) => e.value.contains('dart:io'))
              .map((e) => e.key),
          isNotEmpty);
    });

    test('the default entry point compiles under dart2js', () async {
      // Resolved **before** anything is spawned, so a machine with no Dart CLI
      // fails here in milliseconds with a sentence that ends the
      // investigation, rather than at the timeout with nothing to read.
      final dart = _dartExecutable();
      expect(missingDartReason(dart), isNull,
          reason: missingDartReason(dart) ?? '');

      final tmp = await Directory.systemTemp.createTemp('webwork_web_safe');
      addTearDown(() => tmp.delete(recursive: true));

      // A real compilation unit, not just a bare import: dart2js is free to
      // tree-shake an unused library away, and a guard that passes because
      // nothing was compiled guards nothing.
      final entry = File(p.join(tmp.path, 'web_entry.dart'))
        ..writeAsStringSync('''
import 'package:tom_webwork_core/tom_webwork_core.dart';

void main() {
  final doc = WebworkDocument(rootId: 'r');
  doc.adoptSection(WebworkSection(
      id: 'r', headline: 'root', type: WebworkSectionType.container));
  doc.updateHeadline('r', 'renamed');
  print(const SectionCodec().encode(doc.root));
}
''');

      final result = await Process.run(
        dart!,
        [
          'compile',
          'js',
          '--no-source-maps',
          // The entry lives outside the package (temp dirs are not build
          // output), so package resolution has to be pointed at the package
          // rather than discovered by walking up from the entry file.
          '--packages=${p.join(packageRoot, '.dart_tool', 'package_config.json')}',
          '-o',
          p.join(tmp.path, 'out.js'),
          entry.path,
        ],
        workingDirectory: packageRoot,
      );

      expect(result.exitCode, 0,
          reason: 'dart2js rejected the default entry point:\n'
              '${result.stdout}\n${result.stderr}');
      // A minute, not three. The compile itself is about a second; the old
      // bound existed to survive a hang that can no longer happen, because the
      // only binary this spawns is one named `dart` and a Dart CLI always
      // exits. What is left to survive is a cold SDK on a slow machine, and a
      // minute is ample for that without being a place to hide.
    }, timeout: const Timeout(Duration(minutes: 1)));
  });
}
