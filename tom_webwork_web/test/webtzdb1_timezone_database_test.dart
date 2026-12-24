/// webtzdb1 — the time-zone database the browser fetches at startup.
///
/// In a browser Tom Core's `tomSetupTimezones` (which every root awaits in
/// `webworkSetReaderTimeZone`, before its first widget) fetches
/// `packages/timezone/data/<tzDataDefaultFilename>` relative to the page;
/// until it has arrived no zone can be read. `timezone` is a pure-Dart
/// package and declares no Flutter assets, so `flutter build web` would not
/// copy it: the root ships it in `web/packages/timezone/data/`, which the
/// build copies to the page's root.
///
/// **How it stays current:** this test holds the shipped file byte for byte
/// equal to the one of the `timezone` version the lock resolves, under the
/// file name that version fetches. After a `timezone` upgrade it fails and
/// names the copy command; `test/web_build_test.dart` checks the built page
/// carries it, and `test/browser/webtzdb1_reader_zone_test.dart` that startup
/// sets the reader's zone in Chrome.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/timezone.dart' show tzDataDefaultFilename;

/// Where the package configuration resolves [package] (its root folder).
String _packageRoot(String package) {
  final config =
      jsonDecode(File('.dart_tool/package_config.json').readAsStringSync())
          as Map<String, dynamic>;
  final entry = (config['packages'] as List)
      .cast<Map<String, dynamic>>()
      .firstWhere((e) => e['name'] == package);
  final root = Uri.parse(entry['rootUri'] as String);
  // A relative root is relative to the configuration file's folder.
  return root.isAbsolute
      ? root.toFilePath()
      : Directory('.dart_tool').uri.resolveUri(root).toFilePath();
}

void main() {
  final shipped = File('web/packages/timezone/data/$tzDataDefaultFilename');
  final locked = File(
    '${_packageRoot('timezone')}/lib/data/$tzDataDefaultFilename',
  );

  test('WEBTZDB1-1: the root ships the database at the path the browser '
      'fetches it from', () {
    expect(
      shipped.existsSync(),
      isTrue,
      reason:
          '${shipped.path} is missing: the browser fetches '
          'packages/timezone/data/$tzDataDefaultFilename at startup. Copy it: '
          'cp "${locked.path}" "${shipped.path}"',
    );
  });

  test('WEBTZDB1-2: the shipped database is the locked timezone version\'s, '
      'byte for byte', () {
    expect(locked.existsSync(), isTrue, reason: 'no ${locked.path}');
    expect(
      shipped.readAsBytesSync(),
      locked.readAsBytesSync(),
      reason:
          '${shipped.path} differs from the locked timezone version\'s '
          'database (a timezone upgrade). Copy it again: '
          'cp "${locked.path}" "${shipped.path}"',
    );
  });
}
