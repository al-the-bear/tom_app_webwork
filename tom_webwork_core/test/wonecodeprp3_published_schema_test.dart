/// The published D1 JSON schemas, executed against real serializer output.
///
/// `app_webwork/.tom/json-schema/` publishes the machine-readable form of the
/// D1 format. Before this suite, **no test referenced either file** — so the
/// schema and the Dart codecs were free to drift apart silently: a D1
/// amendment could land on one side and not the other, and every test would
/// still pass. Wiring them together is the point.
///
/// Two rules make the wiring load-bearing rather than decorative:
///
/// 1. **The schema is the spec side.** When a fragment fails, the fix is the
///    code, not a loosened constraint. The schema is only edited to follow a
///    D1 amendment.
/// 2. **The instance is real output.** Every assertion runs
///    `SectionCodec.encode` / `WebworkBundleStore.save` and validates what
///    they actually wrote — including the YAML emitter. A hand-written
///    literal would prove only that the schema is self-consistent.
///
/// Coverage is per **type**, all nine of §2.2, because the schema branches on
/// `type` and a suite that exercised one branch would leave eight unguarded.
library;

import 'dart:io';

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:yaml/yaml.dart' as yaml;

import 'support/published_schemas.dart';

const idRoot = 'aa000000-0000-4a5b-8c6d-000000000001';
const idText = 'aa000000-0000-4a5b-8c6d-000000000002';
const idSheet = 'aa000000-0000-4a5b-8c6d-000000000003';
const idTodo = 'aa000000-0000-4a5b-8c6d-000000000004';
const idKanban = 'aa000000-0000-4a5b-8c6d-000000000005';
const idCalendar = 'aa000000-0000-4a5b-8c6d-000000000006';
const idPassword = 'aa000000-0000-4a5b-8c6d-000000000007';
const idDataset = 'aa000000-0000-4a5b-8c6d-000000000008';
const idScript = 'aa000000-0000-4a5b-8c6d-000000000009';
const idItem = 'bb000000-0000-4a5b-8c6d-00000000000a';

final t0 = DateTime.utc(2026, 8, 2, 10, 30);

const codec = SectionCodec();
const bundleStore = WebworkBundleStore();

WebworkSection _section(
  String id,
  WebworkSectionType type, {
  Map<String, Object?> content = const {},
  List<WebworkChild> children = const [],
  List<String> categories = const [],
  WebworkPresentation? presentation,
  bool template = false,
}) =>
    WebworkSection(
      id: id,
      headline: '${type.name} section',
      type: type,
      categories: List.of(categories),
      content: Map.of(content),
      children: List.of(children),
      created: t0,
      modified: t0,
      presentation: presentation,
      template: template,
    );

/// One representative section per §2.2 type, each carrying a body that
/// exercises the schema's branch for that type rather than the minimum that
/// would pass.
Map<WebworkSectionType, WebworkSection> _oneOfEachType() => {
      WebworkSectionType.text: _section(
        idText,
        WebworkSectionType.text,
        content: {
          'format': 'appflowy-doc/1',
          'blocks': [
            {'type': 'paragraph', 'delta': <Object?>[]},
            {
              'type': 'webwork_image',
              'data': {
                'asset':
                    'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
                'kind': 'bitmap',
                'width': 320,
                'align': 'center',
                'alt': 'A diagram',
              },
            },
          ],
        },
      ),
      WebworkSectionType.spreadsheet: _section(
        idSheet,
        WebworkSectionType.spreadsheet,
        content: {
          'columns': [
            {'key': 'A', 'width': 120},
            {'key': 'B'},
          ],
          'rows': [
            {'key': '2', 'height': 96},
          ],
          'cells': {
            'A1': {'value': 42},
            'B1': {'formula': '=A1*2'},
            'A2': {r'$ref': '#$idText'},
          },
        },
      ),
      WebworkSectionType.todo: _section(
        idTodo,
        WebworkSectionType.todo,
        content: {
          'items': [
            WebworkTodo(
              id: idItem,
              title: 'Ship the spec',
              description: 'Wire the codec over the real serialization.',
              status: WebworkTodoStatus.inProgress,
              priority: WebworkTodoPriority.high,
              due: DateTime.utc(2026, 9, 1),
              estimate: 'P1D',
              tags: const ['milestone-alpha'],
              dependencies: const [idText],
            ).toMap(),
          ],
        },
      ),
      WebworkSectionType.kanban: _section(
        idKanban,
        WebworkSectionType.kanban,
        content: {
          'sort': 'priority',
          'columns': [
            {
              'name': 'Open',
              'match': {'type': 'todo', 'status': 'not-started'},
              'sort': 'due',
            },
            {
              'name': 'Waiting',
              'manual': true,
              'order': ['#$idTodo', '#$idTodo!$idItem'],
            },
          ],
        },
      ),
      WebworkSectionType.calendar: _section(
        idCalendar,
        WebworkSectionType.calendar,
        content: {
          'appointments': [
            {
              'id': idItem,
              'title': 'Review',
              'start': '2026-07-22T09:00:00Z',
              'end': '2026-07-22T10:00:00Z',
              'description': 'Bring the demo build.',
              'location': 'Room 2',
            },
            {
              'id': idText,
              'title': 'Conference',
              'allDay': true,
              'start': '2026-09-14',
              'end': '2026-09-16',
            },
            {
              'id': idSheet,
              'title': 'Standup',
              'start': '2026-07-21T08:30:00Z',
              'end': '2026-07-21T08:45:00Z',
              'recurrence': 'FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR',
              'exceptions': ['2026-07-24T08:30:00Z'],
            },
          ],
        },
      ),
      // §7.6: a password section has no YAML body at all. The in-memory model
      // carries the KDBX fields, so the codec must drop them — that drop is
      // exactly what the schema's `not: {required: [content]}` checks.
      WebworkSectionType.password: _section(
        idPassword,
        WebworkSectionType.password,
      ),
      WebworkSectionType.container: _section(
        idRoot,
        WebworkSectionType.container,
        children: [
          WebworkChild(ref: WebworkRef.parse('#$idText')),
          WebworkChild(
            ref: WebworkRef.parse('#$idSheet'),
            embedded: true,
          ),
          WebworkChild(
            ref: WebworkRef.parse('../handbook.webwork#$idTodo'),
            alias: 'Employee Handbook',
          ),
        ],
      ),
      // §7 defines no body for `dataset`; the schema deliberately leaves it
      // open, so the D25 shape must pass without the schema knowing it.
      WebworkSectionType.dataset: _section(
        idDataset,
        WebworkSectionType.dataset,
        content: {
          'schema': [
            {'id': 'title', 'kind': 'text'},
          ],
          'records': [
            {'id': idItem, 'title': 'Row one'},
          ],
          'views': [
            {'id': idText, 'renderer': 'table'},
          ],
        },
      ),
      WebworkSectionType.script: _section(
        idScript,
        WebworkSectionType.script,
        content: {
          'language': 'dart',
          'source': 'for (final s in doc.root.children) {\n'
              '  s.headline = s.headline.trim();\n'
              '}\n',
        },
      ),
    };

void main() {
  group('WONECODEPRP3-1: every §2.2 section type conforms to the published '
      'section schema', () {
    final sections = _oneOfEachType();

    test('the fixture covers all nine types, with none invented', () {
      // Guards the suite against the format growing past it: adding a tenth
      // type without a fixture must fail here rather than quietly leave the
      // new branch unvalidated.
      expect(
        sections.keys.toSet(),
        WebworkSectionType.values.toSet(),
        reason: 'every §2.2 type needs a representative fragment',
      );
    });

    for (final type in WebworkSectionType.values) {
      test('${type.name} fragment validates', () {
        expectSectionConforms(sections[type]!);
      });
    }
  });

  group('WONECODEPRP3-2: the §3.1 common fields the schema constrains', () {
    test('children carry \$ref, embedded and alias', () {
      final section = _oneOfEachType()[WebworkSectionType.container]!;
      final fragment = codec.encode(section);
      expectSectionConforms(section);

      final children = (toPlain(yaml.loadYaml(fragment))
          as Map<String, Object?>)['children'] as List;
      expect(children, hasLength(3));
      // §3.4 rule 1 fixes the within-entry order `$ref, embedded, alias`, and
      // a canonical fragment is compared byte-wise — so the order is part of
      // the contract, not a rendering detail.
      expect(
        (children[2] as Map).keys.toList(),
        [r'$ref', 'alias'],
      );
      expect((children[1] as Map)['embedded'], isTrue);
      expect((children[2] as Map)['alias'], 'Employee Handbook');
    });

    test('presentation (field 9) validates with every key set', () {
      final section = _section(
        idText,
        WebworkSectionType.text,
        content: {'format': 'appflowy-doc/1'},
        presentation: const WebworkPresentation(
          slide: true,
          layout: WebworkSlideLayout.bullets,
          background: '#102030',
          notes: 'Mention the migration cost.',
          deck: true,
          aspect: WebworkDeckAspect.sixteenNine,
          filter: WebworkDeckFilter.slides,
        ),
      );
      expectSectionConforms(section);

      final map = toPlain(yaml.loadYaml(codec.encode(section)))
          as Map<String, Object?>;
      expect(
        (map['presentation'] as Map).keys.toList(),
        ['slide', 'layout', 'background', 'notes', 'deck', 'aspect', 'filter'],
        reason: '§3.4 rule 1 fixes the presentation key order',
      );
    });

    test('an all-null presentation is omitted, not emitted as {}', () {
      // The schema sets `minProperties: 1`, so an empty mapping is a
      // violation rather than a harmless no-op — which is what keeps a
      // fragment that "has presentation" meaningfully different from one
      // that does not.
      final section = _section(
        idText,
        WebworkSectionType.text,
        content: {'format': 'appflowy-doc/1'},
        presentation: const WebworkPresentation(),
      );
      expect(codec.encode(section), isNot(contains('presentation')));
      expectSectionConforms(section);
    });

    test('template (field 10) is emitted last and only when true', () {
      final marked = _section(
        idText,
        WebworkSectionType.text,
        content: {'format': 'appflowy-doc/1'},
        template: true,
      );
      expectSectionConforms(marked);
      final keys = (toPlain(yaml.loadYaml(codec.encode(marked)))
              as Map<String, Object?>)
          .keys
          .toList();
      expect(keys.last, 'template');

      final plain = _section(
        idText,
        WebworkSectionType.text,
        content: {'format': 'appflowy-doc/1'},
      );
      expect(codec.encode(plain), isNot(contains('template')));
      expectSectionConforms(plain);
    });

    test('password sections drop content, presentation and template', () {
      // All three are forbidden on a password section by §3.1/§7.6, and the
      // writer is what enforces it. A section that acquired a marker before
      // changing type must serialize clean rather than fail the save.
      final section = _section(
        idPassword,
        WebworkSectionType.password,
        content: {'username': 'ada', 'password': 'hunter2'},
        presentation: const WebworkPresentation(slide: true),
        template: true,
      );
      final fragment = codec.encode(section);
      expect(fragment, isNot(contains('content')));
      expect(fragment, isNot(contains('presentation')));
      expect(fragment, isNot(contains('template')));
      expectSectionConforms(section);
    });
  });

  group('WONECODEPRP3-3: fields 9/10 and alias survive the round trip', () {
    test('decode(encode(s)) restores presentation, template and alias', () {
      for (final section in _oneOfEachType().values) {
        if (section.type == WebworkSectionType.password) continue;
        final decorated = section
          ..presentation = const WebworkPresentation(
            slide: true,
            aspect: WebworkDeckAspect.fourThree,
          )
          ..template = true;
        final restored = codec.decode(codec.encode(decorated));
        expect(restored.presentation, decorated.presentation);
        expect(restored.template, isTrue);
        expect(restored.children, decorated.children);
        // §3.4's round-trip requirement is byte-for-byte, so re-encoding the
        // decoded section is the real check — equality of the model would
        // pass even if the emitter reordered keys.
        expect(codec.encode(restored), codec.encode(decorated));
      }
    });
  });

  group('WONECODEPRP3-4: the bundle manifest conforms to the published '
      'manifest schema', () {
    late Directory dir;

    setUp(() {
      dir = Directory.systemTemp.createTempSync('wonecodeprp3_');
    });

    tearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });

    WebworkDocument documentOfEachType() {
      final doc = WebworkDocument(rootId: idRoot);
      for (final section in _oneOfEachType().values) {
        doc.add(section);
      }
      return doc;
    }

    test('a manifest with every section type validates', () {
      final doc = documentOfEachType();
      bundleStore.saveToDirectory(doc, dir);
      expectMatchesSchema(
        manifestSchema,
        File('${dir.path}/webwork.yaml').readAsStringSync(),
        what: 'Bundle manifest',
      );
    });

    test('the optional keys validate in place: preferences and warnings', () {
      final doc = documentOfEachType()
        ..updatePreferences('scripting', const {
          'full': {'dcliBridges': false},
          'agent': {'allowSave': false},
        });
      // The password section is stripped on export (P7, §9.3), which is what
      // populates `warnings:` — so this one save exercises both keys.
      final result = bundleStore.saveToDirectory(doc, dir);
      expect(result.warnings, isNotEmpty);

      final manifest = File('${dir.path}/webwork.yaml').readAsStringSync();
      expectMatchesSchema(manifestSchema, manifest, what: 'Bundle manifest');

      final body = (toPlain(yaml.loadYaml(manifest))
          as Map<String, Object?>)['webwork'] as Map<String, Object?>;
      expect(body['preferences'], isNotNull);
      expect(body['warnings'], isNotEmpty);
    });

    test('the optional conflicts: key validates in place, against a manifest '
        'that actually carries one', () {
      // The schema marks `conflicts` optional — correctly, since a clean
      // document has none — which is exactly why a store that never wrote it
      // validated perfectly for as long as it never wrote it. The key is only
      // guarded once an instance carries it, so this test manufactures a real
      // §8.4 conflict rather than asserting over an absent key.
      bundleStore.saveToDirectory(documentOfEachType(), dir);

      final ancestor = bundleStore.loadFromDirectory(dir);
      final ours = bundleStore.loadFromDirectory(dir);
      final theirs = bundleStore.loadFromDirectory(dir);
      ours.sections[idText]!
        ..content = {'blocks': <Object?>[]}
        ..modified = t0.add(const Duration(minutes: 10));
      theirs.sections[idText]!
        ..content = {'blocks': <Object?>[], 'version': 2}
        ..modified = t0.add(const Duration(minutes: 20));

      final result = mergeDocuments(ours, theirs, base: ancestor);
      expect(result.conflicts, hasLength(1));
      bundleStore.saveToDirectory(result.merged, dir,
          extraHistory: result.losersForHistory);

      final manifest = File('${dir.path}/webwork.yaml').readAsStringSync();
      expectMatchesSchema(manifestSchema, manifest, what: 'Bundle manifest');

      final body = (toPlain(yaml.loadYaml(manifest))
          as Map<String, Object?>)['webwork'] as Map<String, Object?>;
      final conflicts = (body['conflicts'] as List).cast<Map<String, Object?>>();
      expect(conflicts, hasLength(1));
      expect(conflicts.single['section'], idText);
      // The schema constrains `loser` to a `.history/` path; asserting it here
      // too keeps the failure legible when the store stops honouring it.
      expect(conflicts.single['loser'],
          startsWith('${WebworkBundleStore.historyDirName}/'));
      expect(File('${dir.path}/${conflicts.single['loser']}').existsSync(),
          isTrue);
    });

    test('every section file in the bundle validates against the section '
        'schema', () {
      // The manifest names the files; validating what it names closes the
      // loop between the two schemas on one real save.
      final doc = documentOfEachType();
      bundleStore.saveToDirectory(doc, dir);
      final manifest = (toPlain(yaml.loadYaml(
        File('${dir.path}/webwork.yaml').readAsStringSync(),
      )) as Map<String, Object?>)['webwork'] as Map<String, Object?>;
      final files = (manifest['sections'] as Map).values.cast<String>();

      expect(files, isNotEmpty);
      for (final file in files) {
        expectMatchesSchema(
          sectionSchema,
          File('${dir.path}/$file').readAsStringSync(),
          what: 'Section file $file',
        );
      }
    });
  });

  group('WONECODEPRP3-5: the harness fails on a violation, naming the '
      'pointer', () {
    test('a bad section fragment reports its JSON pointer', () {
      // Without this, a broken validator would make every test above pass
      // vacuously — the one failure mode a conformance suite cannot detect
      // about itself.
      late Object error;
      try {
        expectMatchesSchema(
          sectionSchema,
          'id: not-a-uuid\n'
          'type: text\n'
          'headline: Broken\n'
          'created: 2026-08-02T10:30:00.000Z\n'
          'modified: 2026-08-02T10:30:00.000Z\n',
          what: 'Deliberately invalid fragment',
        );
        fail('expected the schema check to fail');
      } catch (e) {
        error = e;
      }
      expect(error.toString(), contains('/id'));
      expect(error.toString(), contains('published schema'));
    });

    test('an unknown section type is rejected by the enum', () {
      late Object error;
      try {
        expectMatchesSchema(
          sectionSchema,
          'id: $idText\n'
          'type: diagram\n'
          'headline: Not yet a type\n'
          'created: 2026-08-02T10:30:00.000Z\n'
          'modified: 2026-08-02T10:30:00.000Z\n',
          what: 'Deferred diagram type',
        );
        fail('expected the schema check to fail');
      } catch (e) {
        error = e;
      }
      expect(error.toString(), contains('/type'));
    });
  });

  group('WONECODEPRP3-6: the KDBX fragment conforms to the same schema', () {
    // §2.4 claims the canonical fragment is byte-identical across modes.
    // Validating only the bundle would leave that claim untested on the side
    // that a user's encrypted document actually ships in.
    test('every webwork.content entry validates, and matches the bundle '
        'fragment byte-for-byte', () async {
      final doc = WebworkDocument(rootId: idRoot);
      for (final section in _oneOfEachType().values) {
        doc.add(section);
      }

      final kdbxStore = WebworkKdbxStore();
      final creds = Credentials(ProtectedValue.fromString('schema-key'));
      final bytes =
          await kdbxStore.saveBytes(kdbxStore.create(doc.clone(), creds));
      final file = await kdbxStore.load(bytes, creds);

      var validated = 0;
      for (final entry in file.body.rootGroup.entries) {
        if (WebworkKdbxStore.isNonSectionEntry(entry)) continue;
        final fragment =
            entry.getString(WebworkKdbxStore.keyContent)?.getText();
        // A password entry carries no fragment at all (P7, §7.6) — its
        // absence is the format rule, not a gap in the fixture.
        final id = canonicalFromKdbxUuid(entry.uuid);
        if (doc.sections[id]!.type == WebworkSectionType.password) {
          expect(fragment, isNull);
          continue;
        }
        expectMatchesSchema(
          sectionSchema,
          fragment!,
          what: 'KDBX entry $id (${entry.label})',
        );
        expect(fragment, codec.encode(doc.sections[id]!),
            reason: '§2.4: the fragment is byte-identical across modes');
        validated++;
      }
      expect(validated, WebworkSectionType.values.length - 1);
    });
  });
}
