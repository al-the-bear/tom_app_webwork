/// woneprpc64 — a folder-scoped controller over a **real folder**, feeding both
/// cross-cutting indexes from what is genuinely on disk.
///
/// `tom_webwork_core`'s WONEPRPC64 group proves the two sidecar forms round-trip
/// through a filesystem and that `WebworkTodoIndex` / `WebworkEventIndex` carry
/// disk-sourced entries. What it cannot prove is the join: that
/// `WebworkAnnotationController`, asked for a *document*, resolves the folder,
/// runs §4.1 discovery through the composition root's own factory, and hands
/// the store on in a state the indexes can read. Every part of that is correct
/// on its own in a suite that uses a fake store.
///
/// So this starts from a locator and a directory, and never builds a store.
///
/// The temp directory is the workspace's `ztmp`, never `/tmp`.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:tom_webwork_app/src/annotation_stores.dart';
import 'package:tom_webwork_app/src/app_settings.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_io.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

import 'package:tom_webwork_testkit/workspace_roots.dart';

const idRoot = 'c6400000-6666-4000-8000-000000000001';
const idTasks = 'c6400000-6666-4000-8000-000000000002';
const idTodo = 'c6400000-7777-4000-8000-000000000001';
const idAppointment = 'c6400000-8888-4000-8000-000000000001';

final t0 = DateTime.utc(2026, 9, 21, 9);

WebworkDocument document() {
  final doc = WebworkDocument(rootId: idRoot);
  doc.adoptSection(WebworkSection(
    id: idRoot,
    headline: 'Handbook',
    type: WebworkSectionType.container,
    created: t0,
    children: const [WebworkChild(ref: WebworkRef(sectionId: idTasks))],
  ));
  doc.adoptSection(WebworkSection(
    id: idTasks,
    headline: 'Open Tasks',
    type: WebworkSectionType.text,
    created: t0,
    content: {'text': 'base tasks'},
  ));
  return doc;
}

void main() {
  late Directory folder;
  late String locator;
  final key = Credentials(ProtectedValue.fromString('woneprpc64'));

  setUp(() async {
    folder = Directory(p.join(
      workspaceZtmp().path,
      'woneprpc64-app-${DateTime.now().microsecondsSinceEpoch}',
    ))
      ..createSync(recursive: true);
    // A real bundle document in the folder, so the controller is resolving a
    // locator that actually exists rather than a string.
    final dir = Directory(p.join(folder.path, 'handbook.webwork'))
      ..createSync(recursive: true);
    await WebworkBundleStore().saveToDirectory(document(), dir);
    locator = dir.path;
  });

  tearDown(() {
    if (folder.existsSync()) folder.deleteSync(recursive: true);
  });

  /// The controller a desktop build has: the root's own store factory over the
  /// app's settings container.
  ///
  /// The §4.2 **form** pin reaches the factory through `WebworkAppSettings`,
  /// not through the controller's own `settings` field — that one carries the
  /// §5 *backend* pin. Both are the same D3 §1.2 group and in the running app
  /// both come from the same container; a test that pinned only the
  /// controller's would set a form nothing reads, which is how this was found.
  WebworkAnnotationController controllerWith({
    WebworkCollaborationForm? form,
  }) {
    final settings = WebworkAppSettings(
      WebworkSettingsContainer(
        locator: p.join(folder.path, WebworkSettingsContainer.fileName),
        storage: const LocalFileSystemStorage(),
        keys: WebworkKeyProvider(defaultKey: key),
      ),
    );
    if (form != null) {
      settings.collaboration =
          WebworkCollaborationSettings(forms: {folder.path: form});
    }
    return WebworkAnnotationController(
      settings: settings.collaboration,
      createStore: webworkAnnotationStores(
        keys: WebworkKeyProvider(defaultKey: key),
        tokens: InMemoryTokenSource(const []),
        settings: () => settings,
        journalMedium: MemoryBundleMedium(),
        storageBackends: const [LocalFileSystemStorage()],
      ),
    );
  }

  /// Seeds one anchored todo and one §6.1 sidecar appointment through
  /// [controller], flushes them to disk, and closes the folder.
  Future<void> seedThroughController(
      WebworkAnnotationController controller) async {
    await controller.retain(locator);
    final store = controller.storeForScope(WebworkAnnotationScope(folder.path));
    expect(store, isNotNull);
    await store!.addTodo(
      idTasks,
      WebworkAnnotatedTodo(
        todo: WebworkTodo(
          id: idTodo,
          title: 'Check the folder',
          status: WebworkTodoStatus.inProgress,
        ),
        envelope: WebworkAnnotationEnvelope(created: t0, author: 'woneprpc64'),
      ),
    );
    await store.addAppointment(
      idTasks,
      WebworkAppointment(
        id: idAppointment,
        title: 'Review call',
        start: DateTime.utc(2026, 9, 22, 14),
        end: DateTime.utc(2026, 9, 22, 15),
      ),
    );
    await store.flush();
    await controller.release(locator);
    controller.dispose();
  }

  /// Opens the folder afresh and reads both indexes off the live store.
  Future<({WebworkTodoIndex todos, WebworkEventIndex events})> reopen(
    WebworkAnnotationController controller,
  ) async {
    await controller.retain(locator);
    final store = controller.storeForScope(WebworkAnnotationScope(folder.path));
    expect(store, isNotNull,
        reason: 'the folder holds a collaboration file; failing to open it '
            'would be reported as an error, not as an empty store');
    final sections =
        await WebworkBundleStore().loadFromDirectory(Directory(locator));
    return (
      todos: WebworkTodoIndex.build(
          sections: sections.sections.values.toList(), annotations: store),
      events: WebworkEventIndex.build(
          sections: sections.sections.values.toList(), annotations: store),
    );
  }

  test(
      'WONEPRPC64-10: a controller asked for a document resolves the folder, '
      'writes a plaintext sidecar, and feeds both indexes from it [0921]',
      () async {
    await seedThroughController(controllerWith());

    // On disk, in the form §4.2's third rule picks for a folder holding only a
    // bundle document.
    expect(
      File(p.join(folder.path, WebworkCollaborationFiles.yaml)).existsSync(),
      isTrue,
    );

    final second = controllerWith();
    addTearDown(second.dispose);
    final built = await reopen(second);

    expect(
      built.todos.entries
          .where((e) => e.source == WebworkIndexSource.collaboration)
          .single
          .payload
          .id,
      idTodo,
    );
    expect(
      built.events.entries
          .where((e) => e.source == WebworkIndexSource.collaboration)
          .single
          .payload
          .id,
      idAppointment,
    );
  });

  test(
      'WONEPRPC64-11: the same holds through the encrypted form, chosen by the '
      'settings pin [0921]', () async {
    // The §4.2 middle rule, driven from the group a user edits rather than
    // from a parameter a test passes: the folder holds no collaboration file
    // and no KDBX document, so only the pin can produce an encrypted sidecar.
    await seedThroughController(
        controllerWith(form: WebworkCollaborationForm.kdbx));

    expect(
      File(p.join(folder.path, WebworkCollaborationFiles.kdbx)).existsSync(),
      isTrue,
      reason: 'the pin is what chose this; §4.2 rule 3 would have said '
          'plaintext',
    );

    final second = controllerWith(form: WebworkCollaborationForm.kdbx);
    addTearDown(second.dispose);
    final built = await reopen(second);

    expect(
      built.todos.entries
          .where((e) => e.source == WebworkIndexSource.collaboration)
          .single
          .payload
          .title,
      'Check the folder',
    );
    expect(
      built.events.entries
          .where((e) => e.source == WebworkIndexSource.collaboration)
          .single
          .payload
          .title,
      'Review call',
    );
  });

  test(
      'WONEPRPC64-12: an existing file outranks the pin, so a changed setting '
      'never splits a folder in two [0921]', () async {
    await seedThroughController(controllerWith());

    // The user now pins the encrypted form. §4.2 rule 1 keeps the folder on
    // the file it has: the alternative is a second collaboration file beside
    // the first, with the annotations split and one of them silently ignored.
    final second = controllerWith(form: WebworkCollaborationForm.kdbx);
    addTearDown(second.dispose);
    final built = await reopen(second);

    expect(
      File(p.join(folder.path, WebworkCollaborationFiles.kdbx)).existsSync(),
      isFalse,
    );
    expect(
      built.todos.entries
          .where((e) => e.source == WebworkIndexSource.collaboration)
          .single
          .payload
          .id,
      idTodo,
      reason: 'and the annotations are still the ones that were written',
    );
  });
}
