/// wonecodeprpd2 — `KdbxFile.isDirty` cannot see meta changes, and nothing
/// here may ask it.
///
/// Measured against the fork this package pins (`tom/2.4.2-patches`):
/// `KdbxFile.isDirty` is `dirtyObjects.isNotEmpty`, `dirtyObjects` holds
/// `KdbxObject`s, and `KdbxObject` is groups and entries. Meta is a `KdbxNode`,
/// not a `KdbxObject`, so a write to `meta.customData` registers nothing — and
/// meta custom-data is where this format keeps every document-scoped key:
/// `webwork.rootEntry`, `webwork.formatVersion`, `webwork.version` and the §8.4
/// `webwork.conflicts` list. A document whose only change this cycle is a
/// version bump or a conflict record is a document `isDirty` calls clean.
///
/// The gap runs the other way too: `onSaved` cleans `dirtyObjects` only, so
/// `meta.isDirty` — set from birth by `KdbxNode.create` — stays true for the
/// life of the file. Neither flag means what its name says about meta.
///
/// The decision (wonecodeprpd2): **leave the fork alone and never consult the
/// flag here.** Registering meta with the file would change when `isDirty`
/// fires for every consumer of the fork, TomPass included, which is not a
/// change to make while closing wave 1 — and nothing in this package needs the
/// flag, because `KdbxFile.save()` serializes unconditionally and so does
/// `WebworkKdbxDocumentCodec.serialize`. What has to be prevented is the obvious
/// later "optimization": save only if dirty. The last test names that at the
/// source level; the first three keep the measurement from turning back into
/// folklore.
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';

Credentials get _creds => Credentials(ProtectedValue.fromString('pw'));

void main() {
  group('WONECODEPRPD2 the fork\'s dirty flag, measured', () {
    test('1: a meta custom-data write after save leaves isDirty false [0929]',
        () async {
      final file = KdbxFormat().create(_creds, 'probe');
      await file.save();
      expect(file.isDirty, isFalse, reason: 'baseline: saved, nothing dirty');

      file.body.meta.customData['webwork.version'] = '7';

      expect(file.isDirty, isFalse,
          reason: 'meta is a KdbxNode, not a KdbxObject — never registered');
      expect(file.dirtyObjects, isEmpty);
      // The write is real: a save carries it, so the flag is wrong, not the
      // write.
      final back = await KdbxFormat().read(await file.save(), _creds);
      expect(back.body.meta.customData['webwork.version'], '7');
    });

    test('2: an entry change is what isDirty sees [0929]', () async {
      final file = KdbxFormat().create(_creds, 'probe');
      await file.save();
      final entry = KdbxEntry.create(file, file.body.rootGroup);
      file.body.rootGroup.addEntry(entry);
      expect(file.isDirty, isTrue);
      await file.save();
      expect(file.isDirty, isFalse, reason: 'onSaved cleans objects');
    });

    test('3: meta.isDirty is set from birth and no save clears it [0929]',
        () async {
      final file = KdbxFormat().create(_creds, 'probe');
      expect(file.body.meta.isDirty, isTrue);
      await file.save();
      expect(file.body.meta.isDirty, isTrue,
          reason: 'onSaved walks dirtyObjects, which never holds meta');
    });
  });

  group('WONECODEPRPD2 the rule', () {
    test('4: no KDBX code in this package reads the file\'s dirty flag [0929]',
        () {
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
          final line = lines[i];
          final code = line.replaceFirst(RegExp(r'//.*$'), '');
          if (RegExp(r'\.isDirty\b|dirtyObjects|dirtyObjectsChanged')
              .hasMatch(code)) {
            offenders.add('${p.basename(file.path)}:${i + 1}: $line');
          }
        }
      }
      expect(offenders, isEmpty,
          reason: 'KdbxFile.isDirty cannot see meta changes (tests 1 and 3), '
              'so a "save only if dirty" here would drop a version bump or a '
              '§8.4 conflict record. Save unconditionally; the CAS decides '
              'whether the write was needed.');
    });
  });
}
