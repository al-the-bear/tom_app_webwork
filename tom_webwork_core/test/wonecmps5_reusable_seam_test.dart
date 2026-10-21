/// wonecmps5 — the REUSABLE seam: a package under `reusable/` names no Webwork
/// package and no copyleft dependency, imports nothing outside itself, carries
/// a BSD 3-Clause licence, and its default entry point links on every
/// platform.
///
/// Against the real tree, where it holds, and against synthetic trees built to
/// cross it, including the anti-vacuity branch.
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_build_base/seams.dart';

import '../tool/package_seams.dart';

void main() {
  final webworkRoot = resolveWebworkRoot(Directory.current.path);
  final workspaceRoot = resolveWorkspaceRoot(webworkRoot);
  final scratch = Directory(p.join(workspaceRoot, 'ztmp', 'wonecmps5'));
  var counter = 0;

  String fixture(Map<String, String> files) {
    final root = p.join(scratch.path, 'seam${counter++}');
    final dir = Directory(root);
    if (dir.existsSync()) dir.deleteSync(recursive: true);
    for (final entry in files.entries) {
      final file = File(p.join(root, entry.key));
      file.parent.createSync(recursive: true);
      file.writeAsStringSync(entry.value);
    }
    addTearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });
    return root;
  }

  const pkg = 'reusable/tom_widget_kit';
  Map<String, String> clean([Map<String, String> extra = const {}]) => {
    '$pkg/pubspec.yaml':
        'name: tom_widget_kit\ndependencies:\n  flutter:\n    sdk: flutter\n',
    '$pkg/LICENSE': 'BSD 3-Clause License\n\nCopyright ...\n',
    '$pkg/lib/tom_widget_kit.dart': "export 'src/a/a.dart';\n",
    '$pkg/lib/src/a/a.dart': "import 'package:flutter/widgets.dart';\n"
        'Widget a() => const SizedBox();\n',
    '$pkg/lib/desktop.dart': "import 'dart:io';\nbool d() => Platform.isMacOS;\n",
    ...extra,
  };

  test('WONECMPS5-R1: the real tree holds', () {
    expect(auditReusablePackages(webworkRoot), isEmpty);
  });

  test('WONECMPS5-R2: negative control — a clean package, with dart:io behind '
      'a platform entry point of its own, passes', () {
    expect(auditReusablePackages(fixture(clean())), isEmpty);
  });

  test('WONECMPS5-R3: a Webwork dependency, a copyleft import, an import '
      'outside the package, a missing licence and an io default entry point '
      'each fire', () {
    final files = clean({
      '$pkg/pubspec.yaml': 'name: tom_widget_kit\ndependencies:\n'
          '  tom_webwork_core:\n    path: ../../tom_webwork_core\n',
      '$pkg/lib/src/a/b.dart': "import 'package:kdbx/kdbx.dart';\n",
      '$pkg/test/c_test.dart': "import '../../../tom_webwork_ui/x.dart';\n",
      '$pkg/lib/tom_widget_kit.dart':
          "export 'src/a/a.dart';\nexport 'desktop.dart';\n",
    })..remove('$pkg/LICENSE');
    final messages = auditReusablePackages(
      fixture(files),
    ).map((v) => v.message).join('\n');
    expect(messages, contains('depends on tom_webwork_core'));
    expect(messages, contains('imports package:kdbx/kdbx.dart'));
    expect(messages, contains('outside the package'));
    expect(messages, contains('no BSD 3-Clause LICENSE'));
    expect(messages, contains('reaches dart:io'));
  });

  test('WONECMPS5-R4: no package under reusable/ is a check that proved '
      'nothing', () {
    final root = fixture({'tom_webwork_x/pubspec.yaml': 'name: x\n'});
    expect(
      auditReusablePackages(root).single.message,
      contains('proved nothing'),
    );
  });
}
