/// wonecmpb25 — the browser root's git tier (D3 §2.5, §5): a git repository
/// on a server is offered beside GitHub, `github.com` is refused there with
/// the row that does reach it, and a repository on this computer is refused
/// because a page has none to open.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_web/src/repository_actions.dart';

void main() {
  test('WONECMPB25-W1: GitHub\'s git endpoints are refused, naming the GitHub '
      'row; another server is tried', () {
    expect(
      webworkBrowserGitProblem(Uri.parse('https://github.com/o/r.git')),
      contains('A GitHub repository'),
    );
    expect(
      webworkBrowserGitProblem(Uri.parse('https://gist.github.com/x.git')),
      isNotNull,
    );
    expect(
      webworkBrowserGitProblem(Uri.parse('https://git.example.org/r.git')),
      isNull,
    );
    expect(
      webworkBrowserGitProblem(Uri.parse('file:///Users/me/notes/')),
      contains('this computer'),
    );
  });

  test('WONECMPB25-W2: the browser offers GitHub and a git repository on a '
      'server, and nothing on this computer', () {
    final keys = WebworkKeyController(
      provider: TomMemoryKeyRegistry(),
      store: TomInMemoryKeyStore(),
    );
    final app = WebworkAppState(
      workspace: WebworkWorkspaceController(),
      lifecycle: WebworkLifecycleController(keys: keys, backends: const []),
      keys: keys,
    );
    addTearDown(app.dispose);
    final actions = WebworkRepositoryActions(app);
    expect(actions.steps.tiers, [
      WebworkStorageTier.gitHub,
      WebworkStorageTier.git,
    ]);
    expect(actions.steps.local, isNull);
  });
}
