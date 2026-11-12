/// wonecodeprpd2 — what a `.webwork.kdbx` save relies on, with no dirty flag.
///
/// `tom_kdbx_store`'s KDBX types keep no dirty flag: a save serializes the
/// whole container, and whether a write was needed is the CAS's question, not
/// the file's. What Webwork relies on instead is narrower and is held here
/// across a real save and re-read (kpass1):
///
/// - a write of a document whose section did not change pushes no history
///   onto that section's entry, and a changed one pushes exactly one — the
///   store compares before it writes, so per-entry history is the per-section
///   history D1 §6 promises and not a snapshot per save;
/// - document-scoped keys live in meta custom-data (`webwork.rootEntry`,
///   `webwork.formatVersion`, the §8.4 `webwork.conflicts` list), which belongs
///   to no entry, and a save carries a change there even when no entry changed.
///
/// The old library's flag missed exactly that second case (its `isDirty` never
/// saw meta), which is why the rule was "never save only if dirty". The new
/// types have no flag to consult, so the rule holds by construction; the last
/// test keeps the KDBX code from growing one of its own.
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';

const _idRoot = 'd2000000-1111-4a5b-8c6d-000000000000';
const _idA = 'd2000000-2222-4a5b-8c6d-00000000000a';
const _idB = 'd2000000-2222-4a5b-8c6d-00000000000b';
final _t0 = DateTime.utc(2026, 11, 12, 12);

Credentials get _key => Credentials(ProtectedValue.fromString('wonecodeprpd2'));

WebworkDocument _doc({String bodyA = 'alpha', String bodyB = 'beta'}) {
  final doc = WebworkDocument(rootId: _idRoot);
  doc.attachSection(WebworkSection(
    id: _idRoot,
    headline: 'Handbook',
    type: WebworkSectionType.container,
    created: _t0,
    children: const [
      WebworkChild(ref: WebworkRef(sectionId: _idA)),
      WebworkChild(ref: WebworkRef(sectionId: _idB)),
    ],
  ));
  for (final (id, body) in [(_idA, bodyA), (_idB, bodyB)]) {
    doc.attachSection(WebworkSection(
      id: id,
      headline: 'Section $id',
      type: WebworkSectionType.text,
      created: _t0,
      content: {'text': body},
    ));
  }
  return doc;
}

KdbxEntry _entry(KdbxFile file, String sectionId) => file.body.rootGroup
    .getAllEntries()
    .singleWhere((e) => tomCanonicalFromKdbxUuid(e.uuid) == sectionId);

void main() {
  group('WONECODEPRPD2 a .webwork.kdbx save without a dirty flag', () {
    test('1: after a save and re-read, rewriting an unchanged document pushes '
        'no history [1112]', () async {
      final store = WebworkKdbxStore();
      final bytes = await store.saveBytes(store.create(_doc(), _key));
      final file = await store.load(bytes, _key);

      store.writeInto(_doc(), file);
      final again = await store.load(await store.saveBytes(file), _key);

      expect(_entry(again, _idA).history, isEmpty);
      expect(_entry(again, _idB).history, isEmpty);
    });

    test('2: only the changed section gains one history snapshot, holding '
        'its previous content [1112]', () async {
      final store = WebworkKdbxStore();
      final bytes = await store.saveBytes(store.create(_doc(), _key));
      final file = await store.load(bytes, _key);

      store.writeInto(_doc(bodyA: 'alpha, edited'), file);
      final again = await store.load(await store.saveBytes(file), _key);

      expect(_entry(again, _idA).history, hasLength(1));
      expect(_entry(again, _idB).history, isEmpty,
          reason: 'an untouched section is not rewritten');
      final previous = _entry(again, _idA)
          .history
          .single
          .getString(WebworkKdbxStore.keyContent)
          ?.getText();
      expect(previous, contains('alpha'));
      expect(previous, isNot(contains('edited')));
      expect(store.read(again).sections[_idA]!.content['text'],
          'alpha, edited');
    });

    test('3: a save carries a meta custom-data change when no entry changed '
        '[1112]', () async {
      final store = WebworkKdbxStore();
      final file = await store.load(
          await store.saveBytes(store.create(_doc(), _key)), _key);

      file.body.meta.customData['webwork.probe'] = '7';
      final again = await store.load(await store.saveBytes(file), _key);

      expect(again.body.meta.customData['webwork.probe'], '7');
      expect(_entry(again, _idA).history, isEmpty);
    });
  });

  group('WONECODEPRPD2 the rule', () {
    test('4: no KDBX code in this package keeps or consults a dirty flag '
        '[1112]', () {
      final dir = Directory(p.join('lib', 'src', 'kdbx'));
      final files = dir
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'))
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));
      // Anti-vacuity: the seam this guards must exist to be guarded.
      expect(files.map((f) => p.basename(f.path)),
          contains('kdbx_document_codec.dart'));

      final offenders = <String>[];
      for (final file in files) {
        final lines = file.readAsLinesSync();
        for (var i = 0; i < lines.length; i++) {
          final code = lines[i].replaceFirst(RegExp(r'//.*$'), '');
          if (RegExp(r'\bisDirty\b|dirtyObjects').hasMatch(code)) {
            offenders.add('${p.basename(file.path)}:${i + 1}: ${lines[i]}');
          }
        }
      }
      expect(offenders, isEmpty,
          reason: 'a save serializes the whole container and the CAS decides '
              'whether the write was needed; a "save only if dirty" would '
              'drop a change that lives in meta custom-data (test 3).');
    });
  });
}
