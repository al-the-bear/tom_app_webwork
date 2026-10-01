/// `THIRD_PARTY.md` covers what the product actually ships.
///
/// The attribution file is hand-maintained on purpose: the part that needs
/// prose is what was changed in the forks, and a generator cannot write that.
/// What a hand-maintained list cannot do on its own is notice a dependency
/// somebody added. So the list is written by a person and *checked* by this
/// file, against the one source that cannot be out of date — the `pubspec.yaml`
/// of every package in the repository, and the Node payload's `package.json`.
///
/// **What is checked is the direct set.** Every non-dev dependency of every
/// `tom_webwork_*` package, which is the union of what the three shipped roots
/// link. Dev dependencies are not conveyed with the product and are not
/// listed. Transitive packages are not listed either: their notices travel in
/// the built application, and a list of them is resolved per platform and per
/// machine.
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:yaml/yaml.dart';

import 'package:tom_webwork_testkit/workspace_roots.dart';

final Directory _repoRoot = findWebworkRepoRoot();

/// `name -> packages that declare it`, over every package in the repository.
Map<String, List<String>> _directDependencies() {
  final found = <String, List<String>>{};
  for (final entity in _repoRoot.listSync().whereType<Directory>()) {
    final pubspec = File(p.join(entity.path, 'pubspec.yaml'));
    if (!pubspec.existsSync()) continue;
    final yaml = loadYaml(pubspec.readAsStringSync()) as YamlMap;
    final dependencies = yaml['dependencies'] as YamlMap? ?? YamlMap();
    for (final name in dependencies.keys.cast<String>()) {
      // The repository's own packages are the work, not a third party to it.
      if (name.startsWith('tom_webwork_')) continue;
      found.putIfAbsent(name, () => []).add(p.basename(entity.path));
    }
  }
  return found;
}

void main() {
  group('WONECODEPRPD10 third-party attribution', () {
    final file = File(p.join(_repoRoot.path, 'THIRD_PARTY.md'));

    test('WONECODEPRPD10-1: the file exists at the repository root', () {
      expect(
        file.existsSync(),
        isTrue,
        reason:
            'app_webwork has no THIRD_PARTY.md. The product ships '
            'other people\'s work and must say whose.',
      );
    });

    test('WONECODEPRPD10-2: every direct dependency has an entry', () {
      final text = file.readAsStringSync();
      final dependencies = _directDependencies();
      // Anti-vacuity: a walk that found nothing would pass everything.
      expect(dependencies.keys, containsAll(['kdbx', 'appflowy_editor']));

      final missing = {
        for (final entry in dependencies.entries)
          if (!text.contains('| `${entry.key}` |')) entry.key: entry.value,
      };
      expect(
        missing,
        isEmpty,
        reason:
            'THIRD_PARTY.md has no row for: '
            '${missing.entries.map((e) => "${e.key} "
                "(declared by ${e.value.join(", ")})").join("; ")}. '
            'Add a row stating upstream and licence.',
      );
    });

    test('WONECODEPRPD10-3: no entry names a dependency nothing declares', () {
      // The other direction. A row that outlives its dependency is a claim
      // about the product that is no longer true.
      final text = file.readAsStringSync();
      final section = text.substring(
        text.indexOf('## Dart and Flutter packages'),
        text.indexOf('## The AI server payload'),
      );
      final listed = RegExp(
        r'^\| `([a-z0-9_]+)` \|',
        multiLine: true,
      ).allMatches(section).map((m) => m.group(1)!).toSet();
      expect(listed, isNotEmpty);
      expect(
        listed.difference(_directDependencies().keys.toSet()),
        isEmpty,
        reason: 'THIRD_PARTY.md lists packages no pubspec declares.',
      );
    });

    test('WONECODEPRPD10-4: both forks are stated as modified, with the '
        'branch that holds the changes', () {
      final text = file.readAsStringSync();
      for (final pubspecPath in [
        'tom_webwork_core/pubspec.yaml',
        'tom_webwork_documents/pubspec.yaml',
      ]) {
        final yaml =
            loadYaml(
                  File(p.join(_repoRoot.path, pubspecPath)).readAsStringSync(),
                )
                as YamlMap;
        final git = (yaml['dependencies'] as YamlMap).values
            .whereType<YamlMap>()
            .map((d) => d['git'])
            .whereType<YamlMap>()
            .single;
        // The file must name the fork and the ref the pubspec actually pins,
        // so moving the pin without moving the attribution fails here.
        final url = (git['url'] as String).replaceFirst(RegExp(r'\.git$'), '');
        expect(text, contains(url), reason: '$pubspecPath pins $url');
        expect(
          text,
          contains('`${git['ref']}`'),
          reason: '$pubspecPath pins ref ${git['ref']}',
        );
      }
      expect('Modified'.allMatches(text).length, greaterThanOrEqualTo(2));
      expect(text, contains('https://github.com/authpass/kdbx.dart'));
      expect(text, contains('https://github.com/AppFlowy-IO/appflowy-editor'));
    });

    test('WONECODEPRPD10-5: every dependency of the AI server payload has '
        'an entry', () {
      final text = file.readAsStringSync();
      final manifest =
          jsonDecode(
                File(
                  p.join(
                    _repoRoot.path,
                    'tom_webwork_ai',
                    'node',
                    'package.json',
                  ),
                ).readAsStringSync(),
              )
              as Map<String, dynamic>;
      final dependencies =
          (manifest['dependencies'] as Map<String, dynamic>).keys;
      expect(dependencies, isNotEmpty);
      for (final name in dependencies) {
        expect(
          text,
          contains('| `$name` |'),
          reason: 'the AI server payload ships $name',
        );
      }

      // And what the SDK itself brings in that the server loads beside it:
      // its declared peers, and its per-platform native CLI. Read from the
      // tracked lockfile, so this holds with no `npm install`.
      final lock =
          jsonDecode(
                File(
                  p.join(
                    _repoRoot.path,
                    'tom_webwork_ai',
                    'node',
                    'package-lock.json',
                  ),
                ).readAsStringSync(),
              )
              as Map<String, dynamic>;
      final sdk =
          (lock['packages']
                  as Map<
                    String,
                    dynamic
                  >)['node_modules/@anthropic-ai/claude-agent-sdk']
              as Map<String, dynamic>;
      final peers = (sdk['peerDependencies'] as Map<String, dynamic>).keys;
      expect(peers, isNotEmpty);
      for (final name in peers) {
        expect(
          text,
          contains('| `$name` |'),
          reason: 'the Agent SDK requires its peer $name in the payload',
        );
      }
      if ((sdk['optionalDependencies'] as Map<String, dynamic>?)?.isNotEmpty ??
          false) {
        expect(
          text,
          contains('| `@anthropic-ai/claude-agent-sdk-<platform>` |'),
          reason: 'the payload ships the SDK\'s native CLI package',
        );
      }
    });
  });
}
