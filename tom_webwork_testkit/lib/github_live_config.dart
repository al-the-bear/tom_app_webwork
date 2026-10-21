/// The live-GitHub **credential contract**, with no test framework in it.
///
/// Everything here needs `dart:io` and nothing else. What registers a test
/// for a live suite (`github_live.dart`, in `tom_webwork_core`'s test tree)
/// needs `package:test`, and a Flutter package tests with `flutter_test`, so
/// the two are separate files.
///
/// The contract has one definition, here, and every package that runs a live
/// suite imports it. Two readings of `GITHUB_TEST_TOKEN` is one reading too
/// many: the refusal below is a *contract*, and a contract enforced in one of
/// the packages that run live suites is a contract with a hole in it.
// intentionally-not-discovered: a helper the live-GitHub suites import; it
// declares no tests of its own.
library;

import 'package:tom_github_api/tom_github_api.dart';
import 'dart:io';

/// A credential for the live suites. **The requirement is a set of
/// permissions, not a kind of token** (woneprpc77).
///
/// This doc used to open "Fine-grained PAT, scoped to the one scratch
/// repository", and every live suite's header repeated it as the thing to
/// export. It was an aspiration inherited into eleven places: `woneprpb22`
/// established on the wire that the credential these suites actually run
/// against is a **classic** PAT (`ghp_`, `x-oauth-scopes: gist, notifications,
/// project, repo, write:packages`), and a reader who followed the instruction
/// minted the other kind and met a skip or a permission error whose cause was
/// the instruction rather than their setup. So:
///
/// **What each call needs.** **Contents: read & write** covers every git-data
/// call the storage backend makes (blobs, trees, commits, refs) and the
/// `PUT /contents/{path}` that authors a repository's first commit;
/// **Issues: read & write** covers the D11 §6 annotation backend;
/// **Metadata: read** is what `GET /repos/{o}/{r}` needs and comes with a
/// fine-grained token mandatorily. Derived from the call sites in
/// `woneprpc46`, which found that nothing had to be widened and only the
/// credential had to be replaced. A classic PAT's `repo` subsumes all three.
///
/// **What has been exercised.** The classic PAT above, on `mbp`. Every suite
/// that does not create a branch runs green on it. A **fine-grained** PAT
/// scoped to one repository is the *intended* credential and has never been
/// held by this fleet, so no header here may report that it works — the
/// premise that fine-grained tokens omit `x-oauth-scopes` has itself never met
/// one (`woneprpd54` mints it; `woneprpd52`/`d55` are what it unblocks).
///
/// **Which suites are refused, and why only those.** A classic PAT carrying
/// `repo` can write to every repository the account can reach, and the
/// [githubRepoVar] convention plus a per-run branch is a convention rather
/// than a boundary — so [GitHubLiveBranch] refuses one unless
/// [githubWideTokenVar] says otherwise. That refusal lives in the branch
/// helper, so it reaches exactly the four suites that create a branch
/// (`woneprp5`, `woneprp11`, `woneprpb15`, `wonecodeprpc13`) and no others.
/// An Issues-backed suite mints fresh section UUIDs instead and is not gated.
///
/// Three things need more than the set above, and each already has its own
/// gate, so the contract's structure needed no change: `transferIssue` wants
/// Issues: write on **two** repositories ([githubRepo2Var]); creating and
/// deleting repositories wants **account**-level Administration, on its own
/// token ([githubRepoAdminTokenVar]) — a repository-scoped token cannot reach
/// `POST /user/repos` at all; and the Projects v2 GraphQL suite wants
/// user/org-level Projects, which is not a repository permission.
///
/// **The refusal is checked, not assumed** — see
/// `GitHubLiveBranch._assertCredentialScope`, whose decision half
/// ([gitHubCredentialRefusal]) is testable without holding a token of either
/// kind.
const githubTokenVar = 'GITHUB_TEST_TOKEN';

/// The opt-in that says **now**, where [githubTokenVar] only says *may*.
///
/// A token in the environment is the normal state of a developer machine — it
/// is there for `gh`, for the app, for a runner started an hour ago — and it
/// is what `testkit :test` inherits. Until this gate existed the token alone
/// enabled every live suite, so a plain `dart test` over the package started
/// all of them at once with a credential set: `LiveGitHubLock` then kept two
/// suites off one repository, but the suites together total about fifteen
/// minutes, so the last to acquire waited longer than a `setUpAll` may take
/// and was killed — a twelve-minute run ending in failures that were about
/// scheduling and nothing else, which is the shape of a flake (woneprpc80,
/// woneprpd97).
///
/// So a live suite runs only when BOTH are set. `tool/run_live_tests.dart`
/// sets this one for its child, which is what keeps the sanctioned path one
/// command; a developer running one suite directly sets it by hand:
///
/// ```bash
/// WEBWORK_LIVE=1 dart test test/woneprp5_github_storage_live_test.dart
/// ```
///
/// A plain `dart test` with the token and without this reports every live
/// suite as an immediate, legible skip naming both variables. The same shape
/// as `AGENT_SDK_LIVE` for the Anthropic suites, and as the scale and
/// secondary-limit opt-ins: consent to a permission is not consent to spend
/// the time.
const webworkLiveVar = 'WEBWORK_LIVE';

/// Whether [webworkLiveVar] is set in [environment] (default: this process').
bool webworkLiveEnabled([Map<String, String>? environment]) {
  final value = (environment ?? Platform.environment)[webworkLiveVar];
  return value != null && value.isNotEmpty && value != '0';
}

/// `owner/repo` of a scratch repository the token can write to.
const githubRepoVar = 'GITHUB_TEST_REPO';

/// Optional second repository, same owner, for the issue-transfer test.
const githubRepo2Var = 'GITHUB_TEST_REPO_2';

/// The workspace's shared scratch repository.
const defaultGitHubTestRepo = 'al-the-bear-automated/tom_github_api_test';

/// The credential for suites that **create and delete whole repositories** —
/// a token of its own, never [githubTokenVar].
///
/// This is the one thing in the live suites that needs a permission the rest
/// do not: a fine-grained PAT needs account-level **Administration: write**
/// (plus Contents), and a classic PAT needs `delete_repo` on top of `repo`
/// (which does not imply it — see [GitHubApiClient.deleteRepository]). Putting
/// that on the token every live suite already reads would let every
/// credentialed machine delete repositories; on a variable of its own it sits
/// on a token exactly one suite reads. Configuring it is also the agreement: a
/// developer who set [githubTokenVar] for the round-trip suites has not agreed
/// to let a test create repositories in their account, and a developer who
/// set this one has, so no separate opt-in is needed.
const githubRepoAdminTokenVar = 'GITHUB_TEST_ADMIN_TOKEN';

/// The repository-administration token, or null when [githubRepoAdminTokenVar]
/// is unset or empty — or when [webworkLiveVar] is not set, because the suite
/// reading it reaches the real account like every other live suite and the
/// gate is about *when*, not about which token.
String? get githubRepoAdminToken {
  if (!webworkLiveEnabled()) return null;
  final value = Platform.environment[githubRepoAdminTokenVar];
  return (value == null || value.isEmpty) ? null : value;
}

/// Why [credential] must not be used to create repositories, or null when it
/// may.
///
/// Decided before anything is created, because the failure it prevents is
/// asymmetric and permanent: `POST /user/repos` needs only `repo`, and
/// `DELETE /repos/{o}/{r}` needs `delete_repo`, so a classic token with the
/// first and not the second makes a repository in a real account and then
/// cannot remove it. A fine-grained token is let through — its permissions are
/// not reported on the wire, and refusing it would refuse the intended
/// credential; a deletion it cannot perform is raised by
/// `GitHubScratchRepository.dispose`, loudly, rather than swallowed.
String? gitHubRepoAdminRefusal(GitHubCredentialClass credential) {
  if (credential.isFineGrained) return null;
  final missing = [
    if (!credential.scopes.contains('repo')) '`repo` (to create)',
    if (!credential.scopes.contains('delete_repo')) '`delete_repo` (to delete)',
  ];
  if (missing.isEmpty) return null;
  return '$githubRepoAdminTokenVar is a ${credential.describe()}, which lacks '
      '${missing.join(' and ')}. This suite creates a repository per test and '
      'deletes it afterwards; without both it would leave repositories behind '
      'in a real account, so nothing has been created. Add the missing scope '
      'to the token, or use a fine-grained PAT with account-level '
      'Administration: write plus Contents: read & write.';
}

/// The opt-in for the one live suite that **deliberately earns a secondary
/// rate limit** (`woneprpc126`).
///
/// A gate of its own for the reason [githubRepoAdminTokenVar] is: configuring
/// [githubTokenVar] for the round-trip suites is not agreeing to have the
/// account refused by GitHub for a while. The limit is account-wide, so while
/// it holds every other client of the token — other live suites, `gh`, a
/// running Webwork — is refused too, and an escalation to a content-creation
/// block can last tens of minutes.
const githubEarnSecondaryLimitVar = 'WEBWORK_EARN_SECONDARY_LIMIT';

bool get githubEarnSecondaryLimitEnabled {
  final value = Platform.environment[githubEarnSecondaryLimitVar];
  return value != null && value.isNotEmpty && value != '0';
}

/// The opt-out for a credential wider than the live contract.
///
/// Set it and a classic PAT carrying `repo` is accepted with a warning instead
/// of a refusal. It exists so the refusal below is a *contract*, not a wall: a
/// developer who has only a classic token can still run the suites, and has to
/// say so — which is the difference between a boundary and a convention.
const githubWideTokenVar = 'WEBWORK_ALLOW_WIDE_TOKEN';

bool get githubWideTokenAllowed {
  final value = Platform.environment[githubWideTokenVar];
  return value != null && value.isNotEmpty && value != '0';
}

/// What kind of credential the live suites were handed, and how far it reaches.
///
/// GitHub distinguishes the two token families on the wire and nowhere else:
/// every authenticated REST response carries **`x-oauth-scopes`** for a
/// **classic** PAT — listing its scopes, possibly as an empty string — and
/// omits the header entirely for a **fine-grained** one, whose permissions are
/// per-repository and not expressible as a scope list.
class GitHubCredentialClass {
  /// The fact, as the client parsed it (`GitHubCredential`, `tom_github_api`):
  /// the parsing is an API matter and lives there; what the live suites
  /// refuse on the strength of it is workspace policy and lives here.
  final GitHubCredential credential;

  const GitHubCredentialClass(this.credential);

  /// True when no `x-oauth-scopes` header came back — the fine-grained
  /// family, by inference. **Unverified:** no fleet host holds one
  /// (`woneprpd54` mints it); the client states the same caveat.
  bool get isFineGrained => credential.isFineGrained;

  /// The classic token's scopes, lowercased and trimmed; empty for a
  /// fine-grained token.
  List<String> get scopes => credential.scopes;

  /// Whether this credential can write to **every repository the account can
  /// reach**, rather than to the scratch repository alone.
  ///
  /// That is the property the live contract is about. `repo` is classic's
  /// all-or-nothing repository scope: there is no classic scope for "one
  /// repository", which is the whole reason the fine-grained family exists.
  /// `public_repo` is narrower but still account-wide across public
  /// repositories, so it counts too.
  bool get reachesEveryRepository =>
      !isFineGrained &&
      (scopes.contains('repo') || scopes.contains('public_repo'));

  String describe() => credential.describe();
}

/// Classifies a credential from the headers of any authenticated response.
///
/// A pure function over headers so it can be tested without a network and
/// without a token — which matters more than usual here, because the thing it
/// decides is a *refusal*, and a refusal that has only ever been exercised
/// against one real token is a refusal nobody can predict.
GitHubCredentialClass classifyGitHubCredential(
  Map<String, String> headers, {
  String login = '',
}) =>
    GitHubCredentialClass(GitHubCredential.fromHeaders(headers, login: login));

/// What a live suite should do when handed [credential].
///
/// Returns null when the run may proceed, or the message to fail with. Split
/// from the enforcement so the DECISION is testable offline: the alternative is
/// a rule that can only be observed by holding a token of each kind.
String? gitHubCredentialRefusal(
  GitHubCredentialClass credential, {
  required bool wideAllowed,
}) {
  if (!credential.reachesEveryRepository) return null;
  if (wideAllowed) return null;
  return 'The live suites were handed a ${credential.describe()}.\n'
      "`repo` is classic's all-or-nothing repository scope, so this token can "
      'write to EVERY repository the account can reach. The suites are kept to '
      'the scratch repository by the $githubRepoVar convention and a per-run '
      'branch — which is a convention, not a boundary: a bug in a locator, or '
      'a mistaken default, would be free to write anywhere.\n'
      'Mint a fine-grained PAT scoped to the one scratch repository, with '
      'Contents: read & write (and Issues: read & write for the annotation '
      'suite), or set $githubWideTokenVar=1 to accept the wider blast radius '
      'deliberately.';
}

/// Credentials for a live GitHub suite, or null when none are configured.
class GitHubLiveConfig {
  final String repo;
  final String token;
  final String? repo2;

  const GitHubLiveConfig({
    required this.repo,
    required this.token,
    this.repo2,
  });

  /// Reads [environment] (default: this process'), or returns null when
  /// [githubTokenVar] or [webworkLiveVar] is unset.
  ///
  /// Two gates, for two different facts: the token says the suite *may* reach
  /// the account, and [webworkLiveVar] says it should do so *now* — the
  /// runner sets the second for its child, and a developer sets it by hand
  /// to run one suite directly. The repository has a workspace default and
  /// gates nothing.
  ///
  /// `woneprpc80` derives lock membership from this call, so every suite that
  /// gates here is also every suite the runner serialises and every suite
  /// this gate holds — one rule, three consequences.
  static GitHubLiveConfig? fromEnvironment({
    Map<String, String>? environment,
  }) {
    final env = environment ?? Platform.environment;
    if (!webworkLiveEnabled(env)) return null;
    final token = env[githubTokenVar];
    if (token == null || token.isEmpty) return null;
    final repo = env[githubRepoVar];
    final repo2 = env[githubRepo2Var];
    return GitHubLiveConfig(
      repo: (repo == null || repo.isEmpty) ? defaultGitHubTestRepo : repo,
      token: token,
      repo2: (repo2 == null || repo2.isEmpty) ? null : repo2,
    );
  }
}

/// The gates a live suite needs, as a sentence — "set X and Y to run Z".
///
/// A pure function rather than a string built at each call site, because two
/// packages register live skips now and a suite that is silently off is
/// indistinguishable from one that passed. If the two worded it differently, a
/// reader scanning a run for "skipped" would find one of them.
///
/// [tokenVar] is the credential variable that enables the suite — the shared
/// [githubTokenVar] for every suite but one, which reads its own.
String liveSkipTitle(
  String what, {
  List<String> extraVars = const [],
  String tokenVar = githubTokenVar,
}) =>
    'set ${[tokenVar, webworkLiveVar, ...extraVars].join(' and ')} '
    'to run $what';

/// Why a live suite did not run, for the reporter's `skip:` field.
///
/// [because] says what an extra gate is protecting against: a suite whose
/// second gate is unexplained gets switched on by whoever reads the name and
/// guesses.
String liveSkipReason({
  List<String> extraVars = const [],
  String? because,
  String tokenVar = githubTokenVar,
}) =>
    'set ${[tokenVar, webworkLiveVar, ...extraVars].join(' and ')}'
    // Only the shared token's suites work in the scratch repository; the one
    // with its own credential makes its repositories itself.
    '${tokenVar == githubTokenVar ? ' (and optionally $githubRepoVar, default '
        '$defaultGitHubTestRepo)' : ''} to enable'
    // Said here because the skip is where a developer meets the gate: the
    // runner sets it, and a direct `dart test` of one suite sets it by hand.
    ' — $webworkLiveVar is what tool/run_live_tests.dart sets for its child'
    '${because == null ? '' : '. $because'}';
