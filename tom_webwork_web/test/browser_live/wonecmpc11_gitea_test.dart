/// wonecmpc11 — the browser root's git tier against a real git server.
///
/// Run by `test/wonecmpc11_browser_git_live_test.dart`, which starts a Gitea in
/// Docker and passes its address here as `--dart-define`s — a page cannot start
/// a server. Without them every case is skipped with that reason, so this file
/// is inert under an ordinary `flutter test --platform chrome`.
///
/// `WEBWORK_GITEA_CORS` says which server it is: `on`, Gitea behind a proxy
/// that sends the CORS headers a page needs, where the scenario must work as
/// the browser root builds it; `off`, Gitea itself, which sends none on git's
/// endpoints, where it must fail and the sentence a user would read must say
/// why.
@TestOn('browser')
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_storage/git.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_core_sync/tom_core_sync.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

const _url = String.fromEnvironment('WEBWORK_GITEA_URL');
const _user = String.fromEnvironment('WEBWORK_GITEA_USER');
const _token = String.fromEnvironment('WEBWORK_GITEA_TOKEN');
const _cors = String.fromEnvironment('WEBWORK_GITEA_CORS');

const _root = 'c0000000-0000-4000-8000-000000000001';
const _section = 'c0000000-0000-4000-8000-000000000002';

/// One device as the browser root builds it: git through clones in memory.
WebworkDocumentStore _device() {
  final host = Uri.parse(_url).host;
  final store = WebworkDocumentStore(
    backends: [
      TomGitStorage(
        openClone: tomGitMemoryClones(),
        tokens: TomInMemoryTokenSource([
          TomToken(host: host, account: _user, secret: _token),
        ]),
        committer: () => (name: 'Webwork live', email: ''),
        commitMessagePrefix: webworkCommitMessagePrefix,
      ),
    ],
  );
  addTearDown(store.close);
  return store;
}

WebworkDocument _document() => WebworkDocument.of(
  rootId: _root,
  sections: [
    WebworkSection(
      id: _root,
      headline: 'Plan',
      type: WebworkSectionType.container,
      children: const [WebworkChild(ref: WebworkRef(sectionId: _section))],
    ),
    WebworkSection(
      id: _section,
      headline: 'Goals',
      type: WebworkSectionType.text,
    ),
  ],
);

String get _locator =>
    'git:$_url::wonecmpc11-browser/${DateTime.now().millisecondsSinceEpoch}/'
    'Plan.webwork';

void main() {
  const skip = _url == ''
      ? 'run by test/wonecmpc11_browser_git_live_test.dart, which starts the '
            'server and passes its address'
      : null;

  test('WONECMPC11-B1: a git server that allows a page works from the browser: '
      'create, open elsewhere, change, sync', () async {
    final locator = _locator;
    final a = _device();
    await a.create(locator, _document());
    final openA = await a.open(locator);
    final engine = TomSyncEngine(
      unit: WebworkDocumentSyncUnit(store: a, open: openA),
      journal: TomMemoryCommitJournal(),
    );
    addTearDown(engine.dispose);

    final b = _device();
    final openB = await b.open(locator);
    openB.document.updateHeadline(_section, 'Goals, from B');
    await b.save(openB);

    expect((await engine.syncNow()).state, TomSyncState.clean);
    expect(openA.document.sections[_section]!.headline, 'Goals, from B');
  }, skip: skip ?? (_cors != 'on' ? 'this run is the CORS-off server' : null));

  test(
    'WONECMPC11-B2: a git server that sends no CORS headers fails, and the '
    'sentence says the server does not allow requests from a web page',
    () async {
      Object? failure;
      try {
        await _device().create(_locator, _document());
      } on Object catch (e) {
        failure = e;
      }
      expect(failure, isA<TomUnreachableException>());
      final sentence = (failure! as TomUnreachableException).message;
      // ignore: avoid_print
      print('wonecmpc11 CORS-off sentence: $sentence');
      expect(sentence, contains(Uri.parse(_url).host));
      expect(sentence, contains('does not allow requests from a web page'));
    },
    skip: skip ?? (_cors != 'off' ? 'this run is the CORS-on server' : null),
  );
}
