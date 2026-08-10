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
/// The walk itself is [importClosureOf], shared with the woneprp5 entry-point
/// seams and the woneprpb16 package audit — see `tool/package_seams.dart` for
/// why it lives there. It is deliberately *transitive over this package only*:
/// a `dart:io` import three libraries deep is the failure mode that matters,
/// because it is the one nobody sees at the entry point; a third-party package
/// pulling in `dart:io` is a dependency decision rather than a slip, and is
/// caught by guard 1 once a Flutter web build runs it.
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../tool/package_seams.dart';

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
        Platform.resolvedExecutable,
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
    }, timeout: const Timeout(Duration(minutes: 3)));
  });
}
