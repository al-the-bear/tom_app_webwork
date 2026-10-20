/// woneqr52 — D32's DOM, complete, **inside a script run**.
///
/// The host-side half is `tom_webwork_core`'s
/// `woneqr52_dom_completeness_test.dart`. Here every member is reached from an
/// interpreted program through the bridges, so a member that exists in Dart
/// and was never registered fails here rather than in a user's script.
@Timeout(Duration(minutes: 8))
library;

import 'dart:io';

import 'package:test/test.dart';
import 'package:tom_basics/utilities.dart';
import 'package:tom_crypto/protected_value.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_scripts/tom_webwork_scripts.dart';
import 'package:tom_webwork_testkit/dart_cli.dart';

const idRoot = '7f3c9e21-5201-4a5b-8c6d-000000000001';
const idA = '7f3c9e21-5202-4a5b-8c6d-000000000002';
const idB = '7f3c9e21-5203-4a5b-8c6d-000000000003';
const idShared = '7f3c9e21-5204-4a5b-8c6d-000000000004';
const idSheet = '7f3c9e21-5205-4a5b-8c6d-000000000005';
const idPassword = '7f3c9e21-5206-4a5b-8c6d-000000000006';
const idProse = '7f3c9e21-5207-4a5b-8c6d-000000000007';
const idScript = '7f3c9e21-5208-4a5b-8c6d-000000000008';
const idMissing = '7f3c9e21-52ff-4a5b-8c6d-0000000000ff';

final t0 = DateTime.utc(2026, 10, 5, 9);

WebworkDocument fixture() => WebworkDocument.of(rootId: idRoot, sections: [
      WebworkSection(
        id: idRoot,
        headline: 'Root',
        type: WebworkSectionType.container,
        categories: const ['team'],
        created: t0,
        children: const [
          WebworkChild(ref: WebworkRef(sectionId: idA)),
          WebworkChild(ref: WebworkRef(sectionId: idB)),
          WebworkChild(ref: WebworkRef(sectionId: idSheet)),
          WebworkChild(ref: WebworkRef(sectionId: idPassword)),
          WebworkChild(ref: WebworkRef(sectionId: idProse)),
          WebworkChild(ref: WebworkRef(sectionId: idScript)),
          WebworkChild(ref: WebworkRef(sectionId: idMissing)),
          WebworkChild(
              ref: WebworkRef(documentLocator: 'far.webwork', sectionId: idA),
              embedded: true,
              alias: 'Far'),
        ],
      ),
      WebworkSection(
        id: idA,
        headline: 'beta-headed A',
        type: WebworkSectionType.container,
        categories: const ['alpha'],
        created: t0.add(const Duration(hours: 1)),
        children: const [WebworkChild(ref: WebworkRef(sectionId: idShared))],
      ),
      WebworkSection(
        id: idB,
        headline: 'Alpha-headed B',
        type: WebworkSectionType.container,
        categories: const ['beta'],
        created: t0.add(const Duration(hours: 2)),
        children: const [
          WebworkChild(
              ref: WebworkRef(sectionId: idShared),
              embedded: true,
              alias: 'Shared'),
        ],
      ),
      WebworkSection(
        id: idShared,
        headline: 'Shared',
        type: WebworkSectionType.text,
        created: t0.add(const Duration(hours: 3)),
      ),
      WebworkSection(
        id: idSheet,
        headline: 'Sheet',
        type: WebworkSectionType.spreadsheet,
        created: t0.add(const Duration(hours: 4)),
      ),
      WebworkSection(
        id: idPassword,
        headline: 'Bank',
        type: WebworkSectionType.password,
        created: t0.add(const Duration(hours: 5)),
        content: {'username': 'alexis', 'password': TomProtectedValue.of('hunter2')},
      ),
      WebworkSection(
        id: idProse,
        headline: 'Prose',
        type: WebworkSectionType.text,
        created: t0.add(const Duration(hours: 6)),
      ),
      WebworkSection(
        id: idScript,
        headline: 'The script',
        type: WebworkSectionType.script,
        created: t0.add(const Duration(hours: 7)),
      ),
    ]);

String serialize(WebworkDocument document) => [
      for (final id in document.sections.keys.toList()..sort())
        const WebworkSectionCodec().encode(document.sections[id]!),
    ].join('\n---\n');

const savedResult = WebworkSaveResult(
  version: 2,
  head: 'rev-2',
  warnings: [],
  conflicts: [],
  attempts: 1,
);

late WebworkD4rtScriptHost host;

Future<WebworkScriptResult> run(
  WebworkDocument document,
  String body, {
  ScriptProfile profile = ScriptProfile.full,
  WebworkDomSave? save,
  String? sectionId,
  String? currentSheetId,
  List<Object?> arguments = const [],
  List<String> openDocuments = const [],
  String? locator = 'notes.webwork',
}) =>
    host.run(WebworkScriptRun(
      document: document,
      documentLocator: locator,
      source: WebworkScriptSource(
        source: "import 'package:webwork/webwork.dart';\n\n$body",
        sectionId: sectionId,
      ),
      profile: profile,
      save: save,
      currentSheetId: currentSheetId,
      arguments: arguments,
      openDocuments: openDocuments,
    ));

void main() {
  setUp(() => host = WebworkD4rtScriptHost());
  tearDown(() => host.dispose());

  group('WONEQR52-S1 save() through the owner\'s lifecycle', () {
    test('WONEQR52-S1a: a full run saves once, after it has kept its writes',
        () async {
      final document = fixture();
      final saves = <(String, String)>[];
      final result = await run(document, '''
void main() {
  document.require('$idProse').headline = 'Saved by a script';
  document.save();
}
''', save: (locator) async {
        // What the owner saves is the run's kept state.
        saves.add((locator, document.sections[idProse]!.headline));
        return savedResult;
      });
      expect(result.error?.message, isNull);
      expect(result.ok, isTrue);
      expect(saves, [('notes.webwork', 'Saved by a script')]);
      expect(result.saved, same(savedResult));
      expect(result.saveFailure, isNull);
      expect(result.record.mutationCount, 1,
          reason: 'a save is not a mutation');
    });

    test('WONEQR52-S1b: an agent run cannot save — the run fails and rolls '
        'back, and the owner\'s save is never reached', () async {
      final document = fixture();
      var saved = false;
      final result = await run(document, '''
void main() {
  document.require('$idProse').headline = 'Agent edit';
  document.save();
}
''', profile: ScriptProfile.agent, save: (_) async {
        saved = true;
        return savedResult;
      });
      expect(result.status, ScriptRunStatus.failed);
      expect(result.error!.message, contains('allowSave'));
      expect(saved, isFalse);
      expect(result.saved, isNull);
      expect(document.sections[idProse]!.headline, 'Prose');
    });

    test('WONEQR52-S1c: with no save bound the call is refused in the run',
        () async {
      final result = await run(fixture(), '''
void main() {
  document.save();
}
''');
      expect(result.status, ScriptRunStatus.failed);
      expect(result.error!.message, contains('No save is bound'));
    });

    test('WONEQR52-S1d: a run that asked to save and then failed saves '
        'nothing', () async {
      final document = fixture();
      var saved = false;
      final result = await run(document, '''
void main() {
  document.require('$idProse').headline = 'Doomed';
  document.save();
  throw StateError('after the save request');
}
''', save: (_) async {
        saved = true;
        return savedResult;
      });
      expect(result.status, ScriptRunStatus.failed);
      expect(saved, isFalse);
      expect(document.sections[idProse]!.headline, 'Prose');
    });

    test('WONEQR52-S1e: a refused save keeps the run\'s writes and says why',
        () async {
      final document = fixture();
      final result = await run(document, '''
void main() {
  document.require('$idProse').headline = 'Kept';
  document.save();
}
''', save: (_) async => throw StateError('the backend refused'));
      expect(result.ok, isTrue);
      expect(result.saved, isNull);
      expect(result.saveFailure, contains('the backend refused'));
      expect(document.sections[idProse]!.headline, 'Kept');
      expect(document.dirty, isTrue);
    });
  });

  group('WONEQR52-S2 a failed or cancelled run restores dirty and the bytes',
      () {
    test('WONEQR52-S2a: failed, on a clean document', () async {
      final document = fixture();
      final before = serialize(document);
      final result = await run(document, '''
void main() {
  document.require('$idProse').headline = 'Changed';
  document.createSection(id: '7f3c9e21-52aa-4a5b-8c6d-0000000000aa',
      type: 'text', headline: 'New', parentId: '$idRoot');
  throw StateError('failed');
}
''');
      expect(result.status, ScriptRunStatus.failed);
      expect(document.dirty, isFalse);
      expect(document.unsavedSectionIds, isEmpty);
      expect(serialize(document), before);
    });

    test('WONEQR52-S2b: cancelled, on a dirty document — it stays dirty with '
        'the same unsaved set', () async {
      final document = fixture();
      document.updateHeadline(idShared, 'Edited before');
      final unsaved = document.unsavedSectionIds;
      final before = serialize(document);
      final cancellation = TomCancellationSource();
      final future = host.run(WebworkScriptRun(
        document: document,
        source: WebworkScriptSource(source: '''
import 'package:webwork/webwork.dart';

void main() {
  document.require('$idProse').headline = 'Started';
  var n = 0;
  while (true) {
    n = n + 1;
  }
}
'''),
        cancellation: cancellation.token,
      ));
      await Future<void>.delayed(const Duration(milliseconds: 400));
      cancellation.cancel('stop');
      final result = await future;
      expect(result.status, ScriptRunStatus.cancelled);
      expect(document.dirty, isTrue);
      expect(document.unsavedSectionIds, unsaved);
      expect(serialize(document), before);
    }, timeout: const Timeout(Duration(seconds: 30)));
  });

  group('WONEQR52-S3 a password body is withheld', () {
    test('WONEQR52-S3: content is empty and plainText is the Title, under '
        'the full profile', () async {
      final result = await run(fixture(), '''
List<Object> main() {
  var entry = document.require('$idPassword');
  return [entry.content.length, entry.view.plainText,
      entry.contentAs<PasswordView>().title];
}
''');
      expect(result.error?.message, isNull);
      expect(result.value, [0, 'Bank', 'Bank']);
    });
  });

  group('WONEQR52-S4 a deleted section\'s handle throws on read', () {
    test('WONEQR52-S4: reading through it fails the run with a StateError',
        () async {
      final document = fixture();
      final result = await run(document, '''
String main() {
  var prose = document.require('$idProse');
  document.deleteSection('$idProse');
  return prose.headline;
}
''');
      expect(result.status, ScriptRunStatus.failed);
      expect(result.error!.message, contains('has been deleted'));
      expect(document.sections[idProse], isNotNull, reason: 'rolled back');
    });
  });

  group('WONEQR52-S5 the §2.1–§2.3 members are bridged', () {
    test('WONEQR52-S5a: dom — documents, currentDocument, document(), '
        'parseRef', () async {
      final result = await run(fixture(), '''
List<Object?> main() {
  var ref = dom.parseRef('../guide.webwork#$idA');
  var refused = 'no';
  try {
    dom.document('other.webwork');
  } catch (e) {
    refused = 'yes';
  }
  var noOpener = 'no';
  try {
    dom.document('closed.webwork', openIfNeeded: true);
  } catch (e) {
    noOpener = 'yes';
  }
  return [
    dom.documents.join(','),
    dom.currentDocument.locator,
    dom.document('notes.webwork').rootId,
    dom.document('closed.webwork'),
    refused,
    noOpener,
    ref.documentLocator,
    ref.sectionId,
    ref.encode(),
  ];
}
''', openDocuments: ['other.webwork']);
      expect(result.error?.message, isNull);
      expect(result.value, [
        'notes.webwork,other.webwork',
        'notes.webwork',
        idRoot,
        null,
        'yes',
        'yes',
        '../guide.webwork',
        idA,
        '../guide.webwork#$idA',
      ]);
    });

    test('WONEQR52-S5b: Document — locator, version, metadata, deleteSection',
        () async {
      final document = fixture()..version = 4;
      final result = await run(document, '''
List<Object?> main() {
  var before = document.metadata.lifecycleState;
  document.deleteSection('$idProse');
  var m = document.metadata;
  return [document.locator, document.version, m.formatVersion, m.rootId,
      m.containerForm, before, m.lifecycleState, m.dirty,
      document.section('$idProse')];
}
''', locator: 'notes.webwork.zip');
      expect(result.error?.message, isNull);
      expect(result.value, [
        'notes.webwork.zip',
        4,
        WebworkDocument.currentFormatVersion,
        idRoot,
        'zipBundle',
        'open·clean',
        'open·dirty',
        true,
        null,
      ]);
      expect(document.sections[idProse], isNull);
    });

    test('WONEQR52-S5c: Section — path, parent, effectiveCategories, '
        'contentAs', () async {
      final result = await run(fixture(), '''
List<Object?> main() {
  var root = document.root;
  var viaA = root.children[0].target.children[0].target;
  var viaB = root.children[1].target.children[0].target;
  var refused = 'no';
  try {
    document.require('$idProse').contentAs<SheetView>();
  } catch (e) {
    refused = 'yes';
  }
  return [
    viaA.effectiveCategories.join(','),
    viaB.effectiveCategories.join(','),
    viaA.parent.id,
    viaB.parent.id,
    viaB.parent.parent.id,
    root.parent,
    viaB.path.depth,
    viaB.path.startId,
    viaB.path.hops[1]['parentId'],
    document.section('$idShared').parent.id,
    document.require('$idSheet').contentAs<SheetView>().rowCount >= 0,
    refused,
  ];
}
''');
      expect(result.error?.message, isNull);
      expect(result.value, [
        'alpha',
        'beta',
        idA,
        idB,
        idRoot,
        null,
        2,
        idRoot,
        idB,
        idA,
        true,
        'yes',
      ]);
    });
  });

  group('WONEQR52-S6 find with sort', () {
    test('WONEQR52-S6: D8 §5.3 order from a script', () async {
      final result = await run(fixture(), '''
List<Object> main() {
  var byHeadline = document.find({'type': 'container'}, sort: ['headline']);
  var newest = document.find({'type': 'text'}, sort: ['created']);
  var tree = document.find({'type': 'text'});
  return [
    byHeadline.map((s) => s.id).join(','),
    newest.map((s) => s.id).join(','),
    tree.map((s) => s.id).join(','),
  ];
}
''');
      expect(result.error?.message, isNull);
      expect(result.value, [
        '$idB,$idA,$idRoot',
        '$idProse,$idShared',
        '$idShared,$idProse',
      ]);
    });
  });

  group('WONEQR52-S7 ScriptContext — section, currentSheet, args', () {
    test('WONEQR52-S7a: the invoking section, the bound sheet and the '
        'arguments are globals', () async {
      final result = await run(fixture(), '''
// The arguments reach `main` positionally as well; `args` is the same list.
List<Object?> main(Object? first) {
  currentSheet.setValue('A1', 41);
  return [section.id, section.headline, currentSheet.section.id,
      currentSheet.cell('A1').value, args.length, args[0], first];
}
''', sectionId: idScript, currentSheetId: idSheet, arguments: ['x']);
      expect(result.error?.message, isNull);
      expect(result.value, [idScript, 'The script', idSheet, 41, 1, 'x', 'x']);
    });

    test('WONEQR52-S7b: both are null when the run has none, and a sheet '
        'binding to a non-sheet fails the run', () async {
      final none = await run(fixture(), '''
List<Object?> main() => [section, currentSheet, args.length];
''');
      expect(none.error?.message, isNull);
      expect(none.value, [null, null, 0]);

      final wrong = await run(fixture(), '''
void main() {}
''', currentSheetId: idProse);
      expect(wrong.status, ScriptRunStatus.failed);
      expect(wrong.error!.message, contains('not a spreadsheet'));
    });
  });

  group('WONEQR52-S8 the closed block set and category names', () {
    test('WONEQR52-S8a: insertBlock with a type outside D6 §2.2 fails the run',
        () async {
      final document = fixture();
      final result = await run(document, '''
void main() {
  document.require('$idProse').view.insertBlock(0, 'video');
}
''');
      expect(result.status, ScriptRunStatus.failed);
      expect(result.error!.message, contains('not a block type'));
      expect(document.sections[idProse]!.content, isEmpty);
    });

    test('WONEQR52-S8b: setCategories with an invalid name fails the run',
        () async {
      final document = fixture();
      final result = await run(document, '''
void main() {
  document.require('$idProse').setCategories(['fine']);
  document.require('$idShared').setCategories(['a,b']);
}
''');
      expect(result.status, ScriptRunStatus.failed);
      expect(result.error!.message, contains('Not a valid category'));
      expect(document.sections[idProse]!.categories, isEmpty,
          reason: 'the whole run rolls back');
    });
  });

  group('WONEQR52-S9 child slots from a script', () {
    test('WONEQR52-S9: embedded, alias, and a broken ref that keeps its ref '
        'with a null target', () async {
      final result = await run(fixture(), '''
List<Object?> main() {
  var children = document.root.children;
  var shared = children[1].target.children[0];
  var broken = children[6];
  var far = children[7];
  return [
    shared.embedded, shared.alias, shared.ref.encode(),
    children[0].embedded, children[0].alias,
    broken.target, broken.ref.sectionId, broken.ref.isInternal,
    far.target, far.embedded, far.alias, far.ref.documentLocator,
    children.length,
  ];
}
''');
      expect(result.error?.message, isNull);
      expect(result.value, [
        true, 'Shared', '#$idShared', //
        false, null,
        null, idMissing, true,
        null, true, 'Far', 'far.webwork',
        8,
      ]);
    });
  });

  group('WONEQR52-S10 the analysis stub carries the new surface', () {
    test('WONEQR52-S10: a script using it is clean against script_api, and a '
        'misspelled member is not', () async {
      final dart = requireWebworkDartCli('analyse scripts against the stub');
      // Inside the package's ignored build directory, never the system temp.
      final root = Directory('build/woneqr52_stub_probe');
      if (root.existsSync()) root.deleteSync(recursive: true);
      root.createSync(recursive: true);
      addTearDown(() => root.deleteSync(recursive: true));
      final stub = Directory('script_api').absolute.path;
      File('${root.path}/pubspec.yaml').writeAsStringSync('''
name: woneqr52_probe
publish_to: none
environment:
  sdk: ^3.8.0
dependencies:
  webwork:
    path: $stub
''');
      Directory('${root.path}/bin').createSync();
      File('${root.path}/bin/good.dart').writeAsStringSync('''
import 'package:webwork/webwork.dart';

Object? main() {
  final ref = dom.parseRef('#00000000-0000-4000-8000-000000000001');
  final other = dom.document('x.webwork', openIfNeeded: false);
  final hits = document.find({'type': 'text'}, sort: ['headline']);
  final meta = document.metadata;
  document.deleteSection(ref.sectionId);
  document.save();
  final s = section!;
  final sheet = s.contentAs<SheetView>();
  currentSheet?.setValue('A1', 1);
  return [dom.documents, dom.currentDocument.locator, document.version,
      meta.lifecycleState, other, hits.length, s.path.depth, s.parent,
      s.effectiveCategories, sheet, args.length,
      document.root.children[0].ref.encode()];
}
''');
      File('${root.path}/bin/bad.dart').writeAsStringSync('''
import 'package:webwork/webwork.dart';

// Members of a typed global: a member's own result is `dynamic`, so a
// misspelling is caught one step from a global and not further.
void main() {
  section?.efectiveCategories;
  dom.parseReff('#x');
}
''');
      final get = await Process.run(dart, ['pub', 'get', '--offline'],
          workingDirectory: root.path);
      expect(get.exitCode, 0, reason: '${get.stdout}\n${get.stderr}');
      final analysis = await Process.run(
          dart, ['analyze', '--no-fatal-warnings'],
          workingDirectory: root.path);
      final report = '${analysis.stdout}';
      expect(report, isNot(contains('good.dart')), reason: report);
      expect(report, contains('bad.dart'));
      expect(report, contains("'efectiveCategories' isn't defined"));
      expect(report, contains("'parseReff' isn't defined"));
    }, timeout: const Timeout(Duration(minutes: 4)));
  });
}
