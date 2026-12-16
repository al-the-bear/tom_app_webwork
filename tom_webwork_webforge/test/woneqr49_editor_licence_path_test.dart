/// woneqr49 item 2, for Webforge — D33 §3.6: every package on the script
/// editor's path, as Webforge resolves it, carries a licence grant, and a
/// permissive one.
///
/// "No `tom_webwork_*` package may depend on a package that carries no
/// licence grant." D33 records the editor's path as resolved — every Tom Forge
/// package BSD-3-Clause, and no webview: the Mermaid view and its webview fork
/// are in `tom_mermaid_view` (a Tom UI module, `tom_ai/modules`), which the
/// editor does not reach — and this is
/// what keeps that sentence true: it reads the `LICENSE` file of every package reached
/// from `tom_dart_analysis` (the editor's analysis, which reaches
/// `tom_dart_editor`), transitively, and fails on one that is missing or
/// that does not grant permissive terms.
///
/// The audit is `tom_test_support`'s (`licence_audit.dart`), run here
/// over the packages Webforge resolves; the standalone application runs it
/// over its own, with the audit's own failure cases.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_test_support/licence_audit.dart';

void main() {
  group('WONEQR49-2 — D33 §3.6 the editor path is licensed', () {
    test(
        'WONEQR49-2-A: every package on the script editor\'s transitive path '
        'carries a permissive LICENSE', () {
      final packages = tomResolvedPackages('tom_webwork_webforge');
      final path = tomLinkedPackages('tom_dart_analysis', packages);
      final names = path.map((e) => e.name).toSet();

      // Anti-vacuity: the Tom packages D33 names are on the path walked.
      expect(
          names,
          containsAll([
            'tom_dart_analysis',
            'tom_dart_editor',
            'tom_editors_shared',
            'tom_forge_core',
            'tom_undo',
          ]));

      final audit = tomAuditLicences(path, admitted: TomLicence.permissive);
      expect(audit.problems, isEmpty, reason: audit.problems.join('\n'));
      expect(audit.granted.keys.toSet(), names);

      // What D33 §3.6 records, held to the files.
      for (final forge in [
        'tom_dart_analysis',
        'tom_dart_editor',
        'tom_editors_shared',
        'tom_forge_core',
      ]) {
        expect(audit.granted[forge], TomLicence.bsd3, reason: forge);
      }
      expect(
        names.where((n) => n.startsWith('flutter_inappwebview')),
        isEmpty,
        reason: 'The script editor brings no webview: the Mermaid view and '
            'the webview fork are in the module tom_mermaid_view.',
      );
    });

  });
}
