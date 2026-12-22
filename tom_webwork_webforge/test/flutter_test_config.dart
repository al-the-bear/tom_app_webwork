// `flutter test` runs `testExecutable` before every suite of this package:
// it registers Forge's desktop components — the terminal, the code editors
// (Markdown, Dart, YAML), the keychain — for every shell the suites make, as
// an application does at start. Without it a shell has only the shell core's
// (no terminals, files opened as plain text).
//
// It also installs the application's texts before each test: Webforge's own
// assembled file (assets/resources/tom_webwork_webforge_en.json, written by
// buildkit :tom-resources from the mounts in buildkit.yaml) — Forge's shell,
// suite and modules as Tom Forge mounts them, and the Webwork modules and
// packages under the scopes Webwork constructs them in — so a component
// reads its labels from the text resources and shows words, not ids, as the
// workspace guideline i18n.md asks. Every package's texts are also laid at
// the root scope for a suite that constructs a module itself.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_forge_ui/tom_forge_ui.dart'
    show forgeInstallTexts, useForgeDesktopComponents;

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  useForgeDesktopComponents();
  final texts =
      jsonDecode(
            File(
              'assets/resources/tom_webwork_webforge_en.json',
            ).readAsStringSync(),
          )
          as Map<String, dynamic>;
  final atRoot = texts.values.whereType<Map<String, dynamic>>().fold(
    <String, dynamic>{},
    _merged,
  );
  setUp(() => forgeInstallTexts(_merged(atRoot, texts)));
  await testMain();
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
