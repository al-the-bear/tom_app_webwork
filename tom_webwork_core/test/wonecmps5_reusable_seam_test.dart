/// wonecmps5 — the REUSABLE seam: a package in `tom_modules` (the shared
/// models and the Tom UI modules) or in `tom_modules_media` (the media
/// packages) names no Webwork package and no copyleft
/// dependency, imports nothing outside itself, carries a BSD 3-Clause licence,
/// and its default entry point links on every platform.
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

  /// A synthetic workspace of [files]; answers its `app_webwork` root, which
  /// is what the audit takes.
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
    return p.join(root, 'app_webwork');
  }

  const pkg = 'tom_ai/modules/tom_widget_kit';
  const media = 'tom_ai/modules_media/tom_media_kit';
  Map<String, String> clean([Map<String, String> extra = const {}]) => {
    '$pkg/pubspec.yaml':
        'name: tom_widget_kit\ndependencies:\n  flutter:\n    sdk: flutter\n',
    '$pkg/LICENSE': 'BSD 3-Clause License\n\nCopyright ...\n',
    '$pkg/lib/tom_widget_kit.dart': "export 'src/a/a.dart';\n",
    '$pkg/lib/src/a/a.dart':
        "import 'package:flutter/widgets.dart';\n"
        'Widget a() => const SizedBox();\n',
    '$pkg/lib/desktop.dart':
        "import 'dart:io';\nbool d() => Platform.isMacOS;\n",
    // The second tree, `tom_modules_media`: one plain-Dart package.
    '$media/pubspec.yaml': 'name: tom_media_kit\n',
    '$media/LICENSE': 'BSD 3-Clause License\n\nCopyright ...\n',
    '$media/lib/tom_media_kit.dart': 'int m() => 1;\n',
    // A Webwork package that uses the module: the platform checks apply.
    'app_webwork/tom_webwork_x/pubspec.yaml':
        'name: tom_webwork_x\ndependencies:\n  tom_widget_kit:\n'
        '    path: ../../tom_ai/modules/tom_widget_kit\n',
    ...extra,
  };

  test('WONECMPS5-R1: the real tree holds', () {
    expect(auditReusablePackages(webworkRoot), isEmpty);
  });

  test('WONECMPS5-R2: negative control — a clean package, with dart:io behind '
      'a platform entry point of its own, passes', () {
    expect(
      auditReusablePackages(fixture(clean()), ioEntryExemptions: const {}),
      isEmpty,
    );
  });

  test('WONECMPS5-R3: a Webwork dependency, a copyleft import, an import '
      'outside the package, a missing licence and an io default entry point '
      'each fire', () {
    final files = clean({
      '$pkg/pubspec.yaml':
          'name: tom_widget_kit\ndependencies:\n'
          '  tom_webwork_core:\n    path: ../../../app_webwork/tom_webwork_core\n',
      '$pkg/lib/src/a/b.dart': "import 'package:kdbx/kdbx.dart';\n",
      '$pkg/test/c_test.dart':
          "import '../../../../app_webwork/tom_webwork_ui/x.dart';\n",
      '$pkg/lib/tom_widget_kit.dart':
          "export 'src/a/a.dart';\nexport 'desktop.dart';\n",
    })..remove('$pkg/LICENSE');
    final messages = auditReusablePackages(
      fixture(files),
      ioEntryExemptions: const {},
    ).map((v) => v.message).join('\n');
    expect(messages, contains('depends on tom_webwork_core'));
    expect(messages, contains('imports package:kdbx/kdbx.dart'));
    expect(messages, contains('outside the package'));
    expect(messages, contains('no BSD 3-Clause LICENSE'));
    expect(messages, contains('reaches dart:io'));
  });

  test('WONECMPS5-R4: no package in a module folder is a check that proved '
      'nothing, said per folder', () {
    final root = fixture({
      'app_webwork/tom_webwork_x/pubspec.yaml': 'name: x\n',
    });
    final messages = auditReusablePackages(
      root,
      ioEntryExemptions: const {},
    ).map((v) => v.message).toList();
    expect(messages, hasLength(2));
    expect(messages[0], contains('no package under tom_ai/modules/'));
    expect(messages[1], contains('no package under tom_ai/modules_media/'));
    expect(messages, everyElement(contains('proved nothing')));

    final onlyFirst = clean()
      ..removeWhere((path, _) => path.startsWith('$media/'));
    expect(
      auditReusablePackages(
        fixture(onlyFirst),
        ioEntryExemptions: const {},
      ).single.message,
      contains('no package under tom_ai/modules_media/'),
    );
  });

  test('WONECMPS5-R7: the media modules are held to the same rule: a Webwork '
      'dependency, a copyleft import, a missing licence and, for a module '
      'Webwork uses, an io default entry point each fire under their own '
      'folder', () {
    final files = clean({
      '$media/pubspec.yaml':
          'name: tom_media_kit\ndependencies:\n'
          '  tom_webwork_core:\n    path: ../../../app_webwork/tom_webwork_core\n',
      '$media/lib/tom_media_kit.dart':
          "import 'dart:io';\nimport 'package:kdbx/kdbx.dart';\n",
      'app_webwork/tom_webwork_x/pubspec.yaml':
          'name: tom_webwork_x\ndependencies:\n  tom_media_kit:\n'
          '    path: ../../tom_ai/modules_media/tom_media_kit\n',
    })..remove('$media/LICENSE');
    final messages = auditReusablePackages(
      fixture(files),
      ioEntryExemptions: const {},
    ).map((v) => v.message).join('\n');
    expect(
      messages,
      contains(
        'tom_ai/modules_media/tom_media_kit/pubspec.yaml depends on '
        'tom_webwork_core',
      ),
    );
    expect(
      messages,
      contains(
        'tom_ai/modules_media/tom_media_kit/lib/tom_media_kit.dart imports '
        'package:kdbx/kdbx.dart',
      ),
    );
    expect(
      messages,
      contains('tom_ai/modules_media/tom_media_kit carries no BSD 3-Clause'),
    );
    expect(
      messages,
      contains(
        'tom_ai/modules_media/tom_media_kit/lib/tom_media_kit.dart reaches '
        'dart:io',
      ),
    );
    expect(messages, isNot(contains('tom_ai/modules/tom_widget_kit')));
  });

  test('WONECMPS5-R8: the real media modules are among the packages the '
      'audit reads', () {
    expect(reusableTrees, ['tom_ai/modules', 'tom_ai/modules_media']);
    final names = {
      for (final pubspec in packagesIn(
        p.join(workspaceRoot, 'tom_ai', 'modules_media'),
      ))
        pubspec.name,
    };
    expect(
      names,
      containsAll([
        'tom_media_model',
        'tom_media_capture',
        'tom_media_extract',
        'tom_media_transcribe',
        'tom_media_analysis',
      ]),
    );
  });

  test('WONECMPS5-R5: an exempt default entry point may reach dart:io, and an '
      'exemption naming no package is stale', () {
    final io = clean({
      '$pkg/lib/tom_widget_kit.dart': "import 'dart:io';\nbool d() => true;\n",
    });
    expect(
      auditReusablePackages(
        fixture(io),
        ioEntryExemptions: const {'tom_widget_kit': 'test support'},
      ),
      isEmpty,
    );
    final stale = auditReusablePackages(
      fixture(clean()),
      ioEntryExemptions: const {'tom_gone': 'test support'},
    ).map((v) => v.message).join('\n');
    expect(stale, contains('name tom_gone'));
  });

  test('WONECMPS5-R6: a module no Webwork package uses is not held to the '
      'platform checks; its licence and imports still are', () {
    final unused = clean({
      'app_webwork/tom_webwork_x/pubspec.yaml': 'name: tom_webwork_x\n',
      '$pkg/lib/tom_widget_kit.dart': "import 'dart:io';\nbool d() => true;\n",
    });
    expect(
      auditReusablePackages(fixture(unused), ioEntryExemptions: const {}),
      isEmpty,
    );
    final noEntry = clean({
      'app_webwork/tom_webwork_x/pubspec.yaml': 'name: tom_webwork_x\n',
      '$pkg/lib/src/a/b.dart': "import 'package:kdbx/kdbx.dart';\n",
    })..remove('$pkg/lib/tom_widget_kit.dart');
    final messages = auditReusablePackages(
      fixture(noEntry),
      ioEntryExemptions: const {},
    ).map((v) => v.message).join('\n');
    expect(messages, contains('imports package:kdbx/kdbx.dart'));
    expect(messages, isNot(contains('no default entry point')));
  });
}
