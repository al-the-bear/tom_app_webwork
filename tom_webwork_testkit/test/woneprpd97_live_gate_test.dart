/// woneprpd97 — the live gate: a credential says a suite MAY reach the
/// account, `WEBWORK_LIVE` says it should do so NOW, and a suite runs only on
/// both.
///
/// Injected environments, because `Platform.environment` cannot be set from
/// inside a test and a guard that spawned a process to check four
/// combinations would cost more than the property is worth.
library;

import 'package:test/test.dart';
import 'package:tom_webwork_testkit/github_live_config.dart';

void main() {
  group('woneprpd97 the live gate', () {
    test('D97-01: a token alone enables nothing [0930]', () {
      // The state of every credentialed developer machine, and of
      // `testkit :test` there: the token is present for other reasons, and it
      // is not consent to fifteen minutes on GitHub.
      expect(
        GitHubLiveConfig.fromEnvironment(environment: {githubTokenVar: 'ghp_x'}),
        isNull,
      );
    });

    test('D97-02: the opt-in alone enables nothing either [0930]', () {
      expect(
        GitHubLiveConfig.fromEnvironment(environment: {webworkLiveVar: '1'}),
        isNull,
      );
    });

    test('D97-03: both together enable, with the workspace default repository '
        '[0930]', () {
      final config = GitHubLiveConfig.fromEnvironment(environment: {
        githubTokenVar: 'ghp_x',
        webworkLiveVar: '1',
      });
      expect(config, isNotNull);
      expect(config!.token, 'ghp_x');
      expect(config.repo, defaultGitHubTestRepo);
    });

    test("D97-04: '0' and the empty string are not set [0930]", () {
      for (final value in ['0', '']) {
        expect(
          GitHubLiveConfig.fromEnvironment(environment: {
            githubTokenVar: 'ghp_x',
            webworkLiveVar: value,
          }),
          isNull,
          reason: 'WEBWORK_LIVE=$value must read as unset',
        );
      }
    });

    test('D97-05: the skip names both variables, so the gate is met where a '
        'developer meets it [0930]', () {
      expect(liveSkipTitle('x'), contains(webworkLiveVar));
      expect(liveSkipTitle('x'), contains(githubTokenVar));
      expect(liveSkipReason(), contains(webworkLiveVar));
      expect(liveSkipReason(), contains('run_live_tests'));
    });
  });
}
