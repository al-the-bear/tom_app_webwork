/// woneqr49 item 2 — D33 §3.6: every package on the script editor's path
/// carries a licence grant, and a permissive one.
///
/// "No `tom_webwork_*` package may depend on a package that carries no
/// licence grant." D33 records the editor's path as resolved — every Tom Forge
/// package BSD-3-Clause, the webview fork Apache-2.0 — and this is what keeps
/// that sentence true: it reads the `LICENSE` file of every package reached
/// from `tom_dart_editor`, transitively, and fails on one that is missing or
/// that does not grant the permissive terms a GPL/AGPL product can take in.
///
/// The audit is `tom_webwork_testkit`'s (`editor_licence_path.dart`), run here
/// over the packages this application resolves; Webforge runs it over its
/// own.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:tom_test_support/roots.dart';
import 'package:tom_webwork_testkit/editor_licence_path.dart';

void main() {
  group('WONEQR49-2 — D33 §3.6 the editor path is licensed', () {
    test(
        'WONEQR49-2a: every package on the script editor\'s transitive path '
        'carries a permissive LICENSE', () {
      final packages = resolvedPackages('tom_webwork_app');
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

    test(
        'WONEQR49-2b: a package with no LICENSE, and one under a copyleft '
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

      final path = <PathPackage>[
        (
          name: 'granted',
          root: make('granted',
              'Permission is hereby granted, free of charge, to any person'),
          sdk: false,
        ),
        (name: 'bare', root: make('bare', null), sdk: false),
        (
          name: 'copyleft',
          root: make(
              'copyleft', 'GNU GENERAL PUBLIC LICENSE\nVersion 3, 29 June 2007'
                  '\nGNU General Public License'),
          sdk: false,
        ),
        (
          name: 'weak_copyleft',
          root: make('weak_copyleft', 'Mozilla Public License Version 2.0'),
          sdk: false,
        ),
      ];
      final audit = auditLicences(path);
      expect(audit.granted, {'granted': PermissiveLicence.mit});
      expect(audit.problems, hasLength(3));
      expect(audit.problems[0], contains('bare'));
      expect(audit.problems[0], contains('carries no LICENSE'));
      expect(audit.problems[1], contains('copyleft'));
      expect(audit.problems[2], contains('weak_copyleft'));
    });
  });
}
