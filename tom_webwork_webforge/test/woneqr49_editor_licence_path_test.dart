/// woneqr49 item 2, for Webforge — D33 §3.6: every package on the script
/// editor's path, as Webforge resolves it, carries a licence grant, and a
/// permissive one.
///
/// "No `tom_webwork_*` package may depend on a package that carries no
/// licence grant." D33 records the editor's path as resolved — every Tom Forge
/// package BSD-3-Clause, the webview fork Apache-2.0 — and this is what keeps
/// that sentence true: it reads the `LICENSE` file of every package reached
/// from `tom_dart_editor`, transitively, and fails on one that is missing or
/// that does not grant the permissive terms a GPL/AGPL product can take in.
///
/// The audit is `tom_webwork_testkit`'s (`editor_licence_path.dart`), run here
/// over the packages Webforge resolves; the standalone application runs it
/// over its own, with the audit's own failure cases.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_testkit/editor_licence_path.dart';

void main() {
  group('WONEQR49-2 — D33 §3.6 the editor path is licensed', () {
    test(
        'WONEQR49-2a: every package on the script editor\'s transitive path '
        'carries a permissive LICENSE', () {
      final packages = resolvedPackages('tom_webwork_webforge');
      final path = transitivePath('tom_dart_editor', packages);
      final names = path.map((e) => e.name).toSet();

      // Anti-vacuity: the four packages D33 names are on the path walked.
      expect(
          names,
          containsAll([
            'tom_dart_editor',
            'tom_editors_shared',
            'tom_forge_core',
            'flutter_inappwebview',
          ]));

      final audit = auditLicences(path);
      expect(audit.problems, isEmpty, reason: audit.problems.join('\n'));
      expect(audit.granted.keys.toSet(), names);

      // What D33 §3.6 records, held to the files.
      for (final forge in [
        'tom_dart_editor',
        'tom_editors_shared',
        'tom_forge_core',
      ]) {
        expect(audit.granted[forge], PermissiveLicence.bsd3, reason: forge);
      }
      expect(audit.granted['flutter_inappwebview'], PermissiveLicence.apache2);
      for (final platform
          in names.where((n) => n.startsWith('flutter_inappwebview_'))) {
        expect(audit.granted[platform], PermissiveLicence.apache2,
            reason: platform);
      }
    });

  });
}
