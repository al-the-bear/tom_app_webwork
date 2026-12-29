/// The stage list and the command surface. The run, the lock, the logs and
/// the summary line are `package:tom_build_base/ci.dart`'s, tested there.
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_build_base/ci.dart';
import 'package:tom_webwork_build/tom_webwork_build.dart';
import 'package:yaml/yaml.dart';

void main() {
  group('WONEQRC4 stages', () {
    test(
      'WONEQRC4-15: all expands in order; order and repeats are kept/dropped',
      () {
        List<String> resolve(List<String> names, {String? host}) =>
            resolveCiStages(
              names,
              stages: webworkCiStages,
              inAll: webworkCiInAll(host: host),
            );
        expect(resolve(['all'], host: 'macos'), webworkCiStages);
        expect(resolve(['web', 'test', 'web']), ['web', 'test']);
        expect(resolve(['shared', 'all']).first, 'shared');
        expect(
          resolve(['shared', 'all'], host: 'macos'),
          hasLength(webworkCiStages.length),
        );
        expect(() => resolve(['nope']), throwsArgumentError);
      },
    );

    test('WONEQRC4-16: every stage is a command with a description', () {
      expect(webworkCiStages, [
        'analyze',
        'test',
        'seams',
        'licences',
        'ui',
        'web',
        'mobile',
        'desktop',
        'package',
        'shared',
      ]);
      for (final stage in [...webworkCiStages, 'all']) {
        expect(
          webworkCiTool.findCommand(stage)?.requiresTraversal,
          isFalse,
          reason: ':$stage',
        );
        expect(webworkCiStageDescriptions[stage], isNotEmpty);
      }
      expect(webworkCiTool.findCommand('te')?.name, 'test');
    });

    test('WONEQRC4-17: the tool version is the pubspec version', () {
      final pubspec = File('pubspec.yaml').readAsStringSync();
      expect(pubspec, contains('\nversion: $webworkCiVersion\n'));
    });

    test('WONEQRC4-18: the licence tests the stage names exist', () {
      final ws = WebworkCiWorkspace.find();
      for (final entry in webworkCiLicenceTests.entries) {
        for (final file in entry.value) {
          expect(
            File(p.join(ws.package(entry.key).directory, file)).existsSync(),
            isTrue,
            reason: '${entry.key}/$file',
          );
        }
      }
    });

    test('WONECMPC33-8: :desktop and :package release every desktop root, '
        'each through the shared packaging [1104]', () {
      final ws = WebworkCiWorkspace.find();
      expect(webworkCiDesktopRoots, [
        'tom_webwork_app',
        'tom_webwork_webforge',
      ]);
      for (final root in webworkCiDesktopRoots) {
        final tool = File(
          p.join(ws.repoRoot, root, 'tool', 'package_app.dart'),
        );
        expect(tool.existsSync(), isTrue, reason: root);
        expect(
          tool.readAsStringSync(),
          contains('package:tom_webwork_ai/packaging.dart'),
          reason: '$root releases through the one packaging',
        );
        for (final runner in ['macos', 'linux', 'windows']) {
          expect(
            Directory(p.join(ws.repoRoot, root, runner)).existsSync(),
            isTrue,
            reason: '$root/$runner',
          );
        }
      }
    });

    test('WONEQRC4-19: buildkit starts the tool: the `ci` program and the '
        '`ci` pipeline of buildkit.yaml', () {
      final config =
          loadYaml(File('buildkit.yaml').readAsStringSync()) as YamlMap;
      final ci = (config['tools'] as YamlMap)['ci'] as YamlMap;
      expect(ci['entry'], 'bin/tom_webwork_build.dart');
      final pipeline = (config['pipelines'] as YamlMap)['ci'] as YamlMap;
      final commands = [
        for (final step in pipeline['core'] as YamlList)
          ...((step as YamlMap)['commands'] as YamlList),
      ];
      expect(commands, ['buildkit :tool ci -- :all']);
      for (final script in ['ci.sh', 'ci.ps1', 'ci.cmd']) {
        expect(File(script).existsSync(), isFalse, reason: '$script retired');
      }
    });
  });
}
