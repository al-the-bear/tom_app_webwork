/// Test support that more than one package needs.
///
/// A package's `test/` directory cannot be imported from another package, so
/// what two packages' suites share has to be in a `lib/`. This entry point
/// holds exactly that and nothing a product links: it is imported by tests,
/// and the default entry point does not reach it.
///
/// It holds [FakeGitHubServer], the in-memory GitHub the storage backend and
/// the D11 §6 Issues backend are tested against. A suite in a composition
/// root uses it to drive the shell over the Issues store with no network.
///
/// Add to it only what a second package's suite needs. A helper one package
/// uses stays in that package's `test/support/`.
library;

export 'src/testing/fake_github_server.dart';
