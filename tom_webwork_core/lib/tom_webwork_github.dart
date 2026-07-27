/// Webwork documents stored directly in a GitHub repository (D3 §2.3).
///
/// A separate entry point because it is the only one that pulls in
/// `tom_github_api` and an HTTP stack: a consumer that only ever opens local
/// files never links any of it.
library;

export 'src/github/github_locator.dart';
export 'src/github/github_storage.dart';
export 'src/storage/token_source.dart';
