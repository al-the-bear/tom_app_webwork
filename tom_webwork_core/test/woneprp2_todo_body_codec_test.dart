/// C3 todo body codec over the **real** serialization path.
///
/// The claims below were first settled offline against an in-memory
/// ordered-pair model. That harness could prove the codec *logic* but not the
/// thing that actually breaks in production: a real key-order-preserving YAML
/// emitter, a real `WebworkTodo` / `WebworkTodoIndex`, and a round-trip
/// through an on-disk `.webwork.yaml` bundle **and** a KDBX entry. This suite
/// drives those.
///
/// The load-bearing invariants:
///
/// * the D8 §2.1 field order survives re-encode byte-for-byte (history
///   snapshots and per-UUID merge compare bytes);
/// * `estimate` is a format-constrained **string**, never a Dart `Duration` —
///   `P1D` must not come back as `PT24H`;
/// * `due` is date-only at the wire boundary; a time-of-day is rejected, not
///   truncated;
/// * `title` is the field name. There is no `text` fallback.
library;

import 'dart:io';

import 'package:test/test.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:yaml/yaml.dart' as yaml;

import 'support/section_fixtures.dart';

const idRoot = 'b1c2d3e4-0000-4a5b-8c6d-000000000001';
const idTasks = 'b1c2d3e4-1111-4a5b-8c6d-000000000002';
const idOther = 'b1c2d3e4-2222-4a5b-8c6d-000000000003';
const idItemA = 'c0ffee00-1111-4a5b-8c6d-00000000000a';
const idItemB = 'c0ffee00-2222-4a5b-8c6d-00000000000b';
const idItemC = 'c0ffee00-3333-4a5b-8c6d-00000000000c';

final t0 = DateTime.utc(2026, 7, 27, 9, 0, 0);

const codec = WebworkTodoCodec();
const bundleStore = WebworkBundleStore();

/// An item carrying **every** shared field (§2.2) — the round-trip is only
/// meaningful if nothing is left unexercised.
WebworkTodo fullItem() => WebworkTodo(
      id: idItemA,
      title: 'Ship the C3 body codec',
      description: 'Wire the real codec over the real serialization.',
      status: WebworkTodoStatus.inProgress,
      priority: WebworkTodoPriority.high,
      due: DateTime.utc(2026, 8, 1),
      // Deliberately the form a Duration round-trip would destroy.
      estimate: 'P1D',
      tags: ['milestone-alpha', 'codec'],
      dependencies: [idItemB, idItemC],
    );

/// A list mixing the full item with two sparse ones, so "absent optionals are
/// omitted" is exercised alongside "every field survives".
WebworkTodoList sampleList() => WebworkTodoList(items: [
      fullItem(),
      WebworkTodo(id: idItemB, title: 'Second', status: WebworkTodoStatus.blocked),
      WebworkTodo(
        id: idItemC,
        title: 'Third',
        status: WebworkTodoStatus.completed,
        estimate: 'PT2H30M',
      ),
    ]);

WebworkSection todoSection({WebworkTodoList? list}) {
  final section = WebworkSection(
    id: idTasks,
    headline: 'Open Tasks',
    type: WebworkSectionType.todo,
    created: t0,
    modified: t0,
  );
  codec.storeListInSection(section, list ?? sampleList());
  // The store is a §2.3 mutation, so it stamps `modified` with now — right for
  // an edit, wrong here. This fixture describes a todo section *as it sits on
  // disk*, and WONEPRP2-10 compares a KDBX body against a bundle body built
  // from a second call: two wall-clock stamps milliseconds apart would make the
  // fragments differ on the one field the test is not about.
  return sectionWith(section, modified: t0);
}

WebworkDocument sampleDoc() {
  final doc = WebworkDocument(rootId: idRoot);
  doc.attachSection(WebworkSection(
    id: idRoot,
    headline: 'Plan',
    type: WebworkSectionType.container,
    created: t0,
    modified: t0,
    children: [WebworkChild(ref: WebworkRef(sectionId: idTasks))],
  ));
  doc.attachSection(todoSection());
  return doc;
}

void main() async {
  group('WONEPRP2-A field order through the real emitter', () {
    test(
        'WONEPRP2-01: an item carrying every shared field emits the §2.1 key '
        'order [0727]', () {
      final fragment = const WebworkSectionCodec().encode(todoSection());
      // The emitted keys of the first item, in emission order.
      final keys = _itemKeyOrder(fragment).first;
      expect(keys, [
        'id',
        'title',
        'description',
        'status',
        'priority',
        'due',
        'estimate',
        'tags',
        'dependencies',
      ]);
    });

    test(
        'WONEPRP2-02: re-encode is idempotent — encode(decode(encode(x))) is '
        'byte-identical [0727]', () {
      const sectionCodec = WebworkSectionCodec();
      final once = sectionCodec.encode(todoSection());
      final twice = sectionCodec.encode(sectionCodec.decode(once));
      expect(twice, once);
      final thrice = sectionCodec.encode(sectionCodec.decode(twice));
      expect(thrice, once);
    });

    test(
        'WONEPRP2-03: absent optionals are omitted — empty tags/dependencies '
        'are not emitted as [] [0727]', () {
      final section = todoSection(
        list: WebworkTodoList(items: [
          WebworkTodo(id: idItemB, title: 'Bare', status: WebworkTodoStatus.notStarted),
        ]),
      );
      final fragment = const WebworkSectionCodec().encode(section);
      expect(_itemKeyOrder(fragment).single, ['id', 'title', 'status']);
      expect(fragment, isNot(contains('[]')));
      expect(fragment, isNot(contains('priority')));
      expect(fragment, isNot(contains('due')));
    });

    test('WONEPRP2-04: item order is verbatim, never sorted [0727]', () {
      // Ids descend while titles ascend: any sort on either key reorders.
      final list = WebworkTodoList(items: [
        WebworkTodo(id: idItemC, title: 'Aaa', status: WebworkTodoStatus.notStarted),
        WebworkTodo(id: idItemA, title: 'Bbb', status: WebworkTodoStatus.notStarted),
        WebworkTodo(id: idItemB, title: 'Ccc', status: WebworkTodoStatus.notStarted),
      ]);
      final decoded = codec.listFromSection(todoSection(list: list));
      expect(decoded.items.map((i) => i.id), [idItemC, idItemA, idItemB]);
    });
  });

  group('WONEPRP2-B on-disk .webwork.yaml round-trip', () {
    late Directory dir;

    setUp(() {
      dir = Directory.systemTemp.createTempSync('woneprp2-bundle');
    });
    tearDown(() => dir.deleteSync(recursive: true));

    test(
        'WONEPRP2-05: a todo section round-trips through a real bundle '
        'directory unchanged [0727]', () async {
      await bundleStore.save(sampleDoc(), TomDirectoryBundleMedium(dir), now: t0);
      final loaded = await bundleStore.load(TomDirectoryBundleMedium(dir));
      final items = codec.listFromSection(loaded.sections[idTasks]!).items;
      expect(items, sampleList().items);
      expect(items.first, fullItem());
    });

    test(
        'WONEPRP2-06: the on-disk section file itself carries the §2.1 order '
        'and re-saving it is byte-identical [0727]', () async {
      await bundleStore.save(sampleDoc(), TomDirectoryBundleMedium(dir), now: t0);
      final file = dir
          .listSync()
          .whereType<File>()
          .firstWhere((f) => f.path.contains('open-tasks--'));
      final onDisk = file.readAsStringSync();
      expect(_itemKeyOrder(onDisk).first.first, 'id');
      expect(_itemKeyOrder(onDisk).first[1], 'title');

      final reloaded = await bundleStore.load(TomDirectoryBundleMedium(dir));
      expect(const WebworkSectionCodec().encode(reloaded.sections[idTasks]!), onDisk);
    });

    test(
        'WONEPRP2-07: `estimate` survives the real YAML emitter VERBATIM — '
        'P1D stays P1D, never PT24H [0727]', () async {
      await bundleStore.save(sampleDoc(), TomDirectoryBundleMedium(dir), now: t0);
      final file = dir
          .listSync()
          .whereType<File>()
          .firstWhere((f) => f.path.contains('open-tasks--'));
      final onDisk = file.readAsStringSync();
      expect(onDisk, contains('estimate: P1D'));
      expect(onDisk, isNot(contains('PT24H')));

      final loaded = await bundleStore.load(TomDirectoryBundleMedium(dir));
      final items = codec.listFromSection(loaded.sections[idTasks]!).items;
      expect(items.first.estimate, 'P1D');
      expect(items.last.estimate, 'PT2H30M');
    });

    test(
        'WONEPRP2-08: `due` stays date-only through the real serialization '
        '[0727]', () async {
      await bundleStore.save(sampleDoc(), TomDirectoryBundleMedium(dir), now: t0);
      final file = dir
          .listSync()
          .whereType<File>()
          .firstWhere((f) => f.path.contains('open-tasks--'));
      final onDisk = file.readAsStringSync();
      expect(onDisk, contains('due: 2026-08-01'));
      // No time-of-day, no timezone marker smuggled onto the date.
      expect(onDisk, isNot(contains('2026-08-01T')));

      final loaded = await bundleStore.load(TomDirectoryBundleMedium(dir));
      final due = codec.listFromSection(loaded.sections[idTasks]!).items.first.due!;
      expect(due, DateTime.utc(2026, 8, 1));
      expect(due.isUtc, isTrue);
    });
  });

  group('WONEPRP2-C KDBX section round-trip', () {
    test(
        'WONEPRP2-09: a todo section round-trips through a real KDBX entry '
        'unchanged, estimate verbatim [0727]', () async {
      final kdbx = WebworkKdbxStore();
      final creds = Credentials(ProtectedValue.fromString('todo-key'));
      final bytes = await kdbx.saveBytes(kdbx.create(sampleDoc(), creds));
      final loaded = kdbx.read(await kdbx.load(bytes, creds));

      final section = loaded.sections[idTasks]!;
      expect(section.type, WebworkSectionType.todo);
      final items = codec.listFromSection(section).items;
      expect(items, sampleList().items);
      expect(items.first.estimate, 'P1D');
      expect(items.first.due, DateTime.utc(2026, 8, 1));
    });

    test(
        'WONEPRP2-10: the KDBX entry body is the same YAML fragment as the '
        'bundle file [0727]', () async {
      final kdbx = WebworkKdbxStore();
      final creds = Credentials(ProtectedValue.fromString('todo-key'));
      final bytes = await kdbx.saveBytes(kdbx.create(sampleDoc(), creds));
      final fromKdbx = kdbx.read(await kdbx.load(bytes, creds));

      final medium = TomMemoryBundleMedium();
      await bundleStore.save(sampleDoc(), medium, now: t0);
      final fromBundle = await bundleStore.load(medium);

      const sectionCodec = WebworkSectionCodec();
      expect(
        sectionCodec.encode(fromKdbx.sections[idTasks]!),
        sectionCodec.encode(fromBundle.sections[idTasks]!),
      );
    });
  });

  group('WONEPRP2-D the rename is enforced, not aliased', () {
    test(
        'WONEPRP2-11: a record with `text` and no `title` is REJECTED by the '
        'real codec [0727]', () {
      expect(
        () => codec.listFromContent({
          'items': [
            {'id': idItemA, 'text': 'Legacy summary', 'status': 'not-started'},
          ],
        }),
        throwsFormatException,
      );
    });

    test(
        'WONEPRP2-12: `text` alongside a valid `title` is rejected too — no '
        'silent carry-through of an unknown field [0727]', () {
      expect(
        () => codec.listFromContent({
          'items': [
            {
              'id': idItemA,
              'title': 'Real summary',
              'text': 'Legacy summary',
              'status': 'not-started',
            },
          ],
        }),
        throwsFormatException,
      );
    });

    test('WONEPRP2-13: the enums are the single normative decode gate [0727]',
        () {
      Object? decodeStatus(String status) => codec.listFromContent({
            'items': [
              {'id': idItemA, 'title': 'x', 'status': status},
            ],
          });
      for (final status in const [
        'not-started',
        'in-progress',
        'blocked',
        'completed',
        'cancelled',
      ]) {
        expect(decodeStatus(status), isA<WebworkTodoList>());
      }
      expect(() => decodeStatus('done'), throwsFormatException);
      expect(() => decodeStatus('open'), throwsFormatException);
    });

    test(
        'WONEPRP2-14: a `due` carrying a time-of-day is REJECTED at the wire '
        'boundary, not truncated [0727]', () {
      expect(
        () => codec.listFromContent({
          'items': [
            {
              'id': idItemA,
              'title': 'x',
              'status': 'not-started',
              'due': '2026-08-01T10:30:00Z',
            },
          ],
        }),
        throwsFormatException,
      );
    });

    test('WONEPRP2-15: `estimate` is validated as an ISO-8601 duration [0727]',
        () {
      for (final estimate in const ['P1D', 'PT2H30M', 'P2W', 'P1DT6H', 'PT45M']) {
        expect(
          codec
              .listFromContent({
                'items': [
                  {
                    'id': idItemA,
                    'title': 'x',
                    'status': 'not-started',
                    'estimate': estimate,
                  },
                ],
              })
              .items
              .single
              .estimate,
          estimate,
        );
      }
      for (final bad in const ['2h', 'P', '', 'PT', 'tomorrow']) {
        expect(
          () => codec.listFromContent({
            'items': [
              {
                'id': idItemA,
                'title': 'x',
                'status': 'not-started',
                'estimate': bad,
              },
            ],
          }),
          throwsFormatException,
          reason: 'estimate "$bad" must be rejected',
        );
      }
    });
  });

  group('WONEPRP2-E WebworkTodoIndex over the shared field set', () {
    test(
        'WONEPRP2-16: the index aggregates section items and sidecar todos '
        'across documents [0727]', () async {
      final other = WebworkSection(
        id: idOther,
        headline: 'More Tasks',
        type: WebworkSectionType.todo,
        created: t0,
        modified: t0,
      );
      codec.storeListInSection(
        other,
        WebworkTodoList(items: [
          WebworkTodo(
              id: idItemB, title: 'From another doc', status: WebworkTodoStatus.notStarted),
        ]),
      );

      final annotations = WebworkSidecarAnnotationStore(
        medium: TomMemoryBundleMedium(),
        scope: const WebworkAnnotationScope('memory://folder'),
      );
      await annotations.addTodo(
        idOther,
        WebworkAnnotatedTodo(
          todo: WebworkTodo(
              id: idItemC,
              title: 'Anchored note',
              status: WebworkTodoStatus.notStarted),
          envelope: WebworkAnnotationEnvelope(created: t0, author: 'alexis'),
        ),
      );

      final index = WebworkTodoIndex.build(
        sections: [todoSection(), other],
        annotations: annotations,
      );

      expect(index.entries.length, 5);
      expect(
        index.entries.where((e) => e.source == WebworkIndexSource.collaboration).length,
        1,
      );
      final anchored =
          index.entries.firstWhere((e) => e.source == WebworkIndexSource.collaboration);
      expect(anchored.sectionId, idOther);
      expect(anchored.payload.title, 'Anchored note');
    });

    test(
        'WONEPRP2-17: the index exposes the full shared field set, verbatim '
        'estimate included [0727]', () {
      final index = WebworkTodoIndex.build(sections: [todoSection()]);
      final entry = index.entries.firstWhere((e) => e.payload.id == idItemA);
      expect(entry.payload, fullItem());
      expect(entry.payload.estimate, 'P1D');
      expect(entry.payload.tags, ['milestone-alpha', 'codec']);
      expect(entry.payload.dependencies, [idItemB, idItemC]);
      expect(entry.sectionId, idTasks);
      expect(entry.source, WebworkIndexSource.section);
    });

    test('WONEPRP2-18: the done group is identified by the shared enums [0727]',
        () {
      final index = WebworkTodoIndex.build(sections: [todoSection()]);
      expect(index.open.map((e) => e.payload.id), [idItemA, idItemB]);
      expect(index.done.map((e) => e.payload.id), [idItemC]);
    });
  });

  group('WONEPRP2-F cross-cutting projection', () {
    test(
        'WONEPRP2-19: the §3.1 plain-text projection renders facets only when '
        'set [0727]', () {
      final lines = codec.plainTextLines(sampleList());
      expect(lines, [
        '- [ ] Ship the C3 body codec (high, due 2026-08-01, P1D)',
        '- [ ] Second',
        '- [x] Third (PT2H30M)',
      ]);
    });

    test(
        'WONEPRP2-20: the search extractor indexes item titles under the new '
        'name [0727]', () {
      final text = webworkDefaultSectionTextExtractors()[WebworkSectionType.todo]!(
        todoSection(),
      );
      expect(text, contains('Ship the C3 body codec'));
      expect(text, contains('Third'));
    });
  });
}

/// The emitted key order of each `items:` entry, read back out of the YAML
/// text — the only way to assert *emission* order, since a parsed map would
/// answer for the parser instead of the emitter.
List<List<String>> _itemKeyOrder(String fragment) {
  final doc = yaml.loadYaml(fragment) as yaml.YamlMap;
  final content = doc['content'] as yaml.YamlMap;
  final items = content['items'] as yaml.YamlList;
  // package:yaml preserves mapping order, so entry order is emission order.
  return [
    for (final item in items)
      [for (final key in (item as yaml.YamlMap).keys) key.toString()],
  ];
}
