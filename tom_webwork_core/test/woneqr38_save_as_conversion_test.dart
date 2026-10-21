/// woneqr38 — D4 §4.4 Save as, the core half: D1 §9 conversion.
///
/// What these pin:
///
/// - a → b → a keeps every UUID and every fragment byte — directory ↔ ZIP as
///   a byte-for-byte repackaging of the stored container (manifest and
///   `.history/` too), and directory → KDBX → directory through the codecs;
/// - a model with unsaved changes is saved over the stored copy, so the
///   source's history is carried and only changed sections are rewritten;
/// - KDBX → bundle strips every password section, records the D1 §9.3
///   warnings, and — once the model is brought level — drops them from it as
///   part of the one Save-as history entry;
/// - a KDBX target is written with the key registered for it (P8);
/// - the document's own relative locators are re-relativized for a move, and
///   another open document's references follow the converted document as one
///   undo group;
/// - the refusals: same locator, an occupied target, a format nobody codes;
/// - `runProvisionalGroup`, the model primitive the Save as runs in.
library;

import 'dart:convert';
import 'package:test/test.dart';
import 'package:tom_basics/diagnostics.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_crypto/protected_value.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_core_storage/testing.dart';

const idRoot = '38000000-0000-4000-8000-000000000001';
const idIntro = '38000000-0000-4000-8000-000000000002';
const idNotes = '38000000-0000-4000-8000-000000000003';
const idPw = '38000000-0000-4000-8000-000000000004';
const idOther = '38000000-0000-4000-8000-0000000000a1';
const idOtherText = '38000000-0000-4000-8000-0000000000a2';
const idRemote = '38000000-0000-4000-8000-0000000000b1';

final t0 = DateTime.utc(2026, 10, 3, 9);

WebworkSection container(String id, String headline,
        {List<WebworkChild> children = const []}) =>
    WebworkSection(
      id: id,
      headline: headline,
      type: WebworkSectionType.container,
      created: t0,
      modified: t0,
      children: children,
    );

WebworkSection text(String id, String headline, {String? embed}) =>
    WebworkSection(
      id: id,
      headline: headline,
      type: WebworkSectionType.text,
      created: t0,
      modified: t0,
      content: {
        'format': webworkDocFormat,
        'blocks': [
          {
            'id': 'p-$id',
            'type': 'paragraph',
            'data': {
              'delta': [
                {'insert': headline},
              ],
            },
          },
          if (embed != null)
            {
              'id': 'e-$id',
              'type': webworkEmbedBlockType,
              'data': {webworkEmbedRefKey: embed},
            },
        ],
      },
    );

WebworkChild slot(String ref) => WebworkChild(ref: WebworkRef.parse(ref));

WebworkDocument seed({bool withPassword = false, String? externalRef}) =>
    WebworkDocument.of(rootId: idRoot, sections: [
      container(idRoot, 'Handbook', children: [
        slot('#$idIntro'),
        slot('#$idNotes'),
        if (withPassword) slot('#$idPw'),
        if (externalRef != null) slot(externalRef),
      ]),
      text(idIntro, 'Intro'),
      text(idNotes, 'Notes'),
      if (withPassword)
        WebworkSection(
          id: idPw,
          headline: 'Server root',
          type: WebworkSectionType.password,
          created: t0,
          modified: t0,
          content: {'username': 'root', 'password': TomProtectedValue.of('hunter2')},
        ),
    ]);

/// Every member of [locator]'s stored bundle as text.
Map<String, String> filesOf(TomMemoryRemote remote, String locator) {
  final snapshot = remote.snapshot(locator);
  final single = snapshot[TomChangeset.containerPath];
  final files = single == null
      ? snapshot
      : TomMemoryBundleMedium.fromZip(single).files;
  return {for (final e in files.entries) e.key: utf8.decode(e.value)};
}

/// The section fragments alone — what D1 §9.5's "every fragment byte" is.
Map<String, String> fragmentsOf(TomMemoryRemote remote, String locator) => {
      for (final e in filesOf(remote, locator).entries)
        if (!e.key.startsWith('.history/') && e.key != 'webwork.yaml')
          e.key: e.value,
    };

class Harness {
  final remote = TomMemoryRemote();
  late final storage = TomMemoryStorage(remote);
  final keys = TomKdbxKeyProvider();
  late final store = WebworkDocumentStore(
    backends: [storage],
    codecs: [
      const WebworkBundleDocumentCodec(),
      WebworkKdbxDocumentCodec(keys: keys),
    ],
  );

  Future<WebworkOpenDocument> created(String locator, WebworkDocument doc) async {
    await store.create(locator, doc, now: t0);
    return store.open(locator);
  }

  /// Converts and brings the model level, as the shell does.
  Future<WebworkConversionResult> convert(
    WebworkOpenDocument source,
    String target,
  ) async {
    final result = await store.convert(source, target, now: t0);
    webworkConcludeConversion(result);
    return result;
  }
}

void main() {
  group('WONEQR38 a → b → a', () {
    test('WONEQR38-1: directory → ZIP → directory is byte-for-byte', () async {
      final h = Harness();
      const dir = 'mem:/w/handbook.webwork';
      const zip = 'mem:/w/handbook.webwork.zip';
      const back = 'mem:/w/copy/handbook.webwork';
      final open = await h.created(dir, seed());
      // A second save, so `.history/` holds something to carry.
      open.document.updateContent(idIntro, text(idIntro, 'Intro v2').content);
      await h.store.save(open, now: t0.add(const Duration(minutes: 1)));
      final before = filesOf(h.remote, dir);
      expect(before.keys.where((k) => k.startsWith('.history/')), isNotEmpty);

      final toZip = await h.convert(open, zip);
      expect(toZip.repackaged, isTrue);
      expect(filesOf(h.remote, zip), before);

      final reopened = await h.store.open(zip);
      final toDir = await h.convert(reopened, back);
      expect(toDir.repackaged, isTrue);
      expect(filesOf(h.remote, back), before,
          reason: 'manifest, every fragment and .history/ byte-identical');
      // Repackaging is not a save (D1 §9.2): the counter did not move.
      expect(toDir.version, open.document.version);
      // The source is untouched.
      expect(filesOf(h.remote, dir), before);
    });

    test('WONEQR38-2: directory → KDBX → directory keeps every UUID and '
        'every fragment byte', () async {
      final h = Harness();
      const dir = 'mem:/w/handbook.webwork';
      const kdbx = 'mem:/w/handbook.webwork.kdbx';
      const back = 'mem:/w/back/handbook.webwork';
      h.keys.registerKeyFor(kdbx, const TomKeyMaterial(passphrase: 'k38'));
      final open = await h.created(dir, seed());
      final fragments = fragmentsOf(h.remote, dir);

      final toKdbx = await h.convert(open, kdbx);
      expect(toKdbx.repackaged, isFalse);
      final encrypted = await h.store.open(kdbx);
      expect(encrypted.document.sections.keys.toSet(),
          {idRoot, idIntro, idNotes});

      await h.convert(encrypted, back);
      expect(fragmentsOf(h.remote, back), fragments);
    });
  });

  group('WONEQR38 unsaved changes', () {
    test('WONEQR38-3: a ZIP with unsaved changes is saved over its stored copy '
        '— history carried, only the edit rewritten', () async {
      final h = Harness();
      const zip = 'mem:/w/handbook.webwork.zip';
      const dir = 'mem:/w/handbook.webwork';
      final open = await h.created(zip, seed());
      open.document.updateContent(idIntro, text(idIntro, 'Intro v2').content);
      await h.store.save(open, now: t0.add(const Duration(minutes: 1)));
      final stored = filesOf(h.remote, zip);
      final savedVersion = open.document.version;
      open.document.updateContent(idNotes, text(idNotes, 'Notes v2').content);
      expect(open.document.dirty, isTrue);

      final result = await h.convert(open, dir);
      expect(result.repackaged, isFalse);
      final written = filesOf(h.remote, dir);
      // Every history file the source held, byte for byte.
      for (final entry in stored.entries) {
        if (entry.key.startsWith('.history/')) {
          expect(written[entry.key], entry.value, reason: entry.key);
        }
      }
      // The unchanged section is the stored fragment; the edited one is new,
      // and its stored version went to `.history/`.
      final introFile = stored.keys.firstWhere((k) => k.contains('intro'));
      expect(written[introFile], stored[introFile]);
      expect(
        written.keys.where((k) => k.startsWith('.history/$idNotes/')),
        isNotEmpty,
      );
      // A conversion with unsaved changes is a save (D1 §9.5).
      expect(result.version, savedVersion + 1);
      expect(result.handle.document.dirty, isFalse);
      expect(open.locator, zip, reason: 'the source handle is not moved');
      expect(result.handle.locator, dir);
      expect(identical(result.handle.document, open.document), isTrue);
    });

    test('WONEQR38-4: a source that moved on since it was read is serialized '
        'whole, not repackaged', () async {
      final h = Harness();
      const dir = 'mem:/w/handbook.webwork';
      final open = await h.created(dir, seed());
      // Another device saves.
      final other = await h.store.open(dir);
      other.document.updateHeadline(idNotes, 'Elsewhere');
      await h.store.save(other);

      final result = await h.convert(open, 'mem:/w/handbook.webwork.zip');
      expect(result.repackaged, isFalse);
      final converted = await h.store.open('mem:/w/handbook.webwork.zip');
      expect(converted.document.sections[idNotes]!.headline, 'Notes');
    });
  });

  group('WONEQR38 passwords and keys', () {
    test('WONEQR38-5: KDBX → bundle strips the password section, records the '
        'warning, and drops it from the model in the Save-as entry', () async {
      final h = Harness();
      const kdbx = 'mem:/w/vault.webwork.kdbx';
      const dir = 'mem:/w/vault.webwork';
      h.keys.registerKeyFor(kdbx, const TomKeyMaterial(passphrase: 'k38'));
      final open = await h.created(kdbx, seed(withPassword: true));
      final undo = WebworkUndoStack(open.document);

      final result = await open.document
          .runProvisionalGroup<WebworkConversionResult>(
        'Save as',
        prepare: () {},
        settle: () => h.store.convert(open, dir, now: t0),
        conclude: webworkConcludeConversion,
      );
      expect(result!.warnings, hasLength(1));
      expect(result.warnings.single, contains(idPw));
      expect(filesOf(h.remote, dir)['webwork.yaml'], contains(idPw),
          reason: 'D1 §9.3 step 3: the manifest records the warning');
      expect(fragmentsOf(h.remote, dir).values.join(), isNot(contains('hunter2')));

      // The model now matches what was written.
      expect(open.document.sections.containsKey(idPw), isFalse);
      expect(
        open.document.root.children.map((c) => c.ref.sectionId),
        isNot(contains(idPw)),
      );
      expect(open.document.dirty, isFalse);
      // The KDBX original keeps it.
      final original = await h.store.open(kdbx);
      expect(original.document.sections.containsKey(idPw), isTrue);

      // One entry; undoing it brings the section back as unsaved work.
      expect(undo.undoCount, 1);
      await undo.undo();
      expect(open.document.sections.containsKey(idPw), isTrue);
      expect(open.document.dirty, isTrue);
    });

    test('WONEQR38-6: a KDBX target is written with the key registered for '
        'it, and asks for one when there is none', () async {
      final h = Harness();
      const dir = 'mem:/w/plain.webwork';
      const kdbx = 'mem:/w/plain.webwork.kdbx';
      final open = await h.created(dir, seed());

      await expectLater(
        h.store.convert(open, kdbx),
        throwsA(isA<TomKeyRequiredException>()),
      );
      expect(h.remote.exists(kdbx), isFalse);

      h.keys.registerKeyFor(kdbx, const TomKeyMaterial(passphrase: 'own'));
      await h.convert(open, kdbx);
      final other = TomKdbxKeyProvider()
        ..registerKeyFor(kdbx, const TomKeyMaterial(passphrase: 'own'));
      final reader = WebworkDocumentStore(
        backends: [h.storage],
        codecs: [WebworkKdbxDocumentCodec(keys: other)],
      );
      final reopened = await reader.open(kdbx);
      expect(reopened.document.sections.keys.toSet(),
          {idRoot, idIntro, idNotes});
    });
  });

  group('WONEQR38 locators', () {
    test('WONEQR38-7: a move re-relativizes the document\'s own locators', () {
      final doc = WebworkDocument.of(rootId: idRoot, sections: [
        container(idRoot, 'Root', children: [
          slot('lib/other.webwork#$idOther'),
          slot('/abs/elsewhere.webwork#$idOther'),
          slot('handbook.webwork#$idIntro'),
          slot('github:o/r/x.webwork#$idRemote'),
          slot('#$idIntro'),
        ]),
        text(idIntro, 'Intro', embed: 'lib/other.webwork#$idOtherText'),
      ]);
      final changed = webworkRelocateReferences(
        doc,
        from: '/w/handbook.webwork',
        to: '/w/archive/handbook.webwork.zip',
      );
      expect(changed, {idRoot, idIntro});
      expect(
        [for (final c in doc.root.children) c.ref.encode()],
        [
          '../lib/other.webwork#$idOther',
          '/abs/elsewhere.webwork#$idOther',
          // A locator naming the document itself names where it now is.
          'handbook.webwork.zip#$idIntro',
          // Another backend: left as written (D3 §2.2).
          'github:o/r/x.webwork#$idRemote',
          // Internal: never touched (D1 §9.1).
          '#$idIntro',
        ],
      );
      expect(webworkBodyRefs(doc.sections[idIntro]!).single.encode(),
          '../lib/other.webwork#$idOtherText');

      // A conversion in place changes nothing.
      expect(
        webworkRelocateReferences(doc,
            from: '/w/a.webwork', to: '/w/a.webwork.zip'),
        isEmpty,
      );
    });

    test('WONEQR38-8: another open document follows the converted one, as one '
        'undo group', () async {
      final other = WebworkDocument.of(rootId: idOther, sections: [
        container(idOther, 'Other', children: [
          slot('../handbook.webwork#$idIntro'),
          slot('/w/handbook.webwork#$idNotes'),
          slot('../unrelated.webwork#$idNotes'),
        ]),
        text(idOtherText, 'Text', embed: '../handbook.webwork#$idNotes'),
      ]);
      other.markClean();
      final undo = WebworkUndoStack(other);
      final changed = webworkRetargetReferences(
        other,
        holderLocator: '/w/sub/other.webwork',
        from: '/w/handbook.webwork',
        to: '/w/handbook.webwork.kdbx',
      );
      expect(changed, {idOther, idOtherText});
      expect([for (final c in other.root.children) c.ref.encode()], [
        '../handbook.webwork.kdbx#$idIntro',
        '/w/handbook.webwork.kdbx#$idNotes',
        '../unrelated.webwork#$idNotes',
      ]);
      expect(webworkBodyRefs(other.sections[idOtherText]!).single.encode(),
          '../handbook.webwork.kdbx#$idNotes');
      expect(other.dirty, isTrue);

      expect(undo.undoCount, 1);
      expect(undo.manager.nextUndoLabel, webworkRetargetLabel);
      await undo.undo();
      expect([for (final c in other.root.children) c.ref.encode()], [
        '../handbook.webwork#$idIntro',
        '/w/handbook.webwork#$idNotes',
        '../unrelated.webwork#$idNotes',
      ]);
      expect(webworkBodyRefs(other.sections[idOtherText]!).single.encode(),
          '../handbook.webwork#$idNotes');

      // A target on another backend is not followed.
      expect(
        webworkRetargetReferences(other,
            holderLocator: '/w/sub/other.webwork',
            from: '/w/handbook.webwork',
            to: 'github:o/r/handbook.webwork'),
        isEmpty,
      );
    });
  });

  group('WONEQR38 refusals', () {
    test('WONEQR38-9: the same locator, an occupied target and an uncoded '
        'format are refused before anything is written', () async {
      final h = Harness();
      const dir = 'mem:/w/handbook.webwork';
      final open = await h.created(dir, seed());
      await h.created('mem:/w/taken.webwork.zip', seed());
      final commits = h.remote.commits.length;

      await expectLater(h.store.convert(open, dir),
          throwsA(isA<TomStorageException>()));
      await expectLater(
        h.store.convert(open, 'mem:/w/taken.webwork.zip'),
        throwsA(isA<TomStorageException>().having(
            (e) => e.message, 'message', contains('already stored'))),
      );
      final plainOnly = WebworkDocumentStore(backends: [h.storage]);
      await expectLater(
        plainOnly.convert(open, 'mem:/w/handbook.webwork.kdbx'),
        throwsA(isA<TomStorageException>().having(
            (e) => e.message, 'message', contains('No document codec'))),
      );
      expect(h.remote.commits.length, commits);
    });
  });

  group('WONEQR38 runProvisionalGroup', () {
    WebworkDocument clean() => seed()..markClean();

    test('WONEQR38-10: null withdraws the preparation and restores dirty',
        () async {
      final doc = clean();
      final undo = WebworkUndoStack(doc);
      final result = await doc.runProvisionalGroup<String>(
        'Save as',
        prepare: () => doc.updateHeadline(idIntro, 'Prepared'),
        settle: () async => null,
      );
      expect(result, isNull);
      expect(doc.sections[idIntro]!.headline, 'Intro');
      expect(doc.sections[idIntro]!.modified, t0);
      expect(doc.dirty, isFalse);
      expect(doc.unsavedSectionIds, isEmpty);
      expect(undo.undoCount, 0);
    });

    test('WONEQR38-11: a throw withdraws and rethrows', () async {
      final doc = clean();
      final undo = WebworkUndoStack(doc);
      await expectLater(
        doc.runProvisionalGroup<String>(
          'Save as',
          prepare: () => doc.updateHeadline(idIntro, 'Prepared'),
          settle: () async => throw StateError('refused'),
        ),
        throwsStateError,
      );
      expect(doc.sections[idIntro]!.headline, 'Intro');
      expect(doc.dirty, isFalse);
      expect(undo.undoCount, 0);
    });

    test('WONEQR38-12: a value keeps it, with conclude, as one entry',
        () async {
      final doc = clean();
      final undo = WebworkUndoStack(doc);
      final result = await doc.runProvisionalGroup<String>(
        'Save as',
        prepare: () => doc.updateHeadline(idIntro, 'Prepared'),
        settle: () async => 'landed',
        conclude: (_) => doc.updateHeadline(idNotes, 'Concluded'),
      );
      expect(result, 'landed');
      expect(undo.undoCount, 1);
      expect(undo.manager.nextUndoLabel, 'Save as');
      await undo.undo();
      expect(doc.sections[idIntro]!.headline, 'Intro');
      expect(doc.sections[idNotes]!.headline, 'Notes');
    });

    test('WONEQR38-13: a write made while settling keeps dirty as the '
        'reversal left it', () async {
      final doc = clean();
      await doc.runProvisionalGroup<String>(
        'Save as',
        prepare: () => doc.updateHeadline(idIntro, 'Prepared'),
        settle: () async {
          doc.updateHeadline(idNotes, 'Typed meanwhile');
          return null;
        },
      );
      expect(doc.sections[idIntro]!.headline, 'Intro');
      expect(doc.sections[idNotes]!.headline, 'Typed meanwhile');
      expect(doc.dirty, isTrue);
    });
  });

  test('WONEQR38-14: the conversion is logged with both locators', () async {
    final events = <TomDiagnosticEvent>[];
    final remote = TomMemoryRemote();
    final store = WebworkDocumentStore(
      backends: [TomMemoryStorage(remote)],
      diagnostics: _Sink(events),
    );
    await store.create('mem:/w/a.webwork', seed(), now: t0);
    final open = await store.open('mem:/w/a.webwork');
    await store.convert(open, 'mem:/w/a.webwork.zip');
    final logged = events.singleWhere((e) => e.operation == 'document.convert');
    expect(logged.fields['locator'], 'mem:/w/a.webwork');
    expect(logged.fields['target'], 'mem:/w/a.webwork.zip');
    expect(logged.fields['repackaged'], isTrue);
  });
}

class _Sink implements TomDiagnostics {
  final List<TomDiagnosticEvent> events;
  _Sink(this.events);

  @override
  void log(TomDiagnosticEvent event) => events.add(event);
}
