/// Fonts the golden harnesses draw with that no SDK carries.
///
/// The Flutter test engine has no platform font fallback, so a glyph no
/// loaded face holds is drawn as a box. The Flutter SDK ships Roboto and the
/// Material icons; it ships no emoji. [goldenEmojiFontFile] is Google's
/// monochrome Noto Emoji (SIL Open Font License 1.1, `fonts/OFL.txt` beside
/// it), bundled here so every machine draws an emoji the same way: as an
/// outline glyph, not the platform's colour bitmap.
///
/// Test support only: nothing a product links names this package, so the font
/// is never shipped.
library;

import 'dart:convert';
import 'dart:io';

/// The bundled Noto Emoji font file.
///
/// Resolved through the package configuration of the package whose test is
/// running (the nearest `.dart_tool/package_config.json` at or above the
/// working directory), so it works from any package that names
/// `tom_webwork_testkit` as a dev dependency. Not through `Isolate`: the
/// Flutter test runner does not support resolving a package URI.
File goldenEmojiFontFile() => _packageFile('fonts/NotoEmoji.ttf');

const String _package = 'tom_webwork_testkit';

File _packageFile(String path) {
  final config = _packageConfig();
  final packages = (jsonDecode(config.readAsStringSync())
      as Map<String, Object?>)['packages'] as List<Object?>;
  for (final entry in packages.cast<Map<String, Object?>>()) {
    if (entry['name'] != _package) continue;
    // rootUri is relative to the config file's folder, and a folder.
    final root = config.parent.uri.resolve(_asFolder(entry['rootUri']! as String));
    final lib = root.resolve(_asFolder((entry['packageUri'] ?? 'lib/') as String));
    final file = File.fromUri(lib.resolve(path));
    if (!file.existsSync()) {
      throw StateError('${file.path} is missing from $_package');
    }
    return file;
  }
  throw StateError('${config.path} names no $_package; name it as a dev '
      'dependency');
}

String _asFolder(String uri) => uri.endsWith('/') ? uri : '$uri/';

File _packageConfig() {
  var dir = Directory.current.absolute;
  while (true) {
    final config = File('${dir.path}/.dart_tool/package_config.json');
    if (config.existsSync()) return config;
    if (dir.parent.path == dir.path) {
      throw StateError('no .dart_tool/package_config.json at or above '
          '${Directory.current.path}; run `pub get` first');
    }
    dir = dir.parent;
  }
}
