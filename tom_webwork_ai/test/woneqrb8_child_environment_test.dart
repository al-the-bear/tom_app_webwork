/// woneqrb8 — the environment the standalone server child is handed.
///
/// Two things are asserted on the map itself, without spawning anything: the
/// session GitHub token a desktop root may have been launched with does not
/// reach the AI server — a tool-running process — and the woneqrb4 `PATH`
/// prepend still behaves as it did when it was a method over
/// `Platform.environment`.
// TEST-DEADLINE: nothing here spawns — the map is asserted, not run — but
// the seam audit counts the helper.
@Timeout(Duration(seconds: 30))
library;

import 'dart:io';

import 'package:test/test.dart';
import 'package:tom_webwork_ai/tom_webwork_ai.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

void main() {
  final sep = Platform.pathSeparator;
  final node = '${sep}opt${sep}node${sep}bin${sep}node';
  final nodeDir = '${sep}opt${sep}node${sep}bin';
  final pathSep = Platform.isWindows ? ';' : ':';

  group('woneqrb8 child environment', () {
    test('WONEQRB8-9: the session GitHub token is scrubbed; everything else '
        'the parent had is kept [1005]', () {
      final child = webworkStandaloneChildEnvironment(
        parent: {
          'HOME': '/Users/ada',
          'PATH': '/usr/bin',
          webworkGitHubSessionTokenEnvVar: 'ghp_session',
        },
        nodeExecutable: node,
        apiKey: 'sk-ant-key',
      );
      expect(child, isNot(contains(webworkGitHubSessionTokenEnvVar)));
      expect(child.values, isNot(contains('ghp_session')));
      expect(child['HOME'], '/Users/ada');
      expect(child['ANTHROPIC_API_KEY'], 'sk-ant-key');
    });

    test('WONEQRB8-10: the resolved Node leads the child\'s PATH, in the '
        'parent\'s own spelling of the variable; a bare name leaves PATH '
        'alone [1005]', () {
      expect(
        webworkStandaloneChildEnvironment(
          parent: {'PATH': '/usr/bin'},
          nodeExecutable: node,
        )['PATH'],
        '$nodeDir$pathSep/usr/bin',
      );
      expect(
        webworkStandaloneChildEnvironment(
          parent: const {},
          nodeExecutable: node,
        )['PATH'],
        nodeDir,
      );
      final spelled = webworkStandaloneChildEnvironment(
        parent: {'Path': '/usr/bin'},
        nodeExecutable: node,
      );
      expect(spelled['Path'], '$nodeDir$pathSep/usr/bin');
      expect(spelled, isNot(contains('PATH')));
      expect(
        webworkStandaloneChildEnvironment(
          parent: {'PATH': '/usr/bin'},
          nodeExecutable: 'node',
        )['PATH'],
        '/usr/bin',
      );
    });

    test('WONEQRB8-11: no apiKey inherits the parent\'s ANTHROPIC_API_KEY; '
        'one given replaces it [1005]', () {
      final parent = {'ANTHROPIC_API_KEY': 'from-shell'};
      expect(
        webworkStandaloneChildEnvironment(parent: parent, nodeExecutable: node)[
            'ANTHROPIC_API_KEY'],
        'from-shell',
      );
      expect(
        webworkStandaloneChildEnvironment(
          parent: parent,
          nodeExecutable: node,
          apiKey: 'from-app',
        )['ANTHROPIC_API_KEY'],
        'from-app',
      );
    });
  });
}
