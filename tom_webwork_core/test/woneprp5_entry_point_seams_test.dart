/// woneprp5 — the default entry point's dependency seams, enforced.
///
/// `tom_webwork_core` carries three dependencies its default entry point must
/// not link: `kdbx` (GPL-3.0 — strategy §2.1 constraint 4) and
/// `tom_github_api` + an HTTP stack (overarching spec §5, obligation **S26**:
/// *core stays network-free*). Each lives behind its own entry point —
/// `tom_webwork_kdbx.dart`, `tom_webwork_github.dart`.
///
/// Both seams are one `export` line away from being decorative, and prose in a
/// library doc comment does not stop anyone from adding that line: the GitHub
/// backend *was* re-exported from the default barrel, which linked an HTTP
/// client into every consumer that only ever opens local files. Nothing failed,
/// because nothing was watching. This test watches.
///
/// It works on the source rather than on a resolved package graph on purpose —
/// a `pubspec.yaml` cannot express "this dependency is reachable from one entry
/// point only", so the constraint is a property of the import graph and has to
/// be checked there.
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

/// Package-qualified imports reachable from [entryPoint], following `import`
/// and `export` through this package's own `lib/` only.
///
/// Relative directives are traversed; `package:` and `dart:` directives are
/// recorded as leaves. That is exactly the boundary the seam is about: what
/// *this* package pulls in from outside itself.
Set<String> _externalImportsOf(String entryPoint) {
  // Deliberately stops at the URI: `show` / `hide` clauses and the trailing
  // `as` alias are irrelevant here, and a stricter pattern that silently
  // matched nothing would make this test pass for the wrong reason.
  final directive = RegExp(r'''^\s*(?:import|export)\s+['"]([^'"]+)['"]''');

  final external = <String>{};
  final visited = <String>{};
  final queue = <String>[p.normalize(entryPoint)];

  while (queue.isNotEmpty) {
    final file = queue.removeLast();
    if (!visited.add(file)) continue;
    final source = File(file).readAsStringSync();
    for (final line in const LineSplitter().convert(source)) {
      final match = directive.firstMatch(line);
      if (match == null) continue;
      final uri = match.group(1)!;
      if (uri.startsWith('dart:') || uri.startsWith('package:')) {
        external.add(uri);
      } else {
        queue.add(p.normalize(p.join(p.dirname(file), uri)));
      }
    }
  }
  return external;
}

/// The package name of a `package:foo/bar.dart` URI.
String _packageOf(String uri) => uri.substring('package:'.length).split('/')[0];

void main() {
  // Resolved from the package root so the test does not depend on the
  // directory `dart test` happened to be invoked from.
  final lib = p.join(Directory.current.path, 'lib');

  group('woneprp5 entry-point dependency seams', () {
    test(
        'WONEPRP5-34: the default entry point links neither kdbx nor an HTTP '
        'stack — S26, core stays network-free [0727]', () {
      final imports = _externalImportsOf(p.join(lib, 'tom_webwork_core.dart'));
      final packages =
          imports.where((u) => u.startsWith('package:')).map(_packageOf).toSet();

      expect(packages, isNot(contains('kdbx')),
          reason: 'the KDBX serializer belongs behind tom_webwork_kdbx.dart');
      expect(packages, isNot(contains('tom_github_api')),
          reason: 'the GitHub backend belongs behind tom_webwork_github.dart');
      expect(packages, isNot(contains('http')),
          reason: 'S26: core stays network-free');

      // `dart:io` is deliberately *not* asserted against. S26 says
      // network-free, not I/O-free, and the D3 §2 local-filesystem backend is
      // a wave-1 core deliverable that necessarily reads and writes files. A
      // ban here would be a stricter rule than the spec states, which would
      // make the next legitimate local backend look like a violation.
    });

    test(
        'WONEPRP5-35: each seam entry point really does reach the dependency '
        'it exists to isolate [0727]', () {
      // The mirror image of -34. Without it, deleting the backend outright
      // would satisfy -34 perfectly.
      final kdbx = _externalImportsOf(p.join(lib, 'tom_webwork_kdbx.dart'))
          .where((u) => u.startsWith('package:'))
          .map(_packageOf)
          .toSet();
      expect(kdbx, contains('kdbx'));

      final github = _externalImportsOf(p.join(lib, 'tom_webwork_github.dart'))
          .where((u) => u.startsWith('package:'))
          .map(_packageOf)
          .toSet();
      expect(github, contains('tom_github_api'));
    });

    test(
        'WONEPRP5-36: the collaboration layer is kdbx-free file by file, not '
        'merely as a whole [0803]', () {
      // -34 checks the barrel, which only proves that *nothing exported today*
      // reaches `kdbx`. It says nothing about a file that is kdbx-free by
      // accident because no one has exported it yet.
      //
      // `lib/src/collaboration/` is the one place the distinction bites. D11
      // §4.1 discovery names and reports the **encrypted** sidecar, so the
      // obvious way to write it is to reach for `KdbxFile` — and the whole
      // point of keeping discovery on this side of S26 is that a plaintext-only
      // build can say "this folder's annotations are encrypted" instead of
      // being unable to name the situation. The moment one file here imports
      // `kdbx`, that capability is gone and nothing else notices.
      final directory = Directory(p.join(lib, 'src', 'collaboration'));
      final sources = directory
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'))
          .toList();
      expect(sources, isNotEmpty,
          reason: 'a moved or renamed folder must fail here, not pass '
              'vacuously');

      for (final source in sources) {
        final packages = _externalImportsOf(source.path)
            .where((u) => u.startsWith('package:'))
            .map(_packageOf)
            .toSet();
        expect(packages, isNot(contains('kdbx')),
            reason: '${p.basename(source.path)} reaches package:kdbx — the '
                'encrypted store belongs in lib/src/kdbx/, behind '
                'tom_webwork_kdbx.dart');
      }
    });
  });
}
