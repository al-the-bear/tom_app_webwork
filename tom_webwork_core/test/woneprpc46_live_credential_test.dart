/// woneprpc46 — the live suites' credential contract, decided offline.
///
/// The live-test contract has always *documented* a fine-grained PAT scoped to
/// one scratch repository. The token actually used for `woneprpb13` was a
/// **classic** PAT carrying `repo`, `gist`, `notifications`, `project` and
/// `write:packages` — write access to every repository the account can reach.
/// The suites were kept to the scratch repository by the `GITHUB_TEST_REPO`
/// convention and a per-run branch, which is a convention and not a boundary:
/// a bug in a locator, or a mistaken default, would have been free to write
/// anywhere.
///
/// `GitHubLiveBranch.create` now refuses such a token. This suite decides that
/// refusal **without a network and without a token of either kind**, which is
/// the only way it can be exercised at all: a rule that has only ever been run
/// against one real credential is a rule nobody can predict, and this one's
/// whole job is to be predictable before somebody mints a token to satisfy it.
///
/// The classification itself is GitHub's, not ours: every authenticated REST
/// response carries `x-oauth-scopes` for a classic PAT — listing its scopes,
/// possibly empty — and omits the header for a fine-grained one, whose
/// permissions are per-repository and are not expressible as a scope list.
library;

import 'package:test/test.dart';

import 'support/github_live.dart';

void main() {
  group('woneprpc46 the live credential contract', () {
    test(
        'WONEPRPC46-01: a missing x-oauth-scopes header is a fine-grained PAT '
        '[0918]', () {
      final credential = tomClassifyGitHubCredential(const {
        'content-type': 'application/json',
        'x-ratelimit-remaining': '4999',
      });
      expect(credential.isFineGrained, isTrue);
      expect(credential.scopes, isEmpty,
          reason: 'a fine-grained token has permissions, not scopes, and they '
              'are not reported on the wire');
      expect(credential.reachesEveryRepository, isFalse);
    });

    test(
        'WONEPRPC46-02: the exact token woneprpb13 ran under is refused, and '
        'the refusal says what to mint instead [0918]', () {
      // Verbatim from the todo: this is the header that token produced.
      final credential = tomClassifyGitHubCredential(const {
        'x-oauth-scopes': 'repo, gist, notifications, project, write:packages',
      });
      expect(credential.isFineGrained, isFalse);
      expect(credential.scopes, contains('repo'));
      expect(credential.reachesEveryRepository, isTrue);

      final refusal =
          tomGitHubCredentialRefusal(credential, wideAllowed: false);
      expect(refusal, isNotNull);
      // A refusal that does not say what to do instead is a wall.
      expect(refusal, contains('fine-grained'));
      expect(refusal, contains('Contents: read & write'));
      expect(refusal, contains(tomWideTokenVar),
          reason: 'the escape hatch has to be named, or the contract becomes a '
              'wall for a developer who only has a classic token');
    });

    test(
        'WONEPRPC46-03: a classic PAT WITHOUT repo-wide write is accepted — '
        'the rule is about blast radius, not about token family [0918]', () {
      // `read:org` and friends cannot write to a repository at all, so such a
      // token is narrower than the contract asks for rather than wider. A rule
      // that refused every classic PAT would be refusing the wrong thing.
      final credential = tomClassifyGitHubCredential(const {
        'x-oauth-scopes': 'read:org, gist',
      });
      expect(credential.isFineGrained, isFalse);
      expect(credential.reachesEveryRepository, isFalse);
      expect(tomGitHubCredentialRefusal(credential, wideAllowed: false), isNull);
    });

    test(
        'WONEPRPC46-04: public_repo counts as wide — it is account-wide across '
        'public repositories [0918]', () {
      // The near-miss. `public_repo` reads as the modest option and is still
      // every public repository the account can reach, which is exactly the
      // property the contract is about.
      final credential =
          tomClassifyGitHubCredential(const {'x-oauth-scopes': 'public_repo'});
      expect(credential.reachesEveryRepository, isTrue);
      expect(tomGitHubCredentialRefusal(credential, wideAllowed: false), isNotNull);
    });

    test(
        'WONEPRPC46-05: the escape hatch turns the refusal into a decision, '
        'not a bypass of the classification [0918]', () {
      final credential =
          tomClassifyGitHubCredential(const {'x-oauth-scopes': 'repo'});
      expect(tomGitHubCredentialRefusal(credential, wideAllowed: true), isNull,
          reason: 'a developer who says so deliberately can still run');
      expect(credential.reachesEveryRepository, isTrue,
          reason: 'the classification is unchanged — the suites still print '
              'that the blast radius is wide, which is the half that must not '
              'be silenced');
    });

    test(
        'WONEPRPC46-06: an empty x-oauth-scopes is a classic token with no '
        'scopes, not a fine-grained one [0918]', () {
      // GitHub sends the header with an empty value for a classic PAT that has
      // no scopes selected. Treating "present but empty" as "absent" would
      // classify it fine-grained — wrong in the harmless direction today, and
      // wrong in the dangerous direction the moment the check is used to
      // *grant* anything.
      final credential = tomClassifyGitHubCredential(const {'x-oauth-scopes': ''});
      expect(credential.isFineGrained, isFalse);
      expect(credential.scopes, isEmpty);
      expect(credential.reachesEveryRepository, isFalse);
    });

    test(
        'WONEPRPC46-07: the header is matched case-insensitively, since only '
        "package:http promises to lowercase it [0918]", () {
      final credential =
          tomClassifyGitHubCredential(const {'X-OAuth-Scopes': 'repo'});
      expect(credential.isFineGrained, isFalse);
      expect(credential.reachesEveryRepository, isTrue);
    });
  });
}
