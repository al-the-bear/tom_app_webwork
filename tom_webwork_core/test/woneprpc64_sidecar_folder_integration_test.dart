/// woneprpc64 — the collaboration sidecar over a **real folder holding real
/// documents**, and the two cross-cutting indexes reading from it.
///
/// `woneprpb5` already drives D11 §4.1/§4.2 through `TomLocalFileSystemStorage`
/// over a temp directory, so the precedence rules are not unit-tested against
/// fakes. What was never exercised on a filesystem is everything *after* the
/// decision:
///
/// * **The plaintext sidecar has only ever run over `TomMemoryBundleMedium`.**
///   Every `WebworkSidecarAnnotationStore` test in this package uses one, so
///   `TomDirectoryBundleMedium` — the binding a desktop build actually gets — had
///   no coverage at all, `.history/collaboration/` included.
/// * **Neither index has ever been fed from disk.** `WebworkTodoIndex` and
///   `WebworkEventIndex` are tested over fake stores and in-memory media, so
///   the claim that a §6.1 sidecar appointment reaches the calendar was a claim
///   about a data structure rather than about a folder.
/// * **No folder has ever held a real directory bundle.** §4.2's third rule
///   asks whether a folder holds a KDBX *document*, and a `.webwork/` bundle is
///   a **directory** — the one entry shape a name-matching rule can get wrong.
///
/// Group A is the precedence ladder asserted in one test on one folder, which
/// is a different claim from `woneprpb5`'s three: that the rules *compose*,
/// each overriding the one below it, on a folder that gains files as a real one
/// does. The rest is the coverage above.
///
/// The temp directory is the workspace's `ztmp`, never `/tmp`.
library;

import 'dart:io';

import 'package:tom_calendar_model/tom_calendar_model.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';

import 'package:tom_test_support/roots.dart';
import 'package:tom_todo_model/tom_todo_model.dart';

const idRoot = 'c6400000-0000-4000-8000-000000000001';
const idIntro = 'c6400000-0000-4000-8000-000000000002';
const idTasks = 'c6400000-0000-4000-8000-000000000003';
const idTodo = 'c6400000-1111-4000-8000-000000000001';
const idAppointment = 'c6400000-2222-4000-8000-000000000001';
const idComment = 'c6400000-3333-4000-8000-000000000001';

final t0 = DateTime.utc(2026, 9, 21, 9);

WebworkDocument document({String headline = 'Handbook'}) {
  final doc = WebworkDocument(rootId: idRoot);
  doc.attachSection(WebworkSection(
    id: idRoot,
    headline: headline,
    type: WebworkSectionType.container,
    created: t0,
    children: const [
      WebworkChild(ref: WebworkRef(sectionId: idIntro)),
      WebworkChild(ref: WebworkRef(sectionId: idTasks)),
    ],
  ));
  doc.attachSection(WebworkSection(
    id: idIntro,
    headline: 'Introduction',
    type: WebworkSectionType.text,
    created: t0,
    content: {'text': 'base intro'},
  ));
  doc.attachSection(WebworkSection(
    id: idTasks,
    headline: 'Open Tasks',
    type: WebworkSectionType.text,
    created: t0,
    content: {'text': 'base tasks'},
  ));
  return doc;
}

WebworkComment comment() => WebworkComment(
      id: idComment,
      created: t0,
      author: 'woneprpc64',
      body: 'Read from a real folder.',
    );

WebworkAnnotatedTodo annotatedTodo() => WebworkAnnotatedTodo(
      todo: TomItem(
        id: idTodo,
        headline: 'Check the folder',
        status: TomTodoStatus.inProgress,
        priority: TomTodoPriority.high,
      ),
      envelope: WebworkAnnotationEnvelope(created: t0, author: 'woneprpc64'),
    );

CalendarAppointment sidecarAppointment() => CalendarAppointment(
      id: idAppointment,
      title: 'Review call',
      start: DateTime.utc(2026, 9, 22, 14),
      end: DateTime.utc(2026, 9, 22, 15),
    );

void main() {
  late Directory folder;
  late WebworkAnnotationScope scope;
  const storage = TomLocalFileSystemStorage();

  final key = Credentials(ProtectedValue.fromString('woneprpc64'));
  TomKdbxKeyProvider keys() => TomKdbxKeyProvider(defaultKey: key);

  setUp(() {
    folder = Directory(p.join(
      tomWorkspaceZtmp().path,
      'woneprpc64-${DateTime.now().microsecondsSinceEpoch}',
    ))
      ..createSync(recursive: true);
    scope = WebworkAnnotationScope(folder.path);
  });

  tearDown(() {
    if (folder.existsSync()) folder.deleteSync(recursive: true);
  });

  /// A real `.webwork/` **directory** bundle in the folder.
  Future<void> writeBundleDocument() async {
    final dir = Directory(p.join(folder.path, 'notes.webwork'))
      ..createSync(recursive: true);
    await WebworkBundleStore().save(document(headline: 'Notes'), TomDirectoryBundleMedium(dir));
  }

  /// A real single-file KDBX **document** in the folder.
  Future<void> writeKdbxDocument() async {
    final store = WebworkKdbxStore();
    final bytes = await store.saveBytes(store.create(document(), key));
    File(p.join(folder.path, 'handbook.webwork.kdbx')).writeAsBytesSync(bytes);
  }

  WebworkSidecarAnnotationStore plaintextStore() =>
      WebworkSidecarAnnotationStore(
        scope: scope,
        medium: TomDirectoryBundleMedium(folder),
      );

  WebworkKdbxAnnotationStore encryptedStore() => WebworkKdbxAnnotationStore(
        scope: scope,
        storage: storage,
        keys: keys(),
      );

  /// Writes one of each annotation kind into [store] and flushes.
  Future<void> seed(WebworkAnnotationStore store) async {
    await store.load();
    await store.addComment(idIntro, comment());
    await store.addTodo(idTasks, annotatedTodo());
    await store.addAppointment(idTasks, sidecarAppointment());
    await store.flush();
  }

  group('A — the §4.2 ladder on one real folder', () {
    test(
        'WONEPRPC64-01: each rule overrides the one below it, as the folder '
        'gains files [0921]', () async {
      // Three separate tests can each hold while the ladder does not compose,
      // because each starts from a folder shaped for its own rule. This is one
      // folder, gaining files in the order a real one does.

      // Rule 3, bottom of the ladder: nothing here yet.
      expect(
        ((await webworkCollaborationFormFor(storage: storage, scope: scope))).form,
        WebworkCollaborationForm.yaml,
      );

      // A KDBX *document* arrives. Rule 3 now says encrypted.
      await writeKdbxDocument();
      await writeBundleDocument();
      expect(
        ((await webworkCollaborationFormFor(storage: storage, scope: scope))).form,
        WebworkCollaborationForm.kdbx,
      );

      // Rule 2 outranks it: an encrypted document is a hint about the user's
      // habits, the setting is an instruction.
      expect(
        (await webworkCollaborationFormFor(
          storage: storage,
          scope: scope,
          configured: WebworkCollaborationForm.yaml,
        ))
            .form,
        WebworkCollaborationForm.yaml,
      );

      // Rule 1 outranks both. This is the one that matters: getting it wrong
      // writes a *second* collaboration file beside the real one, which is not
      // an error anybody sees — it is annotations silently split in two.
      await seed(plaintextStore());
      expect(
        (await webworkCollaborationFormFor(
          storage: storage,
          scope: scope,
          configured: WebworkCollaborationForm.kdbx,
        ))
            .form,
        WebworkCollaborationForm.yaml,
      );
    });

    test(
        'WONEPRPC64-02: a `.webwork` directory bundle is not a KDBX document, '
        'and neither is the collaboration file [0921]', () async {
      // A bundle is a *directory*, and it is not named `.webwork.kdbx`, so
      // the name rule alone already rejects it.
      await writeBundleDocument();
      expect(await webworkFolderHoldsKdbxDocument(storage: storage, scope: scope),
          isFalse);

      // The shape the name rule alone does NOT reject, and the reason
      // `webworkFolderHoldsKdbxDocument` asks `isFile`: a *directory* whose name ends
      // in `.webwork.kdbx`. Nothing in Webwork writes one — a KDBX document is
      // a single file by definition — but the folder is a user's, and a
      // synced or hand-made directory can be called anything. Without the
      // check, its mere presence would make every later folder encrypted.
      Directory(p.join(folder.path, 'imposter.webwork.kdbx'))
          .createSync(recursive: true);
      expect(await webworkFolderHoldsKdbxDocument(storage: storage, scope: scope),
          isFalse);

      // The sidecar itself ends in `.webwork.kdbx` and must not count, or the
      // first encrypted sidecar would make every later folder encrypted by
      // its own existence.
      await seed(encryptedStore());
      expect(await webworkFolderHoldsKdbxDocument(storage: storage, scope: scope),
          isFalse);

      await writeKdbxDocument();
      expect(await webworkFolderHoldsKdbxDocument(storage: storage, scope: scope),
          isTrue);
    });
  });

  group('B — the plaintext sidecar on a filesystem', () {
    test(
        'WONEPRPC64-03: annotations land in collaboration.webwork.yaml and '
        'reload in a fresh store [0921]', () async {
      await seed(plaintextStore());

      final file =
          File(p.join(folder.path, WebworkCollaborationFiles.yaml));
      expect(file.existsSync(), isTrue,
          reason: 'every sidecar test before this used TomMemoryBundleMedium, so '
              'the binding a desktop build gets had no coverage');

      final reopened = plaintextStore();
      await reopened.load();
      expect(reopened.annotationsFor(idIntro).comments.single.body,
          'Read from a real folder.');
      expect(reopened.annotationsFor(idTasks).todos.single.todo.headline,
          'Check the folder');
      expect(reopened.annotationsFor(idTasks).appointments.single.title,
          'Review call');
    });

    test(
        'WONEPRPC64-04: a second save snapshots the previous file into '
        '.history/collaboration on the real filesystem [0921]', () async {
      await seed(plaintextStore());
      final store = plaintextStore();
      await store.load();
      await store.addComment(
        idIntro,
        WebworkComment(
          id: 'c6400000-3333-4000-8000-000000000002',
          created: t0,
          author: 'woneprpc64',
          body: 'A second remark.',
        ),
      );
      await store.flush();

      final history = Directory(
          p.join(folder.path, WebworkCollaborationFiles.historyDir));
      expect(history.existsSync(), isTrue);
      final snapshots = history.listSync().whereType<File>().toList();
      expect(snapshots, hasLength(1),
          reason: 'one displaced version, not one per write');
      expect(snapshots.single.readAsStringSync(),
          contains('Read from a real folder.'));
      expect(snapshots.single.readAsStringSync(),
          isNot(contains('A second remark.')),
          reason: 'the snapshot is what was replaced, not what replaced it');
    });
  });

  group('C — the encrypted sidecar on the same folder', () {
    test(
        'WONEPRPC64-05: annotations land in a real KDBX container and reload '
        'in a fresh store [0921]', () async {
      await seed(encryptedStore());

      final file =
          File(p.join(folder.path, WebworkCollaborationFiles.kdbx));
      expect(file.existsSync(), isTrue);
      expect(file.readAsBytesSync().length, greaterThan(100),
          reason: 'a real container, not a placeholder');

      final reopened = encryptedStore();
      await reopened.load();
      expect(reopened.annotationsFor(idIntro).comments.single.body,
          'Read from a real folder.');
      expect(reopened.annotationsFor(idTasks).todos.single.todo.priority,
          TomTodoPriority.high);
      expect(reopened.annotationsFor(idTasks).appointments.single.start,
          DateTime.utc(2026, 9, 22, 14));
    });

    test(
        'WONEPRPC64-06: the wrong key is refused rather than read as empty '
        '[0921]', () async {
      await seed(encryptedStore());
      final wrong = WebworkKdbxAnnotationStore(
        scope: scope,
        storage: storage,
        keys: TomKdbxKeyProvider(
            defaultKey: Credentials(ProtectedValue.fromString('not it'))),
      );
      // An empty bucket would be indexed as "this section has no annotations",
      // which is a claim a store that could not open the file cannot make.
      await expectLater(wrong.load(), throwsA(anything));
    });
  });

  group('D — the indexes, reading from disk', () {
    /// Both indexes over [store], built from the document's sections and the
    /// store's buckets exactly as the shell builds them.
    Future<({WebworkTodoIndex todos, WebworkEventIndex events})> indexesOver(
      WebworkAnnotationStore store,
    ) async {
      await store.load();
      final sections = document().sections.values.toList();
      return (
        todos: WebworkTodoIndex.build(sections: sections, annotations: store),
        events: WebworkEventIndex.build(sections: sections, annotations: store),
      );
    }

    test(
        'WONEPRPC64-07: an anchored todo and a §6.1 sidecar appointment reach '
        'the two indexes from the plaintext file [0921]', () async {
      await seed(plaintextStore());
      final built = await indexesOver(plaintextStore());

      final todo = built.todos.entries
          .where((e) => e.origin == WebworkIndexSource.collaboration)
          .single;
      expect(todo.payload.id, idTodo);
      expect(todo.ownerId, idTasks);

      final event = built.events.entries
          .where((e) => e.origin == WebworkIndexSource.collaboration)
          .single;
      expect(event.payload.id, idAppointment);
      expect(event.ownerId, idTasks);
    });

    test(
        'WONEPRPC64-09: the event index takes a mixed section list and keeps '
        'the calendars, as the todo index does [0921]', () async {
      // Found by writing WONEPRPC64-07, which is what an integration test is
      // for. `WebworkEventIndex.build` used to hand every section to the
      // codec, which throws for a non-calendar — so every caller had to
      // pre-filter, and the first new one did not. The codec's throw is right
      // (asking a container for its appointments is a caller error); asking
      // an *aggregator* for a document's events is not.
      final doc = document();
      doc.attachSection(WebworkSection(
        id: 'c6400000-4444-4000-8000-000000000001',
        headline: 'Schedule',
        type: WebworkSectionType.calendar,
        created: t0,
        content: {
          'appointments': [
            {
              'id': 'c6400000-5555-4000-8000-000000000001',
              'title': 'Standup',
              'start': '2026-09-23T09:00:00Z',
              'end': '2026-09-23T09:15:00Z',
            },
          ],
        },
      ));

      final index = WebworkEventIndex.build(
        sections: doc.sections.values.toList(),
      );
      expect(index.entries.single.payload.title, 'Standup');
    });

    test(
        'WONEPRPC64-08: and from the encrypted one, so the indexes are blind '
        'to the container form [0921]', () async {
      await seed(encryptedStore());
      final built = await indexesOver(encryptedStore());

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
    });
  });
}
