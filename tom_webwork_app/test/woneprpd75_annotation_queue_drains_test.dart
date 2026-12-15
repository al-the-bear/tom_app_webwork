/// woneprpd75 — an annotation written offline reaches the service once it
/// can, with nobody asking.
///
/// A folder whose annotations are issues has no container for the D28 loop
/// to converge, so it used to join nothing. Its D11 §7.3 queue is now a
/// member of the loop. Driven over `FakeGitHubServer`, through the
/// controllers a root builds.
library;

import 'package:tom_core_sync/tom_core_sync.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:tom_core_storage/settings.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_github_api/tom_github_api.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_github.dart';
import 'package:tom_github_api/testing.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const slug = 'acme/handbook';
const folder = 'github:$slug/notes';
const locator = '$folder/handbook.webwork.kdbx';
const idText = 'd7500000-0000-4000-8000-000000000002';

/// A comment id is a UUID (D11 §1.2); the queue refuses anything else on
/// read, so a write that has to survive a restart needs one.
const idC1 = 'd7500000-0000-4000-8000-0000000000c1';
const scope = TomAnnotationScope(names: webworkCollaborationNames, folder);

final t0 = DateTime.utc(2026, 9, 30, 9);

class SwitchableClient extends http.BaseClient {
  SwitchableClient(this.inner);

  final http.Client inner;
  bool offline = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) => offline
      ? Future.error(
          http.ClientException('the network is unreachable', request.url))
      : inner.send(request);
}

TomComment comment(String id, String body) =>
    TomComment(id: id, created: t0, author: 'fake-user', body: body);

/// One process: a loop, and an annotation controller that is on it.
class Device {
  Device(FakeGitHubServer server, this.network, TomBundleMedium journals) {
    scheduler = TomSyncScheduler();
    sync = WebworkSyncController(
      scheduler: scheduler,
      journal: TomMemoryCommitJournal(),
    );
    annotations = TomAnnotationController(
      scopeFor: webworkAnnotationScopeFor,
      settings: TomCollaborationSettings(
        backends: {folder: TomAnnotationBackend.githubIssues},
      ),
      identity: TomIdentity(authorId: 'fake-user', displayName: 'Fake'),
      sync: sync,
      createStore: (scope, backend, form) => TomAnnotationStoreResult(
        TomGitHubIssueAnnotationStore(
          client: GitHubApiClient(
            token: 'test-token',
            httpClient: network,
            baseUrl: FakeGitHubServer.baseUrl,
            retryPolicy: GitHubRetryPolicy.none,
            minMutativeInterval: Duration.zero,
          ),
          owner: 'acme',
          repo: 'handbook',
          scope: scope,
          journal: TomMediumAnnotationJournal(
            medium: journals,
            path: TomMediumAnnotationJournal.pathFor(scope),
          ),
          listConsistencyWindow: Duration.zero,
        ),
      ),
    );
  }

  final SwitchableClient network;
  late final TomSyncScheduler scheduler;
  late final WebworkSyncController sync;
  late final TomAnnotationController annotations;

  TomAnnotationStore get store => annotations.storeForScope(scope)!;

  Future<void> quit() async {
    annotations.dispose();
    sync.dispose();
    await scheduler.dispose();
  }
}

List<String> commentsOn(FakeGitHubServer server) => [
      for (final issue in server.repo(slug).issues.values)
        for (final comment in issue.comments) comment.body,
    ];

void main() {
  test(
      'WONEPRPD75-A1: written offline, delivered by the next tick after the '
      'network returns, in one session [0930]', () async {
    final server = FakeGitHubServer()..repo(slug);
    final network = SwitchableClient(server.client);
    final device = Device(server, network, TomMemoryBundleMedium());
    addTearDown(device.quit);
    await device.annotations.retain(locator);
    expect(device.scheduler.retries, hasLength(1));

    network.offline = true;
    await device.store.addComment(idText, comment(idC1, 'on a train'));
    await device.store.flush();
    expect(device.annotations.offlineFailureCount, 1);
    expect(commentsOn(server), isEmpty);

    // Still offline: the tick tries, and the queue is where it was.
    await device.scheduler.tick();
    expect(device.annotations.offlineFailureCount, 1);
    expect(device.annotations.errors, isEmpty,
        reason: 'being offline is not a refusal');

    network.offline = false;
    await device.scheduler.tick();

    expect(device.annotations.offlineFailureCount, 0);
    expect(commentsOn(server).single, contains('on a train'));
  });

  test(
      'WONEPRPD75-A2: written offline, the application quit, opened again '
      'with the network back: delivered by the first tick [0930]', () async {
    final server = FakeGitHubServer()..repo(slug);
    final journals = TomMemoryBundleMedium();
    final network = SwitchableClient(server.client);

    final before = Device(server, network, journals);
    await before.annotations.retain(locator);
    network.offline = true;
    await before.store.addComment(idText, comment(idC1, 'before quitting'));
    await before.store.flush();
    await before.quit();
    expect(commentsOn(server), isEmpty);

    network.offline = false;
    final after = Device(server, network, journals);
    addTearDown(after.quit);
    await after.annotations.retain(locator);
    // The open reports the queue and does not deliver it (D11 §7.3).
    expect(after.annotations.offlineFailureCount, 1);
    expect(commentsOn(server), isEmpty);

    await after.scheduler.tick();

    expect(after.annotations.offlineFailureCount, 0);
    expect(commentsOn(server).single, contains('before quitting'));
  });

  test(
      'WONEPRPD75-A3: the folder leaves the loop when its last document '
      'closes [0930]', () async {
    final server = FakeGitHubServer()..repo(slug);
    final device =
        Device(server, SwitchableClient(server.client), TomMemoryBundleMedium());
    addTearDown(device.quit);
    await device.annotations.retain(locator);
    expect(device.scheduler.retries, hasLength(1));

    await device.annotations.release(locator);

    expect(device.scheduler.retries, isEmpty);
  });

  test(
      'WONEPRPD75-A4: a folder opened while the service cannot be reached '
      'does not open, and joins nothing [0930]', () async {
    // The limit that stays (D11 §5): a failed open yields no store, so a
    // queue written in an earlier session waits for an open that succeeds.
    final server = FakeGitHubServer()..repo(slug);
    final network = SwitchableClient(server.client)..offline = true;
    final device = Device(server, network, TomMemoryBundleMedium());
    addTearDown(device.quit);

    await device.annotations.retain(locator);

    expect(device.annotations.storeForScope(scope), isNull);
    expect(device.annotations.errors, hasLength(1));
    expect(device.scheduler.retries, isEmpty);
  });
}
