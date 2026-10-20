/// woneprp9 — document-stored scripting permissions.
///
/// The capability set of a script run stops being a hard-coded constant and
/// becomes **resolved data carried by the document**. This suite proves the
/// whole path: symmetric storage in both serializations, the open settings
/// registry that supplies the ceiling, the narrowing-only resolver, the single
/// write path, and the one key that is rejected rather than stored.
///
/// The load-bearing claim is negative — *a document can never grant a
/// capability* — so most of these tests are about what cannot happen. Two of
/// them check the source text rather than the behaviour, because "there is no
/// widening mode" is a property of the code's shape: a behavioural test can
/// only show that the widening path was not taken on the inputs it tried.
library;

import 'dart:io';

import 'package:kdbx/kdbx.dart';
import 'package:test/test.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';

import '../tool/package_seams.dart';

const idRoot = '7f3c9e21-1111-4a5b-8c6d-000000000001';
const idNote = '7f3c9e21-2222-4a5b-8c6d-000000000002';

final t0 = DateTime.utc(2026, 7, 28, 9, 0, 0);

WebworkDocument sampleDoc() {
  final doc = WebworkDocument(rootId: idRoot);
  doc.attachSection(WebworkSection(
    id: idRoot,
    headline: 'Programmable Handbook',
    type: WebworkSectionType.container,
    created: t0,
    children: [WebworkChild(ref: WebworkRef(sectionId: idNote))],
  ));
  doc.attachSection(WebworkSection(
    id: idNote,
    headline: 'Note',
    type: WebworkSectionType.text,
    created: t0,
    content: {'text': 'A note.'},
  ));
  return doc;
}

/// A document whose scripting preferences withhold `dcliBridges` for `full`.
WebworkDocument docWithPreferences() {
  final doc = sampleDoc();
  doc.updatePreferences('scripting', {
    'full': {'dcliBridges': false},
  });
  return doc;
}

Credentials get credentials => Credentials(ProtectedValue.fromString('pw'));

Directory tempDir(String name) =>
    Directory.systemTemp.createTempSync('woneprp9_$name');

void main() async {
  // ───────────────────────────────────────────────────────────────────────
  group('R1 storage — symmetric, byte-identical', () {
    test('W9-1: the bundle manifest carries a preferences: block', () async {
      final dir = tempDir('bundle');
      addTearDown(() => dir.deleteSync(recursive: true));
      await const WebworkBundleStore().save(docWithPreferences(), TomDirectoryBundleMedium(dir));

      final manifest =
          File('${dir.path}/webwork.yaml').readAsStringSync();
      expect(manifest, contains('preferences:'));
      expect(manifest, contains('dcliBridges: false'));

      final reloaded =
          await const WebworkBundleStore().load(TomDirectoryBundleMedium(dir));
      expect(reloaded.preferences['scripting'], {
        'full': {'dcliBridges': false},
      });
    });

    test('W9-2: an empty mapping writes no preferences: key at all', () async {
      final dir = tempDir('bundle_empty');
      addTearDown(() => dir.deleteSync(recursive: true));
      await const WebworkBundleStore().save(sampleDoc(), TomDirectoryBundleMedium(dir));

      final manifest = File('${dir.path}/webwork.yaml').readAsStringSync();
      expect(manifest, isNot(contains('preferences')));
      expect(
        (await const WebworkBundleStore().load(TomDirectoryBundleMedium(dir)))
            .preferences
            .isEmpty,
        isTrue,
      );
    });

    test('W9-3: KDBX stores them on the reserved …0032 entry', () async {
      final store = WebworkKdbxStore();
      final file = store.create(docWithPreferences(), credentials);

      final entry = file.body.rootGroup.entries.firstWhere(
        (e) =>
            tomCanonicalFromKdbxUuid(e.uuid) ==
            WebworkKdbxStore.preferencesEntryUuid,
      );
      expect(
        entry.getString(KdbxKey('webwork.type'))?.getText(),
        WebworkKdbxStore.preferencesEntryType,
      );
      expect(
        entry.getString(KdbxKeyCommon.TITLE)?.getText(),
        WebworkKdbxStore.preferencesEntryTitle,
      );

      final reloaded = store.read(
        await store.load(await store.saveBytes(file), credentials),
      );
      expect(reloaded.preferences['scripting'], {
        'full': {'dcliBridges': false},
      });
      // And the reserved entry never became a section.
      expect(reloaded.sections.keys,
          unorderedEquals([idRoot, idNote]));
    });

    test('W9-4: an empty mapping writes no reserved entry', () {
      final store = WebworkKdbxStore();
      final file = store.create(sampleDoc(), credentials);
      expect(
        file.body.rootGroup.entries.map((e) => tomCanonicalFromKdbxUuid(e.uuid)),
        isNot(contains(WebworkKdbxStore.preferencesEntryUuid)),
      );
    });

    test('W9-5: the two serializations agree byte-for-byte', () async {
      final doc = docWithPreferences();
      doc.updatePreferences('scripting', {
        'agent': {'timeoutMs': 5000},
        'full': {'dcliBridges': false, 'allowSave': true},
      });

      final fragment = doc.preferences.encode();

      // Mode (b): the reserved entry's webwork.content *is* the fragment.
      final file = WebworkKdbxStore().create(doc, credentials);
      final entryValue = file.body.rootGroup.entries
          .firstWhere((e) =>
              tomCanonicalFromKdbxUuid(e.uuid) ==
              WebworkKdbxStore.preferencesEntryUuid)
          .getString(KdbxKey('webwork.content'))!
          .getText();
      expect(entryValue, fragment);

      // Mode (a): the manifest block, de-indented by the two spaces the nesting
      // adds, is the same bytes. Same value, same order, same spelling.
      final dir = tempDir('symmetry');
      addTearDown(() => dir.deleteSync(recursive: true));
      await const WebworkBundleStore().save(doc, TomDirectoryBundleMedium(dir));
      final manifest = File('${dir.path}/webwork.yaml').readAsStringSync();

      final lines = manifest.split('\n');
      final start = lines.indexWhere((l) => l.trim() == 'preferences:');
      expect(start, isNot(-1));
      final block = <String>[];
      for (final line in lines.skip(start + 1)) {
        if (line.trim().isEmpty) continue;
        if (!line.startsWith('    ')) break; // left the nested block
        block.add(line.substring(4));
      }
      expect('${block.join('\n')}\n', fragment);
    });

    test('W9-6: preferences survive a round-trip through both modes', () async {
      final doc = docWithPreferences();

      final dir = tempDir('cross');
      addTearDown(() => dir.deleteSync(recursive: true));
      await const WebworkBundleStore().save(doc, TomDirectoryBundleMedium(dir));
      final viaBundle =
          await const WebworkBundleStore().load(TomDirectoryBundleMedium(dir));

      final store = WebworkKdbxStore();
      final viaKdbx = store.read(await store.load(
        await store.saveBytes(store.create(doc, credentials)),
        credentials,
      ));

      expect(viaBundle.preferences, doc.preferences);
      expect(viaKdbx.preferences, doc.preferences);
      expect(viaBundle.preferences.encode(), viaKdbx.preferences.encode());
    });

    test('W9-7: an unknown reserved entry is preserved, never a section',
        () async {
      final store = WebworkKdbxStore();
      final file = store.create(docWithPreferences(), credentials);

      // Two entries this build cannot interpret: a reserved type a later
      // specification might add, and a foreign entry with no type at all.
      for (final (uuid, type) in [
        ('00000000-0000-4000-8000-0000000000fe', 'laterReserved'),
        ('00000000-0000-4000-8000-0000000000ff', 'futureThing'),
      ]) {
        final entry = KdbxEntry.create(file, file.body.rootGroup)
          ..assignUuid(tomKdbxUuidFromCanonical(uuid));
        file.body.rootGroup.addEntry(entry);
        entry.setString(KdbxKey('webwork.type'), PlainValue(type));
        entry.setString(KdbxKey('webwork.content'), PlainValue('opaque: $type'));
      }

      final bytes = await store.saveBytes(file);
      final reopened = await store.load(bytes, credentials);
      final doc = store.read(reopened);

      // Never grew a bogus section …
      expect(doc.sections.keys, unorderedEquals([idRoot, idNote]));

      // … and a save from that document does not sweep them away.
      store.writeInto(doc, reopened);
      final after = store.read(await store.load(
        await store.saveBytes(reopened),
        credentials,
      ));
      expect(after.sections.keys, unorderedEquals([idRoot, idNote]));

      final survivors = {
        for (final e in reopened.body.rootGroup.entries)
          tomCanonicalFromKdbxUuid(e.uuid):
              e.getString(KdbxKey('webwork.content'))?.getText(),
      };
      expect(survivors['00000000-0000-4000-8000-0000000000fe'],
          'opaque: laterReserved');
      expect(survivors['00000000-0000-4000-8000-0000000000ff'],
          'opaque: futureThing');
    });
  });

  // ───────────────────────────────────────────────────────────────────────
  group('R2 the settings group — the registry is open', () {
    KdbxFile newSettings() => KdbxFormat().create(credentials, 'settings');

    test('W9-8: the scripting group is a caller, not an engine case', () {
      final settings = TomKdbxSettingsStore(newSettings(),
        namespace: webworkSettingsNamespace)..markAsSettings();
      expect(settings.isSettingsContainer, isTrue);

      final set = ScriptingPermissionSet.fromMap({
        'agent': {'timeoutMs': 5000},
      });
      settings.writeFragment('scripting', set.encode());

      expect(
        ScriptingPermissionSet.decode(settings.readFragment('scripting'))
            .forProfile(ScriptProfile.agent)
            .timeout,
        const Duration(milliseconds: 5000),
      );
    });

    test('W9-9: a group this build has never heard of works identically', () {
      // The openness claim, exercised: a group with no code anywhere in the
      // package reads and writes through the same two methods. If the registry
      // were closed, this would need an engine edit — that is the finding.
      final settings = TomKdbxSettingsStore(newSettings(),
        namespace: webworkSettingsNamespace);
      settings.writeFragment('some-future-group', 'a: 1\n');
      expect(settings.readFragment('some-future-group'), 'a: 1\n');
      expect(settings.groupNames, contains('some-future-group'));
    });

    test('W9-10: a blank fragment removes the entry', () {
      final settings = TomKdbxSettingsStore(newSettings(),
        namespace: webworkSettingsNamespace);
      settings.writeFragment('scripting', 'full:\n  allowSave: false\n');
      expect(settings.entries('scripting'), hasLength(1));
      settings.writeFragment('scripting', null);
      expect(settings.readFragment('scripting'), isNull);
    });

    test('W9-11: tokens still work, now as a consumer of the registry',
        () async {
      final settings = TomKdbxSettingsStore(newSettings(),
        namespace: webworkSettingsNamespace);
      final tokens = TomKdbxTokenStore(settings)
        ..put(const TomToken(
          host: 'github.com',
          secret: 'ghp_x',
          account: 'al-the-bear',
        ));
      expect((await tokens.tokenFor('github.com'))!.secret, 'ghp_x');
      expect(tokens.listings, const [
        TomTokenListing(host: 'github.com', account: 'al-the-bear'),
      ]);
      expect(settings.groupNames, contains('tokens'));
      tokens.remove('github.com');
      expect(await tokens.tokenFor('github.com'), isNull);
    });
  });

  // ───────────────────────────────────────────────────────────────────────
  group('R3 the resolver — narrowing only', () {
    test('W9-12: built-in defaults match the D32 §4.3.1 table', () {
      final full = ScriptPermissions.defaultsFor(ScriptProfile.full);
      expect(
        [full.dcliBridges, full.agentsApi, full.allowSave],
        [true, true, true],
      );
      final agent = ScriptPermissions.defaultsFor(ScriptProfile.agent);
      expect(
        [agent.dcliBridges, agent.agentsApi, agent.allowSave],
        [false, false, false],
      );
    });

    test('W9-13: a document withholds what the ceiling grants', () {
      final resolution = webworkResolveScriptPermissions(
        profile: ScriptProfile.full,
        document: ScriptingPermissionSet.fromMap({
          'full': {'dcliBridges': false, 'timeoutMs': 5000},
        }),
      );
      expect(resolution.resolved.dcliBridges, isFalse);
      expect(resolution.resolved.allowSave, isTrue);
      expect(resolution.resolved.timeout, const Duration(seconds: 5));
      expect(resolution.documentNarrowed, isTrue);
      expect(resolution.documentWithheld, ['dcliBridges', 'timeout']);
    });

    test('W9-14: a document asking for a capability the ceiling withholds '
        'does not get it', () {
      final resolution = webworkResolveScriptPermissions(
        profile: ScriptProfile.agent,
        // The settings layer has said nothing; the *built-in* agent defaults
        // already withhold these. The document asks for all three, loudly.
        document: ScriptingPermissionSet.fromMap({
          'agent': {
            'dcliBridges': true,
            'agentsApi': true,
            'allowSave': true,
            'timeoutMs': 3600000,
          },
        }),
      );
      expect(resolution.resolved.dcliBridges, isFalse);
      expect(resolution.resolved.agentsApi, isFalse);
      expect(resolution.resolved.allowSave, isFalse);
      // A larger requested timeout is not a grant either.
      expect(resolution.resolved.timeout,
          ScriptPermissions.defaultsFor(ScriptProfile.agent).timeout);
      // Nothing was withheld *by the document* — it withheld nothing, it asked.
      expect(resolution.documentNarrowed, isFalse);
    });

    test('W9-15: the settings layer narrows too — it cannot re-arm the '
        'agent recursion guard', () {
      final resolution = webworkResolveScriptPermissions(
        profile: ScriptProfile.agent,
        settings: ScriptingPermissionSet.fromMap({
          'agent': {'agentsApi': true},
        }),
      );
      expect(resolution.ceiling.agentsApi, isFalse);
      expect(resolution.resolved.agentsApi, isFalse);
    });

    test('W9-16: exhaustive — resolved is never above the ceiling', () {
      // The permission space is finite, so "no widening" can be checked
      // outright rather than sampled: 2^3 settings shapes × 2^3 document
      // shapes × both profiles, with every boolean stated explicitly so the
      // omission default cannot mask a widening.
      const names = ScriptPermissions.capabilityNames;
      Iterable<Map<String, Object?>> shapes() sync* {
        for (var mask = 0; mask < 1 << names.length; mask++) {
          yield {
            for (var i = 0; i < names.length; i++)
              names[i]: (mask & (1 << i)) != 0,
          };
        }
      }

      for (final profile in ScriptProfile.values) {
        final defaults = ScriptPermissions.defaultsFor(profile);
        for (final settingsShape in shapes()) {
          for (final documentShape in shapes()) {
            final r = webworkResolveScriptPermissions(
              profile: profile,
              settings:
                  ScriptingPermissionSet.fromMap({profile.name: settingsShape}),
              document:
                  ScriptingPermissionSet.fromMap({profile.name: documentShape}),
            );
            for (final name in names) {
              expect(
                r.ceiling.capability(name),
                anyOf(isFalse, isTrue),
                reason: 'sanity',
              );
              // Monotone in both directions: no layer ever turns a false true.
              expect(
                !r.ceiling.capability(name) || defaults.capability(name),
                isTrue,
                reason: '$profile/$name: settings widened the defaults',
              );
              expect(
                !r.resolved.capability(name) || r.ceiling.capability(name),
                isTrue,
                reason: '$profile/$name: the document widened the ceiling',
              );
            }
            expect(r.resolved.timeout <= r.ceiling.timeout, isTrue);
            expect(r.ceiling.timeout <= defaults.timeout, isTrue);
          }
        }
      }
    });

    test('W9-17: an omitted key leaves the layer beneath untouched', () {
      final resolution = webworkResolveScriptPermissions(
        profile: ScriptProfile.full,
        document: ScriptingPermissionSet.fromMap({'full': <String, Object?>{}}),
      );
      expect(resolution.resolved,
          ScriptPermissions.defaultsFor(ScriptProfile.full));
      expect(resolution.documentNarrowed, isFalse);
    });

    test('W9-18: STATIC — the resolver has no widening path in its source',
        () {
      final source =
          File('lib/src/scripting/script_permissions.dart').readAsStringSync();

      // 1. The narrowing combinator is a conjunction. A disjunction anywhere in
      //    it would be a grant, whatever the surrounding prose says.
      final body = source.substring(
        source.indexOf('ScriptPermissions narrowedBy('),
        source.indexOf('List<String> withheldIn('),
      );
      expect(body, isNot(contains('||')),
          reason: 'narrowedBy must be a conjunction');
      for (final name in ScriptPermissions.capabilityNames) {
        expect(body, contains('$name: $name &&'),
            reason: '$name must be combined with &&');
      }
      // The timeout takes the smaller value; there is no branch that prefers
      // the larger one.
      expect(body, contains('other < timeout ? other : timeout'));

      // 2. No escape hatch anywhere in the library. These are the names such a
      //    hatch has always been given; a new one would need a new name *and*
      //    would still fail (1).
      //
      //    The scan is over **code**, with comments stripped: the file is
      //    required to *explain* that there is no widening mode, so scanning
      //    the prose would forbid the very sentence that states the rule. What
      //    may not exist is an identifier.
      final code = source
          .split('\n')
          .where((line) => !line.trimLeft().startsWith('//'))
          .join('\n');
      for (final banned in [
        'widen',
        'Widen',
        'trusted',
        'isTrusted',
        'bypass',
        'Bypass',
        'grant(',
        'allowAll',
        'unrestricted',
      ]) {
        expect(code, isNot(contains(banned)),
            reason: 'no widening escape hatch may exist: "$banned"');
      }

      // 3. The resolver takes no third opinion. Two layers, both narrowing.
      final signature = source.substring(
        source.indexOf('WebworkScriptPermissionsResolution webworkResolveScriptPermissions('),
        source.indexOf('final defaults = ScriptPermissions.defaultsFor'),
      );
      expect(signature, contains('required ScriptProfile profile'));
      expect(signature, contains('ScriptingPermissionSet settings'));
      expect(signature, contains('ScriptingPermissionSet document'));
      expect(RegExp(r'\bbool\b').hasMatch(signature), isFalse,
          reason: 'no boolean flag may steer resolution');
    });

    test('W9-19: STATIC — no message describes a preference as containment',
        () {
      // D-D32-5: preferences are not a sandbox, and no message may say
      // otherwise. The check itself lives in `tool/package_seams.dart` rather
      // than here, because woneprpb30 put the sentence on a UI panel and the
      // rule stopped being about three files in one package. A banned-word
      // list in two places is two lists, and the one that would have rotted is
      // the one covering the package the temptation had just moved to.
      final violations = auditFramingVocabulary(
        resolveWebworkRoot(Directory.current.path),
      );
      expect(violations.map((v) => v.message), isEmpty);
    });
  });

  // ───────────────────────────────────────────────────────────────────────
  group('R4 the write path and the event', () {
    test('W9-20: updatePreferences emits a document-scoped event', () {
      final doc = sampleDoc();
      final events = <WebworkChangeEvent>[];
      doc.changes.listen(events.add);

      doc.updatePreferences('scripting', {
        'full': {'allowSave': false},
      });

      expect(events, hasLength(1));
      expect(events.single.kind, WebworkChangeKind.preferencesChanged);
      expect(events.single.sectionId, isNull);
      expect(events.single.group, 'scripting');
      expect(events.single.isSectionScoped, isFalse);
      expect(doc.dirty, isTrue);
    });

    test('W9-21: a no-op change emits nothing', () {
      final doc = docWithPreferences();
      final events = <WebworkChangeEvent>[];
      doc.changes.listen(events.add);
      doc.updatePreferences('scripting', {
        'full': {'dcliBridges': false},
      });
      expect(events, isEmpty);
    });

    test('W9-22: null removes the group', () {
      final doc = docWithPreferences();
      doc.updatePreferences('scripting', null);
      expect(doc.preferences.isEmpty, isTrue);
    });

    test('W9-23: an unknown group cannot be written or destroyed', () {
      final doc = sampleDoc();
      expect(
        () => doc.updatePreferences('some-future-group', {'a': 1}),
        throwsArgumentError,
      );
    });

    test('W9-24: an unknown group loaded from a bundle is preserved verbatim',
        () async {
      final dir = tempDir('unknown_group');
      addTearDown(() => dir.deleteSync(recursive: true));
      await const WebworkBundleStore().save(sampleDoc(), TomDirectoryBundleMedium(dir));

      final manifest = File('${dir.path}/webwork.yaml');
      manifest.writeAsStringSync(
        '${manifest.readAsStringSync().trimRight()}\n'
        '  preferences:\n'
        '    some-future-group:\n'
        '      a: 1\n',
      );

      final doc = await const WebworkBundleStore().load(TomDirectoryBundleMedium(dir));
      expect(doc.preferences['some-future-group'], {'a': 1});

      final out = tempDir('unknown_group_out');
      addTearDown(() => out.deleteSync(recursive: true));
      await const WebworkBundleStore().save(doc, TomDirectoryBundleMedium(out));
      expect(
        (await const WebworkBundleStore().load(TomDirectoryBundleMedium(out)))
            .preferences['some-future-group'],
        {'a': 1},
      );
    });

    test('W9-25: the section indexes ignore the event', () {
      final doc = sampleDoc();
      final beforeToc = const WebworkTocVisitor().headlines(doc).length;
      final search = WebworkSearch()..addDocument('doc', doc);
      final beforeHits =
          search.query(const WebworkSearchQuery(text: 'note')).length;

      final events = <WebworkChangeEvent>[];
      doc.changes.listen((e) {
        events.add(e);
        // An incremental index reacts only to section-scoped events; this is
        // the guard every such consumer applies.
        if (!e.isSectionScoped) return;
        fail('a preferences change reached a section index');
      });
      doc.updatePreferences('scripting', {
        'full': {'allowSave': false},
      });

      expect(events, hasLength(1));
      expect(const WebworkTocVisitor().headlines(doc).length, beforeToc);
      expect(search.query(const WebworkSearchQuery(text: 'note')).length,
          beforeHits);
    });

    test('W9-26: the extension writes through the same mutation', () {
      final doc = sampleDoc();
      final events = <WebworkChangeEvent>[];
      doc.changes.listen(events.add);

      doc.setScriptingPermissions(ScriptingPermissionSet.fromMap({
        'full': {'dcliBridges': false},
      }));

      expect(events.single.kind, WebworkChangeKind.preferencesChanged);
      expect(doc.scriptingPermissions.forProfile(ScriptProfile.full).dcliBridges,
          isFalse);
    });
  });

  // ───────────────────────────────────────────────────────────────────────
  group('R5 the exclusion — allowScriptExecution is rejected', () {
    final rejects = throwsA(
      isA<WebworkFormatException>().having(
        (e) => e.message,
        'message',
        contains('allowScriptExecution'),
      ),
    );

    test('W9-27: rejected in the mutation API', () {
      expect(
        () => sampleDoc().updatePreferences('scripting', {
          'full': {'allowScriptExecution': true},
        }),
        rejects,
      );
    });

    test('W9-28: rejected at any depth', () {
      expect(
        () => WebworkPreferences.fromMap({
          'scripting': {
            'full': {
              'nested': {'allowScriptExecution': false},
            },
          },
        }),
        rejects,
      );
    });

    test('W9-29: rejected when a bundle carries it', () async {
      final dir = tempDir('excluded_bundle');
      addTearDown(() => dir.deleteSync(recursive: true));
      await const WebworkBundleStore().save(sampleDoc(), TomDirectoryBundleMedium(dir));

      final manifest = File('${dir.path}/webwork.yaml');
      manifest.writeAsStringSync(
        '${manifest.readAsStringSync().trimRight()}\n'
        '  preferences:\n'
        '    scripting:\n'
        '      full:\n'
        '        allowScriptExecution: true\n',
      );

      expect(
        () => const WebworkBundleStore().load(TomDirectoryBundleMedium(dir)),
        rejects,
      );
    });

    test('W9-30: rejected when a KDBX container carries it', () async {
      final store = WebworkKdbxStore();
      final file = store.create(sampleDoc(), credentials);
      final entry = KdbxEntry.create(file, file.body.rootGroup)
        ..assignUuid(
            tomKdbxUuidFromCanonical(WebworkKdbxStore.preferencesEntryUuid));
      file.body.rootGroup.addEntry(entry);
      entry.setString(KdbxKey('webwork.type'), PlainValue('preferences'));
      entry.setString(
        KdbxKey('webwork.content'),
        PlainValue('scripting:\n  full:\n    allowScriptExecution: true\n'),
      );

      final reopened =
          await store.load(await store.saveBytes(file), credentials);
      expect(() => store.read(reopened), rejects);
    });

    test('W9-31: rejected in the settings fragment too', () {
      expect(
        () => ScriptingPermissionSet.decode(
          'full:\n  allowScriptExecution: true\n',
        ),
        rejects,
      );
    });

    test('W9-32: it is not a member of the permission set', () {
      expect(
        ScriptPermissions.capabilityNames,
        isNot(contains('allowScriptExecution')),
      );
      expect(
        () => ScriptingPermissionSet.fromMap({
          'full': {'allowSave': true},
        }).forProfile(ScriptProfile.full).toMap(),
        returnsNormally,
      );
      expect(
        ScriptRunRecord.fromResolution(
          webworkResolveScriptPermissions(profile: ScriptProfile.full),
          runId: 'r1',
          startedAt: t0,
          sourceHash: 'abc',
          status: ScriptRunStatus.ok,
          elapsed: Duration.zero,
        ).toDiagnostics()['permissions'],
        isNot(contains('allowScriptExecution')),
      );
    });
  });

  // ───────────────────────────────────────────────────────────────────────
  group('R6 the framing — a run is reproducible from its record', () {
    test('W9-33: the record carries the resolved set and the narrowing', () {
      final resolution = webworkResolveScriptPermissions(
        profile: ScriptProfile.full,
        document: ScriptingPermissionSet.fromMap({
          'full': {'dcliBridges': false},
        }),
      );
      final record = ScriptRunRecord.fromResolution(
        resolution,
        runId: 'run-1',
        startedAt: t0,
        sourceHash: 'sha256:deadbeef',
        status: ScriptRunStatus.ok,
        elapsed: const Duration(milliseconds: 42),
        sectionId: idNote,
        mutationCount: 3,
        undoEntryId: 'undo-9',
      );

      expect(record.permissions, resolution.resolved);
      expect(record.documentNarrowed, isTrue);
      expect(record.documentWithheld, ['dcliBridges']);

      final diagnostics = record.toDiagnostics();
      expect(diagnostics['profile'], 'full');
      expect((diagnostics['permissions'] as Map)['dcliBridges'], isFalse);
      expect(diagnostics['documentNarrowed'], isTrue);
      expect(diagnostics['mutationCount'], 3);
    });

    test('W9-34: the narrowing summary states a choice, not a containment', () {
      final summary = webworkResolveScriptPermissions(
        profile: ScriptProfile.full,
        document: ScriptingPermissionSet.fromMap({
          'full': {'dcliBridges': false},
        }),
      ).documentNarrowingSummary!;
      expect(summary, contains('withholds'));
      expect(summary.toLowerCase(), isNot(contains('sandbox')));
      expect(summary.toLowerCase(), isNot(contains('restrict')));
      expect(summary.toLowerCase(), isNot(contains('safe')));
    });

    test('W9-35: a run with no narrowing says so', () {
      expect(
        webworkResolveScriptPermissions(profile: ScriptProfile.full)
            .documentNarrowingSummary,
        isNull,
      );
    });
  });

  // ───────────────────────────────────────────────────────────────────────
  group('merge — the winning side\'s preferences are taken whole', () {
    test('W9-36: no key-by-key blend', () {
      final base = sampleDoc();
      final ours = sampleDoc()
        ..version = 3
        ..updatePreferences('scripting', {
          'full': {'dcliBridges': false},
        });
      final theirs = sampleDoc()
        ..version = 7
        ..updatePreferences('scripting', {
          'agent': {'timeoutMs': 1000},
        });

      final merged = webworkMergeDocuments(ours, theirs, base: base).merged;
      // Theirs won on version, so theirs is what is carried — whole. A blend
      // would show both keys, which is a set nobody authored.
      expect(merged.preferences['scripting'], {
        'agent': {'timeoutMs': 1000},
      });
    });
  });
}
