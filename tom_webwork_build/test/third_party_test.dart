/// `app_webwork/THIRD_PARTY.md` covers what Webwork's applications add.
///
/// Webwork's packages live in two repositories, and each states the
/// third-party code of its own packages: the libraries' file is held by
/// `tom_webwork_core/test/wonecodeprpd10_third_party_test.dart` in
/// `tom_forge_modules`, and this repository's by this test. The file is written
/// by hand — what was changed in a fork needs prose — and checked here against
/// the sources that cannot be out of date: the `pubspec.yaml` of every
/// `tom_webwork_*` package of this repository, and the Node payload's
/// `package.json` and lockfile, which the desktop roots carry.
///
/// **What is checked is the direct set**, as for the libraries: every non-dev
/// dependency of every package here; dev dependencies and transitive packages
/// are not listed (the built application carries the transitive notices).
///
/// Test IDs: THIRDPARTY-APPS-1 – THIRDPARTY-APPS-4
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_webwork_build/tom_webwork_build.dart';
import 'package:yaml/yaml.dart';

final WebworkCiWorkspace _workspace = WebworkCiWorkspace.find();

/// This repository's Webwork packages: the `tom_webwork_*` directories with a
/// pubspec, a probe (`buildkit_skip.yaml`, never shipped) left out.
Iterable<Directory> _packageDirs() =>
    Directory(_workspace.repoRoot).listSync().whereType<Directory>().where(
      (d) =>
          p.basename(d.path).startsWith('tom_webwork_') &&
          File(p.join(d.path, 'pubspec.yaml')).existsSync() &&
          !File(p.join(d.path, 'buildkit_skip.yaml')).existsSync(),
    );

YamlMap _dependenciesAt(String directory) {
  final yaml =
      loadYaml(File(p.join(directory, 'pubspec.yaml')).readAsStringSync())
          as YamlMap;
  return yaml['dependencies'] as YamlMap? ?? YamlMap();
}

/// `name -> packages that declare it`, Webwork's own packages excluded: they
/// are the work, not a third party to it.
Map<String, List<String>> _directDependencies() {
  final found = <String, List<String>>{};
  for (final dir in _packageDirs()) {
    for (final name in _dependenciesAt(dir.path).keys.cast<String>()) {
      if (name.startsWith('tom_webwork_')) continue;
      found.putIfAbsent(name, () => []).add(p.basename(dir.path));
    }
  }
  return found;
}

/// The AI server's tracked source, `tom_core_agentic/node`, found through the
/// `path:` dependency `tom_webwork_ai` declares on its package.
String _serverNodeDir() => p.join(_workspace.agentSdkDir(), 'node');

/// The text of the `## <heading>` section of [text], up to the next `## `.
String _section(String text, String heading) {
  final start = text.indexOf('## $heading');
  if (start < 0) return '';
  final end = text.indexOf('\n## ', start + 3);
  return text.substring(start, end < 0 ? text.length : end);
}

final RegExp _row = RegExp(r'^\| `([a-z0-9_]+)` \|', multiLine: true);

void main() {
  final file = File(p.join(_workspace.repoRoot, 'THIRD_PARTY.md'));

  test('THIRDPARTY-APPS-1: the file exists at the repository root, and points '
      'to the libraries\' file', () {
    expect(
      file.existsSync(),
      isTrue,
      reason: 'app_webwork has no THIRD_PARTY.md',
    );
    final libraries = _workspace.librariesRoot;
    expect(libraries, isNotNull);
    expect(
      File(p.join(libraries!, 'THIRD_PARTY.md')).existsSync(),
      isTrue,
      reason: 'the libraries\' repository states their third-party code',
    );
    expect(file.readAsStringSync(), contains('tom_forge_modules'));
  });

  test('THIRDPARTY-APPS-2: every direct dependency has an entry, and no '
      'entry names a dependency nothing declares', () {
    final text = file.readAsStringSync();
    final dependencies = _directDependencies();
    // Anti-vacuity: the composition roots were read.
    expect(dependencies.keys, containsAll(['flutter', 'tom_forge_suite']));
    final missing = {
      for (final entry in dependencies.entries)
        if (!text.contains('| `${entry.key}` |')) entry.key: entry.value,
    };
    expect(
      missing,
      isEmpty,
      reason:
          'THIRD_PARTY.md has no row for: '
          '${missing.entries.map((e) => "${e.key} (declared by "
              "${e.value.join(", ")})").join("; ")}.',
    );
    final listed = _row
        .allMatches(_section(text, 'Dart and Flutter packages'))
        .map((m) => m.group(1)!)
        .toSet();
    expect(listed, isNotEmpty);
    expect(
      listed.difference(dependencies.keys.toSet()),
      isEmpty,
      reason: 'THIRD_PARTY.md lists packages no pubspec here declares.',
    );
  });

  test('THIRDPARTY-APPS-3: every dependency of the AI server payload has '
      'an entry', () {
    final text = file.readAsStringSync();
    final manifest =
        jsonDecode(
              File(p.join(_serverNodeDir(), 'package.json')).readAsStringSync(),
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
    // What the SDK brings that the server loads beside it: its declared peers
    // and its per-platform native CLI, read from the tracked lockfile.
    final lock =
        jsonDecode(
              File(
                p.join(_serverNodeDir(), 'package-lock.json'),
              ).readAsStringSync(),
            )
            as Map<String, dynamic>;
    final sdk =
        (lock['packages'] as Map<String, dynamic>)['node_modules/'
                '@anthropic-ai/claude-agent-sdk']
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

  test('THIRDPARTY-APPS-4: the libraries\' modified works are named and '
      'pointed to, not restated', () {
    final text = file.readAsStringSync();
    for (final work in [
      'kpasslib',
      'appflowy_editor',
      'pluto_grid',
      'tom_d4rt',
      'dcli',
      'flutter_inappwebview',
    ]) {
      expect(text, contains('`$work`'), reason: work);
    }
    expect(text, isNot(contains('## Modified third-party work')));
  });
}
