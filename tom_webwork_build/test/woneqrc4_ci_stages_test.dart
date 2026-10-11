/// The stage list, the command surface, and the one summary line.
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_webwork_build/tom_webwork_build.dart';

void main() {
  group('WONEQRC4 stages', () {
    test(
      'WONEQRC4-15: all expands in order; order and repeats are kept/dropped',
      () {
        expect(
          resolveWebworkCiStages(['all'], host: 'macos'),
          webworkCiStages,
        );
        expect(resolveWebworkCiStages(['web', 'test', 'web']), ['web', 'test']);
        expect(resolveWebworkCiStages(['forge', 'all']).first, 'forge');
        expect(
          resolveWebworkCiStages(['forge', 'all'], host: 'macos'),
          hasLength(webworkCiStages.length),
        );
        expect(() => resolveWebworkCiStages(['nope']), throwsArgumentError);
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
        'desktop',
        'package',
        'forge',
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
            File(p.join(ws.repoRoot, entry.key, file)).existsSync(),
            isTrue,
            reason: '${entry.key}/$file',
          );
        }
      }
    });

    test('WONEQRC4-19: each entry script exists and starts the same tool', () {
      for (final script in ['ci.sh', 'ci.ps1', 'ci.cmd']) {
        expect(File(script).existsSync(), isTrue, reason: script);
      }
      expect(
        File('ci.sh').readAsStringSync(),
        contains('bin/tom_webwork_build.dart'),
      );
      expect(
        File('ci.ps1').readAsStringSync(),
        contains('bin/tom_webwork_build.dart'),
      );
      expect(File('ci.cmd').readAsStringSync(), contains('ci.ps1'));
    });
  });

  group('WONEQRC4 the summary line', () {
    WebworkCiOutcome o(String stage, String subject, bool ok) =>
        WebworkCiOutcome(
          stage: stage,
          subject: subject,
          ok: ok,
          logPath: p.join(
            '/r',
            'tom_webwork_build',
            'testlog',
            't',
            '$subject.log',
          ),
        );

    test('WONEQRC4-20: green names the stages, the steps and the logs', () {
      final line = webworkCiSummaryLine(
        stages: ['analyze', 'test'],
        outcomes: [o('analyze', 'a', true), o('test', 'a', true)],
        elapsed: const Duration(minutes: 14, seconds: 2),
        runDir: p.join('/r', 'tom_webwork_build', 'testlog', 't'),
        relativeTo: '/r',
      );
      expect(line, startsWith('CI GREEN: analyze test — 2 steps, 0 red'));
      expect(line, contains('14m02s'));
      expect(line, contains(p.join('tom_webwork_build', 'testlog', 't')));
      expect(line, isNot(contains('\n')));
    });

    test('WONEQRC4-21: red names every red step and its log, on one line', () {
      final line = webworkCiSummaryLine(
        stages: ['test', 'web'],
        outcomes: [
          o('test', 'tom_webwork_ai', false),
          o('test', 'tom_webwork_ui', true),
          o('web', 'web', false),
        ],
        elapsed: const Duration(seconds: 9),
        runDir: '/r/x',
        relativeTo: '/r',
      );
      expect(line, startsWith('CI RED: 2 of 3 steps red'));
      expect(
        line,
        contains(
          'test tom_webwork_ai ('
          '${p.join('tom_webwork_build', 'testlog', 't', 'tom_webwork_ai.log')})',
        ),
      );
      expect(line, contains('web ('));
      expect(line, isNot(contains('tom_webwork_ui')));
      expect(line, isNot(contains('\n')));
    });

    test('WONEQRC4-22: a run in which nothing ran is red', () {
      expect(
        webworkCiSummaryLine(
          stages: ['test'],
          outcomes: const [],
          elapsed: Duration.zero,
          runDir: '/r/x',
          relativeTo: '/r',
        ),
        startsWith('CI RED'),
      );
    });
  });
}
