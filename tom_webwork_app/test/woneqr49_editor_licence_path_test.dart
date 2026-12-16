/// woneqr49 item 2 — D33 §3.6: every package on the script editor's path
/// carries a licence grant, and a permissive one.
///
/// "No `tom_webwork_*` package may depend on a package that carries no
/// licence grant." D33 records the editor's path as resolved — every Tom Forge
/// package BSD-3-Clause, and no webview: the Mermaid view and its webview fork
/// are in `tom_mermaid_view` (a Tom UI module, `tom_ai/modules`), which the
/// editor does not reach — and this is
/// what keeps
/// that sentence true: it reads the `LICENSE` file of every package reached
/// from `tom_dart_analysis` (the editor's analysis, which reaches
/// `tom_dart_editor`), transitively, and fails on one that is missing or
/// that does not grant permissive terms.
///
/// The audit is `tom_test_support`'s (`licence_audit.dart`), run here
/// over the packages this application resolves; Webforge runs it over its
/// own.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:tom_test_support/licence_audit.dart';
import 'package:tom_test_support/roots.dart';

void main() {
  group('WONEQR49-2 — D33 §3.6 the editor path is licensed', () {
    test('WONEQR49-2-A: every package on the script editor\'s transitive path '
        'carries a permissive LICENSE', () {
      final packages = tomResolvedPackages('tom_webwork_app');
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
        ]),
      );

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
        reason:
            'The script editor brings no webview: the Mermaid view and '
            'the webview fork are in the module tom_mermaid_view.',
      );
    });

    test('WONEQR49-2-B: a package with no LICENSE, and one under a copyleft '
        'licence, each fail by name', () {
      // The audit is the thing under test, so it is handed a path built here,
      // in the workspace's scratch folder, for the life of the test.
      final scratch = tomWorkspaceZtmp().createTempSync('woneqr49_licence_');
      addTearDown(() => scratch.deleteSync(recursive: true));
      Directory make(String name, String? licence) {
        final dir = Directory(p.join(scratch.path, name))..createSync();
        if (licence != null) {
          File(p.join(dir.path, 'LICENSE')).writeAsStringSync(licence);
        }
        return dir;
      }

      final path = <TomLinkedPackage>[
        (
          name: 'granted',
          root: make(
            'granted',
            'Permission is hereby granted, free of charge, to any person',
          ),
          sdk: false,
        ),
        (name: 'bare', root: make('bare', null), sdk: false),
        (
          name: 'copyleft',
          root: make(
            'copyleft',
            'GNU GENERAL PUBLIC LICENSE\nVersion 3, 29 June 2007'
                '\nGNU General Public License',
          ),
          sdk: false,
        ),
        (
          name: 'weak_copyleft',
          root: make('weak_copyleft', 'Mozilla Public License Version 2.0'),
          sdk: false,
        ),
      ];
      final audit = tomAuditLicences(path, admitted: TomLicence.permissive);
      expect(audit.granted, {'granted': TomLicence.mit});
      expect(audit.problems, hasLength(3));
      expect(audit.problems[0], contains('bare'));
      expect(audit.problems[0], contains('carries no LICENSE'));
      expect(audit.problems[1], contains('copyleft'));
      expect(audit.problems[2], contains('weak_copyleft'));
    });
  });
}
