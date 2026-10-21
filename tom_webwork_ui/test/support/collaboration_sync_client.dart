/// Two-device fixture for the D11 collaboration container on the D28 loop.
///
/// Shared by the wiring test (`woneprpc65`) and the resolution test
/// (`woneprpc139`): each device has its own storage view onto one
/// [TomMemoryRemote], its own scheduler, sync controller and annotation
/// controller, and a [CountingAnnotationStore] that records whether it ever
/// wrote — the observable for D11 §9 criterion 17's one writer per container.
library;

import 'package:tom_core_sync/tom_core_sync.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

import 'package:tom_core_storage/testing.dart';

/// The real [WebworkAnnotationStoreBase] over a medium of its own.
///
/// A medium rather than the remote, and that is the point rather than a
/// shortcut: once the folder is on the loop the store must not write at all, so
/// where its own persistence *would* have gone is irrelevant — and making it a
/// different place is what lets [CountingAnnotationStore.persists] prove it
/// never went there.
final class CountingAnnotationStore extends WebworkAnnotationStoreBase {
  CountingAnnotationStore(this.scope);

  @override
  final WebworkAnnotationScope scope;

  int persists = 0;

  @override
  Future<void> loadAll() async {}

  @override
  Future<void> persist(Set<String> sections) async => persists++;

  @override
  Future<void> retireSource() async {}
}

/// One device: its own storage view onto the shared remote, its own scheduler,
/// its own controllers.
class CollaborationSyncClient {
  final TomMemoryStorage storage;
  late final TomSyncScheduler scheduler;
  late final WebworkSyncController sync;
  late final WebworkAnnotationController annotations;
  final Map<WebworkAnnotationScope, CountingAnnotationStore> stores = {};

  /// Set to refuse the sidecar backend, so a folder resolves to Issues.
  bool issuesOnly = false;

  CollaborationSyncClient(TomMemoryRemote remote) : storage = TomMemoryStorage(remote) {
    scheduler = TomSyncScheduler();
    sync = WebworkSyncController(
      scheduler: scheduler,
      journal: TomMemoryCommitJournal(),
      documentStore: WebworkDocumentStore(backends: [storage]),
    );
    annotations = WebworkAnnotationController(
      settings: WebworkCollaborationSettings(),
      sync: sync,
      createStore: (scope, backend, form) {
        final store = stores.putIfAbsent(scope, () => CountingAnnotationStore(scope));
        return WebworkAnnotationStoreResult(
          store,
          container: backend == WebworkAnnotationBackend.githubIssues
              ? null
              : WebworkCollaborationChoice(
                  form: WebworkCollaborationForm.yaml,
                  discovery: WebworkCollaborationDiscovery(
                    scope: scope,
                    present: const {},
                  ),
                ),
        );
      },
      syncUnits: (scope, store, form) => WebworkCollaborationSyncUnit(
        annotations: store as WebworkAnnotationStoreBase,
        storage: storage,
        folder: scope.folder,
      ),
    );
  }

  /// The plaintext collaboration container of [folder].
  String sidecarIn(String folder) =>
      WebworkCollaborationForm.yaml.locatorIn(folder);

  CountingAnnotationStore storeFor(String folder) =>
      stores[WebworkAnnotationScope(folder)]!;

  bool _disposed = false;

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    annotations.dispose();
    // A microtask, because the controller's own teardown untracks each folder
    // through a `Future` it cannot await — `ChangeNotifier.dispose` is
    // synchronous. Letting it land before the sync controller goes is what a
    // composition root does by disposing in this order.
    await Future<void>.delayed(Duration.zero);
    sync.dispose();
    await scheduler.dispose();
  }
}
