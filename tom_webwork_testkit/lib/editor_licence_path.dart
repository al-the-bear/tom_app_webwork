/// D33 §3.6's licence audit of the script editor's dependency path, which
/// every root that carries the editor runs over the packages it resolves:
/// every package reached from `tom_dart_editor` carries a `LICENSE` that
/// grants permissive terms a GPL/AGPL product can take in.
///
/// **The packages are the ones the application resolves.** They are read from
/// its own package configuration, and their dependencies from each package's
/// `pubspec.yaml`, so a path, a fork or a version that changes is followed
/// rather than recorded. No directory is reached by counting levels up
/// (TEST-ROOT).
///
/// A package of the Flutter SDK (`sdk: flutter`) is judged by the SDK's
/// licence, which is the `flutter` package's: `flutter_web_plugins` ships no
/// `LICENSE` of its own, and `sky_engine`'s is the engine's aggregated
/// third-party notices. The SDK is the precondition of every Flutter
/// application rather than a dependency Webwork chose.
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:tom_test_support/roots.dart';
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

/// The resolved package roots of the package configuration of the
/// application in [package], a directory of the repository root.
///
/// `flutter test` runs a test without `Isolate.packageConfig`, so the file is
/// found by landmark: the repository root, then the package by its name.
Map<String, Directory> resolvedPackages(String package) {
  final config = File(p.join(tomFindRepositoryRoot().path, package,
      '.dart_tool', 'package_config.json'));
  if (!config.existsSync()) {
    throw StateError('${config.path} is missing: run `flutter pub get` in '
        '$package, so the packages it resolves can be read');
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
