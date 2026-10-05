/// woneprpd78 — a root's store factory reads no settings.
///
/// The factory used to take a settings callback for the D11 §4.2 form. It is
/// handed the form now, by the controller. This holds that the callback does
/// not come back: a factory with a settings source of its own is a second
/// reader of the `collaboration` group.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:tom_webwork_testkit/workspace_roots.dart';

void main() {
  final repo = findWebworkRepoRoot();

  for (final root in const ['tom_webwork_desktop', 'tom_webwork_web']) {
    test(
        'WONEPRPD78-A: the factory of $root names no settings object and '
        'asks no group for a form [0930]', () {
      final file =
          File(p.join(repo.path, root, 'lib', 'src', 'annotation_stores.dart'));
      expect(file.existsSync(), isTrue);
      // Comments may say what the factory does not do.
      final code = file
          .readAsLinesSync()
          .where((line) => !line.trimLeft().startsWith('//'))
          .join('\n');

      for (final reader in const [
        'WebworkAppSettings',
        'WebworkCollaborationSettings',
        '.formFor(',
        '.backendFor(',
      ]) {
        expect(code, isNot(contains(reader)), reason: '$root reads $reader');
      }
      expect(code, contains('(scope, backend, form)'),
          reason: 'the factory is the one that is handed the form');
    });
  }
}
