/// A parsed `github:` document locator (D3 §2.2).
///
/// ```text
/// github:<owner>/<repo>[@<branch>]/<path>
/// ```
///
/// The branch is optional and defaults to [defaultBranch]. The path is the
/// document's location inside the repository — a file for the single-file
/// serializations, a directory for a YAML bundle.
class WebworkGitHubLocator {
  static const scheme = 'github:';
  static const defaultBranch = 'main';

  final String owner;
  final String repo;
  final String branch;

  /// Repository-relative, `/`-separated, no leading or trailing slash.
  final String path;

  const WebworkGitHubLocator({
    required this.owner,
    required this.repo,
    required this.path,
    this.branch = defaultBranch,
  });

  static bool matches(String locator) => locator.startsWith(scheme);

  static WebworkGitHubLocator parse(String locator) {
    if (!matches(locator)) {
      throw FormatException('Not a GitHub locator: "$locator"', locator);
    }
    final rest = locator.substring(scheme.length);
    final segments = rest.split('/');
    if (segments.length < 3 || segments[0].isEmpty || segments[1].isEmpty) {
      throw FormatException(
        'GitHub locator must be '
        '"$scheme<owner>/<repo>[@<branch>]/<path>": "$locator"',
        locator,
      );
    }
    final owner = segments[0];
    // The branch rides on the repo segment because a branch name may itself
    // contain slashes only after that point — `repo@feature/x` would be
    // ambiguous, so branches with slashes are not addressable here.
    final repoAndBranch = segments[1];
    final at = repoAndBranch.indexOf('@');
    final repo = at < 0 ? repoAndBranch : repoAndBranch.substring(0, at);
    final branch =
        at < 0 ? defaultBranch : repoAndBranch.substring(at + 1);
    if (repo.isEmpty || branch.isEmpty) {
      throw FormatException('GitHub locator has an empty repo or branch: '
          '"$locator"', locator);
    }
    final path = segments.sublist(2).join('/');
    if (path.isEmpty) {
      throw FormatException(
        'GitHub locator has no document path: "$locator"',
        locator,
      );
    }
    return WebworkGitHubLocator(
      owner: owner,
      repo: repo,
      branch: branch,
      path: path,
    );
  }

  /// `heads/<branch>` — the git ref name, without the `refs/` prefix the API
  /// wants in some places and not others.
  String get refName => 'heads/$branch';

  /// Identifies the repository *and branch*, which is the unit a head check
  /// can be batched over: every document on one branch resolves from a single
  /// tree read.
  String get repoKey => '$owner/$repo@$branch';

  /// Rebuilds the locator string. Round-trips [parse].
  @override
  String toString() => '$scheme$owner/$repo'
      '${branch == defaultBranch ? '' : '@$branch'}/$path';

  @override
  bool operator ==(Object other) =>
      other is WebworkGitHubLocator &&
      other.owner == owner &&
      other.repo == repo &&
      other.branch == branch &&
      other.path == path;

  @override
  int get hashCode => Object.hash(owner, repo, branch, path);
}
