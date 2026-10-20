/// woneqrb7 — a part that could not be read is said, and a broken root
/// refuses the open (D33 §2.5, D1 §5.3).
///
/// woneqr32 made a tab in a block scalar's indentation a per-part load error:
/// the rest of the document loads and the broken part stays on disk. Two
/// things were still unsaid. A broken **root** loaded as a document whose
/// `root` threw later, which no caller could report against the file; both
/// stores now refuse the load naming the container, the part and the line. And
/// a reference to the missing section read as a broken reference, which an
/// author would try to mend; `unresolvedFrom` now says `unreadablePart` with
/// the error attached, so the shell can mark a file to fix.
library;

import 'dart:convert';

import 'package:test/test.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';

const idRoot = 'b7000000-0000-4000-8000-000000000001';
const idScript = 'b7000000-0000-4000-8000-000000000002';
const idOther = 'b7000000-0000-4000-8000-000000000003';
const idMissing = 'b7000000-0000-4000-8000-000000000004';

final t0 = DateTime.utc(2026, 10, 5, 9, 0, 0);

const broken = '  source: |\n    a();\n\tb();\n';
const sound = '  source: |\n    a();\n';

WebworkSection script(String id, String headline,
        {List<WebworkChild> children = const []}) =>
    WebworkSection(
      id: id,
      headline: headline,
      type: WebworkSectionType.script,
      created: t0,
      modified: t0,
      children: children,
      content: {'language': 'dart', 'source': 'a();\n'},
    );

/// Root (a script, so its part has a block scalar) ▸ Script, Notes.
WebworkDocument fixture() {
  final doc = WebworkDocument(rootId: idRoot);
  doc.attachSection(script(idRoot, 'Root', children: [
    WebworkChild(ref: WebworkRef(sectionId: idScript)),
    WebworkChild(ref: WebworkRef(sectionId: idOther)),
  ]));
  doc.attachSection(script(idScript, 'Script'));
  doc.attachSection(WebworkSection(
    id: idOther,
    headline: 'Notes',
    type: WebworkSectionType.text,
    created: t0,
    modified: t0,
    content: {'text': 'untouched'},
  ));
  doc.markClean();
  return doc;
}

int lineOfTab(String text) =>
    text.split('\n').indexWhere((l) => l.startsWith('\t')) + 1;

String bundleFileOf(TomMemoryBundleMedium medium, String prefix) =>
    medium.files.keys
        .singleWhere((f) => f.startsWith('$prefix--') && !f.contains('/'));

/// Hand-breaks the part [file] of [medium]; returns the line of the tab.
int breakBundlePart(TomMemoryBundleMedium medium, String file) {
  final handBroken =
      utf8.decode(medium.files[file]!).replaceFirst(sound, broken);
  medium.files[file] = utf8.encode(handBroken);
  return lineOfTab(handBroken);
}

KdbxEntry entryOf(KdbxFile file, String id) => file.body.rootGroup.entries
    .singleWhere((e) => tomCanonicalFromKdbxUuid(e.uuid) == id);

/// Hand-breaks the entry [id] of [file]; returns the line of the tab.
int breakKdbxEntry(KdbxFile file, String id) {
  final entry = entryOf(file, id);
  final handBroken = entry
      .getString(WebworkKdbxStore.keyContent)!
      .getText()!
      .replaceFirst(sound, broken);
  entry.setString(WebworkKdbxStore.keyContent, PlainValue(handBroken));
  return lineOfTab(handBroken);
}

void main() {
  final credentials = Credentials(ProtectedValue.fromString('woneqrb7'));
  const store = WebworkBundleStore();

  group('woneqrb7 a broken root refuses the open (D1 §5.3)', () {
    test('WONEQRB7-1 bundle: the load throws naming container, part and line '
        '[1005]', () async {
      final medium = TomMemoryBundleMedium();
      await store.save(fixture(), medium);
      final file = bundleFileOf(medium, 'root');
      final line = breakBundlePart(medium, file);

      expect(
        () => store.load(medium, locator: 'mydoc.webwork'),
        throwsA(isA<WebworkFormatException>()
            .having((e) => e.location, 'location', 'mydoc.webwork')
            .having((e) => e.sectionId, 'sectionId', idRoot)
            .having((e) => e.message, 'message',
                'the root section $idRoot could not be read: $file, line '
                '$line: ${WebworkBlockScalarTabException.cause}')
            .having((e) => e.toString(), 'toString',
                allOf(contains('in mydoc.webwork'), contains('line $line')))),
      );
      // A broken root is not a WebworkPartLoadError the open can carry.
      expect(medium.files[file], isNotNull, reason: 'nothing was written');
    });

    test('WONEQRB7-2 KDBX: the read throws naming container, entry and line '
        '[1005]', () {
      final kdbx = WebworkKdbxStore();
      final file = kdbx.create(fixture(), credentials);
      final line = breakKdbxEntry(file, idRoot);

      expect(
        () => kdbx.read(file, locator: 'mydoc.webwork.kdbx'),
        throwsA(isA<WebworkFormatException>()
            .having((e) => e.location, 'location', 'mydoc.webwork.kdbx')
            .having((e) => e.sectionId, 'sectionId', idRoot)
            .having((e) => e.message, 'message',
                'the root section $idRoot could not be read: $idRoot, line '
                '$line: ${WebworkBlockScalarTabException.cause}')),
      );
    });

    test('WONEQRB7-3: the refusal is the error\'s own, and carries what the '
        'error does [1005]', () {
      const error = WebworkPartLoadError(
        container: 'c.webwork',
        part: 'root--b7000000.webwork.yaml',
        sectionId: idRoot,
        line: 9,
        cause: 'tab',
      );
      expect(error.detail, 'root--b7000000.webwork.yaml, line 9: tab');
      expect(error.message, 'c.webwork: root--b7000000.webwork.yaml, line 9: tab');
      final refusal = error.rootRefusal;
      expect(refusal.location, 'c.webwork');
      expect(refusal.sectionId, idRoot);
      expect(refusal.message, contains(error.detail));
      // Without a line, no ", line".
      expect(
        const WebworkPartLoadError(part: 'p', sectionId: 'x', cause: 'c')
            .rootRefusal
            .message,
        'the root section x could not be read: p: c',
      );
    });
  });

  group('woneqrb7 a broken non-root part loads with the error listed', () {
    test('WONEQRB7-4 bundle and KDBX: the error names the part and line, the '
        'root is there, and a save keeps the part [1005]', () async {
      final medium = TomMemoryBundleMedium();
      await store.save(fixture(), medium);
      final file = bundleFileOf(medium, 'script');
      final line = breakBundlePart(medium, file);
      final doc = await store.load(medium, locator: 'mydoc.webwork');
      expect(doc.root.id, idRoot);
      expect(doc.sections.containsKey(idScript), isFalse);
      final error = doc.partLoadErrors.single;
      expect(error.part, file);
      expect(error.sectionId, idScript);
      expect(error.line, line);
      expect(error.detail,
          '$file, line $line: ${WebworkBlockScalarTabException.cause}');
      await store.save(doc, medium);
      expect(utf8.decode(medium.files[file]!), contains('\tb();'),
          reason: 'left as it is');

      final kdbx = WebworkKdbxStore();
      final kfile = kdbx.create(fixture(), credentials);
      final kline = breakKdbxEntry(kfile, idScript);
      final kdoc = kdbx.read(kfile, locator: 'mydoc.webwork.kdbx');
      expect(kdoc.root.id, idRoot);
      expect(kdoc.partLoadErrors.single.line, kline);
      expect(kdoc.partLoadErrors.single.part, idScript);
      kdbx.writeInto(kdoc, kfile);
      expect(
          entryOf(kfile, idScript)
              .getString(WebworkKdbxStore.keyContent)!
              .getText(),
          contains('\tb();'));
    });
  });

  group('woneqrb7 unresolvedFrom reports the unreadable part', () {
    test('WONEQRB7-5: an internal reference to the section is unreadablePart '
        'with the error, line and cause; a missing section is still '
        'missingSection [1005]', () async {
      final medium = TomMemoryBundleMedium();
      await store.save(fixture(), medium);
      final file = bundleFileOf(medium, 'script');
      final line = breakBundlePart(medium, file);
      final doc = await store.load(medium, locator: 'mydoc.webwork');
      const resolver = WebworkNoExternalDocuments();

      expect(doc.resolveRef(const WebworkRef.section(idScript)), isNull);
      final miss =
          resolver.unresolvedFrom(doc, const WebworkRef.section(idScript))!;
      expect(miss.reason, WebworkUnresolvedReason.unreadablePart);
      expect(miss.partLoadError, same(doc.partLoadErrors.single));
      expect(miss.label, 'section could not be read: #$idScript');
      expect(
        miss.message,
        'Section #$idScript could not be read — mydoc.webwork: $file, line '
        '$line: ${WebworkBlockScalarTabException.cause}. Fix the part where '
        'it is stored and reopen the document.',
      );
      expect(miss.toString(), contains('unreadablePart'));

      // The other two absences are unchanged.
      expect(
          resolver
              .unresolvedFrom(doc, const WebworkRef.section(idMissing))!
              .reason,
          WebworkUnresolvedReason.missingSection);
      expect(resolver.unresolvedFrom(doc, const WebworkRef.section(idOther)),
          isNull);

      // A clone carries the errors, so a copy answers the same.
      expect(
          resolver
              .unresolvedFrom(doc.clone(), const WebworkRef.section(idScript))!
              .reason,
          WebworkUnresolvedReason.unreadablePart);
    });

    test('WONEQRB7-6: a reference from another loaded document into the '
        'section is unreadablePart too, with the locator [1005]', () async {
      final medium = TomMemoryBundleMedium();
      await store.save(fixture(), medium);
      breakBundlePart(medium, bundleFileOf(medium, 'script'));
      final broken = await store.load(medium, locator: 'a/mydoc.webwork');
      final holder = WebworkDocument.of(rootId: idOther, sections: [
        WebworkSection(
          id: idOther,
          headline: 'Holder',
          type: WebworkSectionType.container,
          children: [
            WebworkChild(ref: WebworkRef.parse('mydoc.webwork#$idScript')),
          ],
        ),
      ]);
      final resolver = WebworkOpenDocuments({
        'a/holder.webwork': holder,
        'a/mydoc.webwork': broken,
      });
      final miss = resolver.unresolvedFrom(
          holder, holder.sections[idOther]!.children.single.ref)!;
      expect(miss.reason, WebworkUnresolvedReason.unreadablePart);
      expect(miss.locator, 'a/mydoc.webwork');
      expect(miss.partLoadError!.sectionId, idScript);
      expect(miss.label, 'section could not be read: mydoc.webwork#$idScript');
      // Not loaded is still not loaded: the part is only known once it is.
      expect(
          WebworkOpenDocuments({'a/holder.webwork': holder})
              .unresolvedFrom(
                  holder, holder.sections[idOther]!.children.single.ref)!
              .reason,
          WebworkUnresolvedReason.notLoaded);
    });
  });
}
