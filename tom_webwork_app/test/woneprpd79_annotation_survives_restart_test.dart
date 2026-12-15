/// woneprpd79 — an annotation written into a synced folder survives a
/// restart that came before any tick (D11 §7.4).
///
/// The controllers and the factories a desktop build has, over a real
/// folder. The first process writes a comment and ends with no tick run; the
/// second is built over the same folder and the same device medium.
library;

import 'package:tom_core_sync/tom_core_sync.dart';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:tom_core_storage/io.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_desktop/tom_webwork_desktop.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_test_support/roots.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const idRoot = 'd7900000-0000-4000-8000-000000000001';
const idText = 'd7900000-0000-4000-8000-000000000002';

/// A comment id is a UUID (D11 §1.2); the journal and both forms refuse
/// anything else on read.
const idComment = 'd7900000-0000-4000-8000-0000000000c1';

final t0 = DateTime.utc(2026, 9, 30, 9);
final key = Credentials(ProtectedValue.fromString('collaboration'));

/// One process of the desktop app, as far as annotations go.
class Process {
  Process(String folder, TomBundleMedium device, TomCollaborationForm form) {
    final keys = TomKdbxKeyProvider(defaultKey: key);
    scheduler = TomSyncScheduler();
    sync = WebworkSyncController(
      scheduler: scheduler,
      journal: TomMemoryCommitJournal(),
    );
    annotations = TomAnnotationController(
      scopeFor: webworkAnnotationScopeFor,
      settings: TomCollaborationSettings(forms: {folder: form}),
      sync: sync,
      createStore: webworkAnnotationStores(
        keys: keys,
        tokens: TomInMemoryTokenSource(const []),
        journalMedium: device,
        storageBackends: const [TomLocalFileSystemStorage()],
      ),
      syncUnits: webworkCollaborationSyncUnits(
        documents: WebworkDocumentStore(
          backends: const [TomLocalFileSystemStorage()],
          codecs: const [],
        ),
        keys: keys,
      ),
    );
  }

  late final TomSyncScheduler scheduler;
  late final WebworkSyncController sync;
  late final TomAnnotationController annotations;

  /// The process ends: nothing is flushed and no tick runs.
  Future<void> kill() async {
    annotations.dispose();
    sync.dispose();
    await scheduler.dispose();
  }
}

void main() {
  late Directory folder;
  late String locator;
  late TomMemoryBundleMedium device;

  setUp(() {
    folder = Directory(p.join(
      tomWorkspaceZtmp().path,
      'woneprpd79-app-${DateTime.now().microsecondsSinceEpoch}',
    ))
      ..createSync(recursive: true);
    locator = p.join(folder.path, 'handbook.webwork');
    device = TomMemoryBundleMedium();
  });

  tearDown(() {
    if (folder.existsSync()) folder.deleteSync(recursive: true);
  });

  for (final form in TomCollaborationForm.values) {
    test(
        'WONEPRPD79-A (${form.name}): written, the process killed before a '
        'tick, rebuilt: the comment is shown, and the first tick writes it '
        'to the folder [0930]', () async {
      final scope = TomAnnotationScope(names: webworkCollaborationNames, folder.path);
      final file = File(form.locatorIn(scope));

      final first = Process(folder.path, device, form);
      await first.annotations.retain(locator);
      final store = first.annotations.storeForScope(scope)!;
      expect(first.scheduler.engines, hasLength(1),
          reason: 'the folder is on the loop, so the store writes nothing');
      await store.addComment(
        idText,
        TomComment(
          id: idComment,
          created: t0,
          author: 'alexis',
          body: 'written before the first tick',
        ),
      );
      await store.flush();
      expect(file.existsSync(), isFalse);
      await first.kill();

      final second = Process(folder.path, device, form);
      addTearDown(second.kill);
      await second.annotations.retain(locator);
      final reopened = second.annotations.storeForScope(scope)!;
      expect(
        reopened.annotationsFor(idText).comments.single.body,
        'written before the first tick',
      );
      expect(file.existsSync(), isFalse);

      await second.scheduler.tick();

      expect(file.existsSync(), isTrue);
      final third = Process(folder.path, TomMemoryBundleMedium(), form);
      addTearDown(third.kill);
      await third.annotations.retain(locator);
      expect(
        third.annotations
            .storeForScope(scope)!
            .annotationsFor(idText)
            .comments
            .single
            .id,
        idComment,
        reason: 'a device with no queue of its own reads it from the folder',
      );
    });
  }
}
