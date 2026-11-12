/// woneprp5 — the core entry points' dependency seams, enforced.
///
/// `tom_webwork_core` carries dependencies its default entry point must not
/// link: the KDBX layer (`tom_kdbx_store` over `tom_kpasslib` — strategy §2.1
/// constraint 4), `tom_github_api` + an
/// HTTP stack (overarching spec §5, obligation **S26**: *core stays
/// network-free*), and `dart:io` (D3 §5 — a library that imports it does not
/// link under dart2js at all, so the web platform depends on its absence).
/// Each lives behind its own entry point — `tom_webwork_kdbx.dart`,
/// `tom_webwork_github.dart`, `tom_webwork_io.dart`.
///
/// Every one of those seams is one `export` line away from being decorative,
/// and prose in a library doc comment does not stop anyone from adding that
/// line: the GitHub backend *was* re-exported from the default barrel, which
/// linked an HTTP client into every consumer that only ever opens local files.
/// Nothing failed, because nothing was watching. This test watches.
///
/// **What is asserted lives in `tool/package_seams.dart`, not here.** The rule
/// table is shared with the CI check and with the other three package seams
/// (woneprpb16), because the technique had been written three separate times
/// and three copies of a boundary check drift exactly the way the boundaries
/// they check do. This file is one of the two things that consume it: *the
/// real tree obeys the rules*. Its sibling `woneprpb16_package_seams_test.dart`
/// is the other: *the checker notices when a tree does not*.
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_build_base/seams.dart';

import '../tool/package_seams.dart';

void main() {
  // Resolved from the package root so the test does not depend on the
  // directory `dart test` happened to be invoked from.
  final webworkRoot = resolveWebworkRoot(Directory.current.path);
  final lib = p.join(webworkRoot, 'tom_webwork_core', 'lib');

  group('woneprp5 entry-point dependency seams', () {
    test(
        'WONEPRP5-34: no core entry point reaches what its role forbids — S26 '
        '[0727]', () {
      for (final rule in entryPointRules) {
        final entryPoint = p.join(webworkRoot, rule.package, rule.entryPoint);
        expect(File(entryPoint).existsSync(), isTrue,
            reason: '${rule.entryPoint} was renamed or deleted; a rule with '
                'nothing to walk passes for the wrong reason');

        final reachable = reachableNamesOf(entryPoint);
        for (final banned in rule.banned) {
          expect(reachable, isNot(contains(banned)),
              reason: '${rule.package}/${rule.entryPoint} reaches "$banned". '
                  'Move it behind the entry point that exists to isolate it.');
        }
      }
    });

    test(
        'WONEPRP5-35: each seam entry point really does reach the dependency '
        'it exists to isolate [0727]', () {
      // The mirror image of -34, and not decoration: deleting the GitHub
      // backend outright would satisfy every ban perfectly, so a rule that
      // only bans is a rule that passes hardest when the feature is gone.
      for (final rule in entryPointRules.where((r) => r.required.isNotEmpty)) {
        final reachable =
            reachableNamesOf(p.join(webworkRoot, rule.package, rule.entryPoint));
        for (final needed in rule.required) {
          expect(reachable, contains(needed),
              reason: '${rule.package}/${rule.entryPoint} no longer reaches '
                  '"$needed" — the seam it exists to expose is gone, so the '
                  'matching ban in -34 now passes vacuously.');
        }
      }
    });

    test(
        'WONEPRP5-36: the collaboration layer is KDBX-free file by file, not '
        'merely as a whole [0803]', () {
      // -34 checks the barrel, which only proves that *nothing exported today*
      // reaches the KDBX layer. It says nothing about a file that is KDBX-free by
      // accident because no one has exported it yet.
      //
      // `lib/src/collaboration/` is the one place the distinction bites. D11
      // §4.1 discovery names and reports the **encrypted** sidecar, so the
      // obvious way to write it is to reach for `KdbxFile` — and the whole
      // point of keeping discovery on this side of S26 is that a plaintext-only
      // build can say "this folder's annotations are encrypted" instead of
      // being unable to name the situation. The moment one file here imports
      // `tom_kdbx_store`, that capability is gone and nothing else notices.
      final directory = p.join(lib, 'src', 'collaboration');
      expect(Directory(directory).existsSync(), isTrue,
          reason: 'a moved or renamed folder must fail here, not pass '
              'vacuously');

      final importers = packageImportsUnder(directory)['tom_kdbx_store'];
      expect(importers, isNull,
          reason: '${importers?.map(p.basename).toSet().join(', ')} reaches '
              'package:tom_kdbx_store — the encrypted store belongs in '
              'lib/src/kdbx/, '
              'behind tom_webwork_kdbx.dart');
    });
  });
}
