/// Webwork over a GitHub repository: documents stored directly in a repo
/// (D3 §2.3) and annotations carried as issue threads (D11 §6).
///
/// A separate entry point because it is the only one that pulls in
/// `tom_github_api` and an HTTP stack: a consumer that only ever opens local
/// files never links any of it.
library;

export 'src/github/github_issue_store.dart';
export 'src/github/github_locator.dart';
export 'src/github/github_storage.dart';
export 'src/storage/token_source.dart';
