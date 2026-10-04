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
/// **The packages are the ones this application resolves.** They are read from
/// the app's own package configuration, and their
/// dependencies from each package's `pubspec.yaml`, so a path, a fork or a
/// version that changes is followed rather than recorded here. No directory
/// is reached by counting levels up (TEST-ROOT).
///
/// A package of the Flutter SDK (`sdk: flutter`) is judged by the SDK's
/// licence, which is the `flutter` package's: `flutter_web_plugins` ships no
/// `LICENSE` of its own, and `sky_engine`'s is the engine's aggregated
/// third-party notices. The SDK is the precondition of every Flutter
/// application rather than a dependency Webwork chose.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:tom_webwork_testkit/workspace_roots.dart';
import 'package:yaml/yaml.dart';

/// The licence families arc invariant 7 admits on a dependency path: each is
/// one-way compatible into GPL-3.0/AGPL-3.0.
enum PermissiveLicence { bsd3, bsd2, mit, apache2, isc, zlib }

/// What [text] grants, or null when it is not one of the permissive families.
///
/// Recognised by the operative sentences of each licence rather than by a
/// name or an SPDX tag, which a file may carry without carrying the terms.
/// Copyleft wins over a permissive phrase quoted inside it.
PermissiveLicence? classifyLicence(String text) {
  final t = text.replaceAll(RegExp(r'\s+'), ' ');
  if (RegExp(r'GNU (Affero |Lesser )?General Public License').hasMatch(t) ||
      t.contains('Mozilla Public License')) {
    return null;
  }
  if (t.contains('Apache License') && t.contains('Version 2.0')) {
    return PermissiveLicence.apache2;
  }
  if (t.contains('Permission is hereby granted, free of charge')) {
    return PermissiveLicence.mit;
  }
  if (t.contains('Redistribution and use in source and binary forms')) {
    return t.contains('Neither the name')
        ? PermissiveLicence.bsd3
        : PermissiveLicence.bsd2;
  }
  if (t.contains('Permission to use, copy, modify, and/or distribute this '
      'software for any purpose with or without fee')) {
    return PermissiveLicence.isc;
  }
  if (t.contains('This software is provided \'as-is\'') &&
      t.contains('Permission is granted to anyone to use this software')) {
    return PermissiveLicence.zlib;
  }
  return null;
}

/// The licence file of the package at [root], or null when it has none.
File? licenceFileOf(Directory root) {
  for (final name in ['LICENSE', 'LICENSE.md', 'LICENSE.txt', 'COPYING']) {
    final file = File(p.join(root.path, name));
    if (file.existsSync()) return file;
  }
  return null;
}

/// One package on the path: where it resolves, and whether it is the SDK's.
typedef PathPackage = ({String name, Directory root, bool sdk});

/// The resolved package roots of this application's package configuration.
///
/// `flutter test` runs a test without `Isolate.packageConfig`, so the file is
/// found by landmark: the repository root, then this package by its name.
Map<String, Directory> resolvedPackages() {
  final config = File(p.join(findWebworkRepoRoot().path, 'tom_webwork_app',
      '.dart_tool', 'package_config.json'));
  if (!config.existsSync()) {
    throw StateError('${config.path} is missing: run `flutter pub get` in '
        'tom_webwork_app, so the packages it resolves can be read');
  }
  final decoded =
      jsonDecode(config.readAsStringSync()) as Map<String, dynamic>;
  return {
    for (final entry in (decoded['packages'] as List).cast<Map>())
      entry['name'] as String:
          Directory.fromUri(config.uri.resolve(entry['rootUri'] as String)),
  };
}

/// Every package reached from [start] through `dependencies:` (dev
/// dependencies are not linked), in discovery order.
List<PathPackage> transitivePath(
  String start,
  Map<String, Directory> packages,
) {
  final found = <String, PathPackage>{};
  void visit(String name, {required bool sdk}) {
    if (found.containsKey(name)) return;
    final root = packages[name];
    if (root == null) {
      throw StateError('$name is a dependency on the editor\'s path but the '
          'package configuration does not resolve it');
    }
    found[name] = (name: name, root: root, sdk: sdk);
    final pubspec = loadYaml(
            File(p.join(root.path, 'pubspec.yaml')).readAsStringSync())
        as YamlMap;
    final dependencies = pubspec['dependencies'] as YamlMap? ?? YamlMap();
    for (final entry in dependencies.entries) {
      final spec = entry.value;
      visit(entry.key as String, sdk: spec is YamlMap && spec['sdk'] != null);
    }
  }

  visit(start, sdk: false);
  return found.values.toList();
}

/// The licence each package on the path grants; a missing or non-permissive
/// one is a problem, named.
({Map<String, PermissiveLicence> granted, List<String> problems})
    auditLicences(List<PathPackage> path) {
  final granted = <String, PermissiveLicence>{};
  final problems = <String>[];
  final sdkRoot = path.where((e) => e.name == 'flutter').firstOrNull?.root;
  for (final package in path) {
    // The SDK's packages are under the SDK's licence. Their own files are no
    // guide: `flutter_web_plugins` has none, and `sky_engine`'s is the
    // engine's aggregated third-party notices, which every Flutter
    // application carries and no Webwork dependency choice can change.
    final file = package.sdk && sdkRoot != null
        ? licenceFileOf(sdkRoot)
        : licenceFileOf(package.root);
    if (file == null) {
      problems.add('${package.name} (${package.root.path}) carries no '
          'LICENSE: it grants nothing, so it is not redistributable in a '
          'GPL/AGPL product.');
      continue;
    }
    final licence = classifyLicence(file.readAsStringSync());
    if (licence == null) {
      problems.add('${package.name}: ${file.path} is not a permissive licence '
          '(BSD, MIT, Apache-2.0, ISC or zlib).');
      continue;
    }
    granted[package.name] = licence;
  }
  return (granted: granted, problems: problems);
}

void main() {
  group('WONEQR49-2 — D33 §3.6 the editor path is licensed', () {
    test(
        'WONEQR49-2a: every package on the script editor\'s transitive path '
        'carries a permissive LICENSE', () {
      final packages = resolvedPackages();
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
      final scratch = workspaceZtmp().createTempSync('woneqr49_licence_');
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
