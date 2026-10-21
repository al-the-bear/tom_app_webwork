/// WONEPRPC127 — the repository-administration credential is its own variable,
/// and a token that cannot delete a repository is refused before one is made.
///
/// The fresh-repository suite creates and deletes whole repositories. Its
/// failure mode is asymmetric and permanent: `POST /user/repos` needs only
/// `repo`, `DELETE /repos/{o}/{r}` needs `delete_repo`, so a classic PAT
/// carrying the first and not the second makes a repository in a real account
/// and then cannot remove it. The refusal is decided before anything is
/// created, from the token's reported scopes, and is decided here offline so
/// the rule is predictable before anyone mints a token to satisfy it.
library;

import 'package:test/test.dart';

import 'support/github_live.dart';

void main() {
  group('woneprpc127 the repository-administration credential', () {
    test(
        'WONEPRPC127-1: a classic token without delete_repo is refused, naming '
        'the missing scope [0928]', () {
      final credential = tomClassifyGitHubCredential(
          const {'x-oauth-scopes': 'gist, notifications, project, repo, '
              'write:packages'});
      final refusal = tomGitHubRepoAdminRefusal(credential);
      expect(refusal, isNotNull,
          reason: 'this is the fleet PAT exactly: it could create a repository '
              'and then fail to delete it');
      expect(refusal, contains('delete_repo'));
      expect(refusal, contains(tomGitHubRepoAdminTokenVar));
    });

    test(
        'WONEPRPC127-2: a classic token with delete_repo and repo is accepted '
        '[0928]', () {
      final credential = tomClassifyGitHubCredential(
          const {'x-oauth-scopes': 'repo, delete_repo'});
      expect(tomGitHubRepoAdminRefusal(credential), isNull);
    });

    test(
        'WONEPRPC127-3: delete_repo alone is refused — creating needs repo '
        '[0928]', () {
      final credential =
          tomClassifyGitHubCredential(const {'x-oauth-scopes': 'delete_repo'});
      final refusal = tomGitHubRepoAdminRefusal(credential);
      expect(refusal, isNotNull);
      expect(refusal, contains('`repo`'));
    });

    test(
        'WONEPRPC127-4: a fine-grained token is let through, because its '
        'permissions are not on the wire [0928]', () {
      // Refusing it would make the intended credential unusable; accepting it
      // leaves the deletion failure to `GitHubScratchRepository.dispose`,
      // which raises rather than swallowing so the clutter is loud.
      final credential = tomClassifyGitHubCredential(const {});
      expect(credential.isFineGrained, isTrue);
      expect(tomGitHubRepoAdminRefusal(credential), isNull);
    });

    test(
        'WONEPRPC127-5: the suite reads its own variable, never the shared '
        'round-trip token [0928]', () {
      expect(tomGitHubRepoAdminTokenVar, isNot(tomGitHubTokenVar),
          reason: 'the permission to delete repositories must sit on a token '
              'exactly one suite reads, not on the one every live suite reads');
    });
  });
}
