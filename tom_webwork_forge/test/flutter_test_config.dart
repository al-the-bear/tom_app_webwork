// `flutter test` runs `testExecutable` before every suite of this package:
// it registers Forge's desktop components — the terminal, the code editors
// (Markdown, Dart, YAML), the keychain — for every shell the suites make, as
// an application does at start. Without it a shell has only the shell core's
// (no terminals, files opened as plain text).
//
// It also installs Forge's texts before each test, as the workspace guideline
// i18n.md asks: a Forge component reads its labels from the text resources,
// and without them it shows text ids (the menu bar then no longer fits the
// window). They are tom_forge_ui's assembled texts (buildkit :tom-resources),
// read from that package, with the shell's and the views' also at the root
// scope, as tom_forge_ui's own suite installs them.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_forge_ui/tom_forge_ui.dart'
    show forgeInstallTexts, useForgeDesktopComponents;

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  useForgeDesktopComponents();
  final assembled =
      jsonDecode(
            File.fromUri(
              _packageRoot('tom_forge_ui')
                  .resolve('assets/resources/tom_forge_ui_en.json'),
            ).readAsStringSync(),
          )
          as Map<String, dynamic>;
  final atRoot =
      const [
            'search',
            'outline',
            'revisions',
            'quickOpen',
            'commandPalette',
            'shell',
          ]
          .map((scope) => assembled[scope] as Map<String, dynamic>)
          .fold(<String, dynamic>{}, _merged);
  setUp(() => forgeInstallTexts(_merged(atRoot, assembled)));
  await testMain();
}

/// The root folder of [package], as this package resolved it
/// (`.dart_tool/package_config.json`; `flutter test` runs in the package
/// folder, and `Isolate.resolvePackageUri` is not available there).
Uri _packageRoot(String package) {
  final configFile = File('.dart_tool/package_config.json');
  final config = jsonDecode(configFile.readAsStringSync()) as Map;
  final entry = (config['packages'] as List).cast<Map>().firstWhere(
    (p) => p['name'] == package,
  );
  final root = configFile.absolute.uri.resolve(entry['rootUri'] as String);
  return root.path.endsWith('/') ? root : Uri.parse('$root/');
}

/// [b] laid over [a], section by section.
Map<String, dynamic> _merged(Map<String, dynamic> a, Map<String, dynamic> b) =>
    {
      ...a,
      for (final MapEntry(:key, :value) in b.entries)
        key: value is Map<String, dynamic> && a[key] is Map<String, dynamic>
            ? _merged(a[key] as Map<String, dynamic>, value)
            : value,
    };
