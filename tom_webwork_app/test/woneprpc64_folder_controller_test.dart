/// woneprpc64 — a folder-scoped controller over a **real folder**, feeding both
/// cross-cutting indexes from what is genuinely on disk.
///
/// `tom_webwork_core`'s WONEPRPC64 group proves the two sidecar forms
/// round-trip through a filesystem and that `WebworkItemIndex` /
/// `WebworkEventIndex` carry disk-sourced entries. What it cannot prove is the
/// join: that `TomAnnotationController`, asked for a *document*, resolves the
/// folder, runs D11 §4.1 discovery through the composition root's own factory,
/// and hands the store on in a state the indexes can read. Every part of that
/// is correct on its own in a suite that uses a fake store.
///
/// So this starts from a locator and a directory, and never builds a store.
///
/// The temp directory is the workspace's `ztmp`, never `/tmp`.
library;

import 'dart:io';

import 'package:tom_calendar_model/tom_calendar_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:tom_core_storage/io.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_desktop/tom_webwork_desktop.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

import 'package:tom_test_support/roots.dart';
import 'package:tom_todo_model/tom_todo_model.dart';

const idRoot = 'c6400000-6666-4000-8000-000000000001';
const idTasks = 'c6400000-6666-4000-8000-000000000002';
const idTodo = 'c6400000-7777-4000-8000-000000000001';
const idAppointment = 'c6400000-8888-4000-8000-000000000001';

final t0 = DateTime.utc(2026, 9, 21, 9);

WebworkDocument document() {
  final doc = WebworkDocument.of(
    rootId: idRoot,
    sections: [
      WebworkSection(
        id: idRoot,
        headline: 'Handbook',
        type: WebworkBodyKind.container,
        created: t0,
        children: const [WebworkChild(ref: WebworkRef(sectionId: idTasks))],
      ),
      WebworkSection(
        id: idTasks,
        headline: 'Open Tasks',
        type: WebworkBodyKind.richtext,
        created: t0,
        content: {'text': 'base tasks'},
      ),
    ],
  );
  return doc;
}

void main() {
  late Directory folder;
  late String locator;
  final key = Credentials(ProtectedValue.fromString('woneprpc64'));

  setUp(() async {
    folder = Directory(
      p.join(
        tomWorkspaceZtmp().path,
        'woneprpc64-app-${DateTime.now().microsecondsSinceEpoch}',
      ),
    )..createSync(recursive: true);
    // A real bundle document in the folder, so the controller is resolving a
    // locator that actually exists rather than a string.
    final dir = Directory(p.join(folder.path, 'handbook.webwork'))
      ..createSync(recursive: true);
    await WebworkBundleStore().save(document(), TomDirectoryBundleMedium(dir));
    locator = dir.path;
  });

  tearDown(() {
    if (folder.existsSync()) folder.deleteSync(recursive: true);
  });

  /// The controller a desktop build has: the root's own store factory.
  ///
  /// The `collaboration` group has one reader, the controller, which hands the
  /// factory the D11 §4.2 form it asks for as it hands it the D11 §5 backend. A
  /// form pinned on the controller is therefore the form the folder gets, with
  /// no second settings object to keep in step.
  TomAnnotationController controllerWith({TomCollaborationForm? form}) {
    return TomAnnotationController(
      scopeFor: webworkAnnotationScopeFor,
      settings: TomCollaborationSettings(forms: {folder.path: ?form}),
      createStore: webworkAnnotationStores(
        keys: TomKdbxKeyProvider(defaultKey: key),
        tokens: TomInMemoryTokenSource(const []),
        journalMedium: TomMemoryBundleMedium(),
        storageBackends: const [TomLocalFileSystemStorage()],
      ),
    );
  }

  /// Seeds one anchored todo and one sidecar appointment (the Webwork strategy,
  /// section 6.1) through [controller], flushes them to disk, and closes the
  /// folder.
  Future<void> seedThroughController(TomAnnotationController controller) async {
    await controller.retain(locator);
    final store = controller.storeForScope(
      TomAnnotationScope(names: webworkCollaborationNames, folder.path),
    );
    expect(store, isNotNull);
    await store!.addTodo(
      idTasks,
      TomAnnotatedTodo(
        item: TomItem(
          id: idTodo,
          headline: 'Check the folder',
          status: TomTodoStatus.inProgress,
          created: t0,
          author: 'woneprpc64',
        ),
      ),
    );
    await store.addAppointment(
      idTasks,
      CalendarAppointment(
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
  Future<({WebworkItemIndex todos, WebworkEventIndex events})> reopen(
    TomAnnotationController controller,
  ) async {
    await controller.retain(locator);
    final store = controller.storeForScope(
      TomAnnotationScope(names: webworkCollaborationNames, folder.path),
    );
    expect(
      store,
      isNotNull,
      reason:
          'the folder holds a collaboration file; failing to open it '
          'would be reported as an error, not as an empty store',
    );
    final sections = await WebworkBundleStore().load(
      TomDirectoryBundleMedium(Directory(locator)),
    );
    return (
      todos: WebworkItemIndex.build(
        sections: sections.sections.values.toList(),
        annotations: store,
      ),
      events: WebworkEventIndex.build(
        sections: sections.sections.values.toList(),
        annotations: store,
      ),
    );
  }

  test(
    'WONEPRPC64-10: a controller asked for a document resolves the folder, '
    'writes a plaintext sidecar, and feeds both indexes from it [0921]',
    () async {
      await seedThroughController(controllerWith());

      // On disk, in the form D11 §4.2's third rule picks for a folder holding
      // only a bundle document.
      expect(
        File(p.join(folder.path, webworkCollaborationNames.yaml)).existsSync(),
        isTrue,
      );

      final second = controllerWith();
      addTearDown(second.dispose);
      final built = await reopen(second);

      expect(
        built.todos.entries
            .where((e) => e.origin == WebworkIndexSource.collaboration)
            .single
            .payload
            .id,
        idTodo,
      );
      expect(
        built.events.entries
            .where((e) => e.origin == WebworkIndexSource.collaboration)
            .single
            .payload
            .id,
        idAppointment,
      );
    },
  );

  test(
    'WONEPRPC64-11: the same holds through the encrypted form, chosen by the '
    'settings pin [0921]',
    () async {
      // The D11 §4.2 middle rule, driven from the group a user edits rather
      // than from a parameter a test passes: the folder holds no collaboration
      // file and no KDBX document, so only the pin can produce an encrypted
      // sidecar.
      await seedThroughController(
        controllerWith(form: TomCollaborationForm.kdbx),
      );

      expect(
        File(p.join(folder.path, webworkCollaborationNames.kdbx)).existsSync(),
        isTrue,
        reason:
            'the pin is what chose this; D11 §4.2 rule 3 would have said '
            'plaintext',
      );

      final second = controllerWith(form: TomCollaborationForm.kdbx);
      addTearDown(second.dispose);
      final built = await reopen(second);

      expect(
        built.todos.entries
            .where((e) => e.origin == WebworkIndexSource.collaboration)
            .single
            .payload
            .headline,
        'Check the folder',
      );
      expect(
        built.events.entries
            .where((e) => e.origin == WebworkIndexSource.collaboration)
            .single
            .payload
            .title,
        'Review call',
      );
    },
  );

  test('WONEPRPC64-12: an existing file outranks the pin, so a changed setting '
      'never splits a folder in two [0921]', () async {
    await seedThroughController(controllerWith());

    // The user now pins the encrypted form. D11 §4.2 rule 1 keeps the folder on
    // the file it has: the alternative is a second collaboration file beside
    // the first, with the annotations split and one of them silently ignored.
    final second = controllerWith(form: TomCollaborationForm.kdbx);
    addTearDown(second.dispose);
    final built = await reopen(second);

    expect(
      File(p.join(folder.path, webworkCollaborationNames.kdbx)).existsSync(),
      isFalse,
    );
    expect(
      built.todos.entries
          .where((e) => e.origin == WebworkIndexSource.collaboration)
          .single
          .payload
          .id,
      idTodo,
      reason: 'and the annotations are still the ones that were written',
    );
  });
}
