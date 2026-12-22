// `flutter test` runs `testExecutable` before every suite of this package:
// it registers Forge's desktop components — the terminal, the code editors
// (Markdown, Dart, YAML), the keychain — for every shell the suites make, as
// an application does at start. Without it a shell has only the shell core's
// (no terminals, files opened as plain text).
//
// It also installs Forge's texts before each test, and the board's and
// the checklist's, the calendar's, the editor's and the grid's (tom_board_ui,
// tom_todo_ui, tom_calendar_ui, tom_rich_text_editor, tom_sheet_ui, tom_storage_ui, with the
// Webwork bindings' own) under their package names,
// where Webwork constructs them, as the workspace guideline
// i18n.md asks: a Forge component reads its labels from the text resources,
// and without them it shows text ids. They are the tom_forge application's
// assembled texts (buildkit :tom-resources), read as a file from the
// tom_forge repository beside app_webwork (Webforge depends on the suite
// library, not on the application), with every package's texts also at the
// root scope for a suite that constructs a module itself, as tom_forge_app's
// own suite installs them. Webforge's own assembled file takes over when it
// mounts Forge's packages (webwork 05d_woneb5).

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_test_support/roots.dart' show tomFindWorkspaceRoot;
import 'package:tom_forge_ui/tom_forge_ui.dart'
    show forgeInstallTexts, useForgeDesktopComponents;

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  useForgeDesktopComponents();
  // The workspace root by its landmark (buildkit_master.yaml), so the path
  // holds at any depth.
  final workspace =
      tomFindWorkspaceRoot() ??
      (throw StateError('no workspace root (buildkit_master.yaml) above'));
  final texts =
      jsonDecode(
            File(
              '${workspace.path}/tom_forge/tom_forge_app/assets/resources/'
              'tom_forge_app_en.json',
            ).readAsStringSync(),
          )
          as Map<String, dynamic>;
  final atRoot = texts.values.whereType<Map<String, dynamic>>().fold(
    <String, dynamic>{},
    _merged,
  );
  setUp(
    () => forgeInstallTexts(
      _merged(
        _merged(atRoot, texts),
        _merged(
          _moduleTexts('tom_board_ui'),
          _merged(
            _merged(
              _moduleTexts('tom_todo_ui'),
              _moduleTexts('tom_calendar_ui'),
            ),
            _merged(
              _merged(
                _moduleTexts('tom_rich_text_editor'),
                _moduleTexts('tom_webwork_documents'),
              ),
              _merged(
                _moduleTexts('tom_sheet_ui'),
                _merged(
                  _merged(
                    _moduleTexts('tom_webwork_spreadsheets'),
                    _moduleTexts('tom_storage_ui'),
                  ),
                  _webworkTexts,
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await testMain();
}

/// The pure-Dart Webwork packages' texts, each under its package name at the
/// root, where every root mounts them: the references a history label, a
/// notice or a marker carries resolve there.
Map<String, dynamic> get _webworkTexts => const [
  'tom_webwork_core',
  'tom_webwork_export',
  'tom_webwork_structure',
  'tom_webwork_scripts',
].map(_moduleTexts).fold(<String, dynamic>{}, _merged);

/// A module's texts (tom_board_ui, tom_todo_ui, …), under the scope Webwork
/// constructs its components in, its package name.
Map<String, dynamic> _moduleTexts(String module) =>
    jsonDecode(
          File.fromUri(
            _packageRoot(module).resolve('lib/resources/${module}_en.json'),
          ).readAsStringSync(),
        )
        as Map<String, dynamic>;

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
