/// wonecmpc11 — the desktop root's git tier (D3 §2.5), live.
///
/// The storage contract already holds `TomGitStorage` against GitHub and a
/// Gitea; this holds what the desktop root builds on it. Each device is the
/// desktop host's storage tier set (`webworkDesktopStorageTiers`, a token by
/// host from the tokens group) under a document store and the D28 sync
/// engine, and the scenario is the one a user lives: create a document in a
/// repository, open it on a second device, change it there, take the change
/// in on a sync pass, change it back, open it again.
///
/// Two servers: the scratch GitHub repository over git's smart HTTP (not the
/// GitHub REST tier — the same repository, through git), on a branch of its
/// own deleted afterwards; and a Gitea in Docker. Both are switched on by
/// `TOM_LIVE` (package:tom_test_support's live contract) — GitHub with its
/// credential, Gitea with Docker — so `tool/run_live_tests.dart` in
/// tom_webwork_core is what runs them.
@Timeout(Duration(minutes: 8))
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_core_sync/tom_core_sync.dart';
import 'package:tom_git/tom_git.dart';
import 'package:tom_test_support/gitea.dart';
import 'package:tom_test_support/github_live.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_desktop/tom_webwork_desktop.dart';

const _root = 'b0000000-0000-4000-8000-000000000001';
const _section = 'b0000000-0000-4000-8000-000000000002';

String _stamp() =>
    DateTime.now().toUtc().toIso8601String().replaceAll(RegExp(r'[^0-9]'), '');

/// One device: the desktop tiers, a document store over them.
WebworkDocumentStore _device(TomToken token) {
  final tiers = webworkDesktopStorageTiers(
    tokens: TomInMemoryTokenSource([token]),
    secrets: TomInMemorySecretStore(),
    committer: () =>
        const TomIdentity(displayName: 'Webwork live', authorId: 'wonecmpc11'),
  );
  final store = WebworkDocumentStore(backends: tiers.backends);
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

/// The scenario at [locator], two devices, both holding [token].
Future<void> _scenario(String locator, TomToken token) async {
  final a = _device(token);
  final b = _device(token);

  // A creates the document in the repository and holds it open.
  await a.create(locator, _document());
  final openA = await a.open(locator);
  final unit = WebworkDocumentSyncUnit(store: a, open: openA);
  final engine = TomSyncEngine(unit: unit, journal: TomMemoryCommitJournal());
  addTearDown(engine.dispose);

  // B opens it and changes it.
  final openB = await b.open(locator);
  expect(openB.document.sections[_section]!.headline, 'Goals');
  openB.document.updateHeadline(_section, 'Goals, from B');
  await b.save(openB);

  // A takes the change in on a sync pass.
  final pulled = await engine.syncNow();
  expect(pulled.state, TomSyncState.clean);
  expect(openA.document.sections[_section]!.headline, 'Goals, from B');

  // A changes it back; the sync pass publishes; B sees it on a fresh open.
  openA.document.updateHeadline(_section, 'Goals, from A');
  expect((await engine.syncNow()).state, TomSyncState.clean);
  final again = await _device(token).open(locator);
  expect(again.document.sections[_section]!.headline, 'Goals, from A');
}

void main() {
  final live = Platform.environment['TOM_LIVE'] != null;

  group('the desktop git tier against GitHub over git', () {
    final config = TomGitHubLiveConfig.fromEnvironment();
    if (config == null) {
      test(
        'WONECMPC11-D1',
        () {},
        skip: tomLiveSkipTitle('the desktop git-tier GitHub suite'),
      );
      return;
    }
    final url = Uri.parse('https://github.com/${config.repo}.git');
    final branch = 'webwork-git-tier/${_stamp()}';
    tearDownAll(() async {
      final remote = GitHttpRemote(
        url,
        credentials: (_) async => GitCredentials.token(config.token),
      );
      try {
        final tip = (await remote.listRefs()).refs['refs/heads/$branch'];
        if (tip != null) {
          await GitRepository.memory().deleteRemoteBranch(
            remote,
            branch,
            remoteTip: tip,
          );
        }
      } finally {
        remote.close();
      }
    });

    test('WONECMPC11-D1: create, open elsewhere, change, sync, change back '
        '— in the scratch repository through git', () async {
      await _scenario(
        'git:$url#$branch::wonecmpc11/Plan.webwork',
        TomToken(host: 'github.com', secret: config.token),
      );
    });
  });

  group('the desktop git tier against Gitea', () {
    if (!live) {
      test(
        'WONECMPC11-D2',
        () {},
        skip: 'TOM_LIVE is not set: the Gitea suite starts a Docker container',
      );
      return;
    }
    TomGiteaServer? gitea;
    setUpAll(() async {
      if (await TomGiteaServer.available()) {
        gitea = await TomGiteaServer.start();
      }
    });
    tearDownAll(() async => gitea?.stop());

    test('WONECMPC11-D2: create, open elsewhere, change, sync, change back '
        '— in a Gitea repository', () async {
      final server = gitea;
      if (server == null) {
        markTestSkipped('docker does not answer: the Gitea suite needs it');
        return;
      }
      await _scenario(
        'git:${server.repositoryUrl}::wonecmpc11/Plan.webwork',
        TomToken(
          host: server.repositoryUrl.host,
          account: server.user,
          secret: server.token,
        ),
      );
    });
  });
}
