# tom_webwork_testkit

Test support that more than one Webwork package needs.

License: GPL-3.0-or-later.
Quest context: `_ai/quests/webwork/` (D11 §6, D28 §4; testing).

A Dart package's `test/` directory cannot be imported from another package.
Two packages' suites that need the same helper therefore either keep a copy
each, or reach across by a relative path that breaks when either tree moves.
This package is the third way: the helper is in a `lib/`, and every package
whose suite uses it names this package as a **dev dependency**.

Nothing a product links depends on it. `tool/package_seams.dart` in
`tom_webwork_core` fails a `dependencies:` entry naming it, a `lib/` file
importing it, and a test reaching into another package's `test/` tree.

## What is here

| Library | What it is |
| --- | --- |
| `fake_ai_run.dart` | `fakeAiRun`: the D13 §12.3 run of a fake AI provider, built from the text it answers — the prelude, the text deltas, a failure as the port reports one, the end — so every fake provider gives the shape the port promises. |
| `fake_github_server.dart` | `FakeGitHubServer`: an in-memory GitHub, git data and issues. It hashes objects as git does, refuses to move a branch that moved, drops labels on a transfer, and can lag its issue index, because a fake that left those out would let a broken design pass. |
| `memory_remote.dart` | `MemoryRemote` and `MemoryStorage`: a storage backend with a head, in memory, for the sync loop's suites. |
| `github_live_config.dart` | `GitHubLiveConfig`: which environment variables name the credential of a live suite, what a wide classic token is refused for, and what a skipped suite says. One definition, so that a rule is not enforced in one package and absent in another. A live suite runs only on **two** variables — `GITHUB_TEST_TOKEN` (may reach the account) and `WEBWORK_LIVE` (should do so now), the second set by `tool/run_live_tests.dart` for its child — so a credentialed `dart test` skips every live suite at once. `GitHubCredentialClass` is the policy over `tom_github_api`'s own `GitHubCredential` (the token's class and scopes, read by the client), never a second reading of the headers. |
| `dart_cli.dart` | `webworkDartCli`, `requireWebworkDartCli`: the Dart CLI a test may spawn, located rather than taken from the runner. Under `flutter test` the runner is `flutter_tester`, which either never exits or answers wrongly; a test gets something named `dart`, or a failure naming the runner. |
| `script_editor_summaries.dart` | `staleWebworkScriptSummaries`: rebuilds a composition root's D33 §3.2 script-editor bundles with the bundler and answers the committed files that differ — the regeneration obligation both roots' suites hold, since this project runs no CI. |
| `golden_fonts.dart` | `goldenEmojiFontFile`: Google's monochrome Noto Emoji (SIL Open Font License 1.1, `lib/fonts/OFL.txt` beside it), which the golden harness registers so an emoji is drawn rather than boxed. Resolved through the running package's `.dart_tool/package_config.json`, since the Flutter test runner cannot resolve a package URI. It has one user today, `tom_webwork_app`'s goldens, and is here by decision (wonetestb21) so that a font file of test support sits with the rest of it, never in a product package's tree. |
| `workspace_roots.dart` | `findWebworkRepoRoot`, `findWorkspaceRoot`, `workspaceZtmp`: the repository and the workspace, found by landmark from any depth. |

## What is deliberately not here

- **Anything one package uses.** A helper with one user stays in that
  package's `test/support/` — except the golden emoji font, see above.
- **Anything that names `package:test`.** A Flutter package tests with
  `flutter_test`, which pins its own version of the test API. What registers
  a test, such as core's `registerLiveSkip`, stays with the suite that calls
  it.
- **Anything of the product.** This package implements the storage port and
  names nothing else of Webwork's.

## Adding a helper

Move it here when a second package's suite needs it, as a library of its own
under `lib/`, and export it from `tom_webwork_testkit.dart`. Add the package
to the `dev_dependencies:` of the package that now uses it.

## Entry points

Each helper is a library, and a suite imports the one it uses:

- `package:tom_webwork_testkit/fake_github_server.dart` — pulls in `http` and
  `crypto`.
- `package:tom_webwork_testkit/memory_remote.dart` — pulls in
  `tom_webwork_core`.
- `package:tom_webwork_testkit/github_live_config.dart` — `dart:io` only.
- `package:tom_webwork_testkit/workspace_roots.dart` — `dart:io` and `path`.
- `package:tom_webwork_testkit/dart_cli.dart` — `dart:io` and `path`.
- `package:tom_webwork_testkit/script_editor_summaries.dart` — `dart:io`, `path`, and a Dart CLI it spawns.
- `package:tom_webwork_testkit/tom_webwork_testkit.dart` — all six.

## Example

```dart
import 'package:http/http.dart' as http;
import 'package:tom_webwork_testkit/fake_github_server.dart';

Future<void> main() async {
  // A repository that exists, on a server that is not there.
  final server = FakeGitHubServer()..repo('acme/handbook');

  // The client a store or a storage backend is handed in place of a real one.
  final http.Client client = server.client;
  final response = await client.get(
    Uri.parse('${FakeGitHubServer.baseUrl}/repos/acme/handbook/issues'),
  );

  print('${response.statusCode} ${response.body}');
  print(server.repo('acme/handbook').issues.length);
}
```

The compiled form is `example/readme_example.dart`.

Status: 0.1.0 — green under `dart test`, with no network and no credential.
