/// woneprpb29 — the D32 §4.1 `ScriptHost`, over D4rt.
///
/// The four claims this suite exists to settle are the todo's DONE-WHEN, and
/// each of them is a claim about a *program* rather than about a data
/// structure — which is the whole point of building the host at all. woneprp9
/// produced a `WebworkScriptPermissionsResolution` nobody read; until a run actually
/// registers the bridge set that resolution names, `dcliBridges: false` is a
/// field, not a fact.
///
/// So the dcli tests run against the **real** `tom_d4rt_dcli` corpus and
/// observe what a script can import, not what a record says. The one place
/// that would be tempting to fake — "assume an unregistered library fails" —
/// is exactly the assumption that would make the gate untested.
///
/// Note what is deliberately *not* asserted: that withholding `dcliBridges`
/// contains a script. It does not (D-D32-5). The corpus is an ergonomic path;
/// a script under any resolved set still reaches `dart:io` directly, which the
/// host grants — `woneprpd150_dart_io_test.dart` asserts it.
library;

import 'dart:io';

import 'package:test/test.dart';
import 'package:tom_basics/utilities.dart';
import 'package:tom_crypto/protected_value.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_scripts/tom_webwork_scripts.dart';

import 'package:tom_test_support/roots.dart';

const idRoot = '7f3c9e21-1111-4a5b-8c6d-000000000001';
const idNote = '7f3c9e21-2222-4a5b-8c6d-000000000002';
const idNew1 = '7f3c9e21-3333-4a5b-8c6d-000000000003';
const idNew2 = '7f3c9e21-4444-4a5b-8c6d-000000000004';

final t0 = DateTime.utc(2026, 8, 10, 9, 0, 0);

WebworkDocument sampleDoc() {
  final doc = WebworkDocument.of(rootId: idRoot, sections: [
    WebworkSection(
      id: idRoot,
      headline: 'Programmable Handbook',
      type: WebworkSectionType.container,
      created: t0,
      children: [WebworkChild(ref: WebworkRef(sectionId: idNote))],
    ),
    WebworkSection(
      id: idNote,
      headline: 'Note',
      type: WebworkSectionType.text,
      created: t0,
      content: {'text': 'A note.'},
    ),
  ]);
  return doc;
}

WebworkScriptSource sourceOf(String source) => WebworkScriptSource(
      source: source,
    );

Future<WebworkScriptResult> runScript(
  WebworkDocument document,
  String source, {
  ScriptProfile profile = ScriptProfile.full,
  ScriptingPermissionSet settings = ScriptingPermissionSet.empty,
  WebworkD4rtScriptHost? host,
}) =>
    (host ?? WebworkD4rtScriptHost()).run(WebworkScriptRun(
      document: document,
      source: sourceOf(source),
      profile: profile,
      settings: settings,
    ));

/// A program whose only requirement is that `package:tom_dcli/dcli.dart` resolves.
///
/// It imports and *names* a member rather than merely importing, so a build
/// that registered the library but nothing in it would fail here too.
const dcliProgram = '''
import 'package:tom_dcli/dcli.dart';

String main() {
  return exists('.') ? 'reached' : 'reached';
}
''';

void main() {
  // ───────────────────────────────────────────────────────────────────────
  group('R1 the run, end to end', () {
    test('B29-1: a script mutates the document through the D2 API', () async {
      final doc = sampleDoc();
      final undo = WebworkUndoStack(doc);
      final result = await runScript(doc, '''
import 'package:webwork/webwork.dart';

int main() {
  var note = document.require('$idNote');
  note.headline = 'Renamed by a script';
  return document.sections.length;
}
''');

      expect(result.error?.message, isNull);
      expect(result.status, ScriptRunStatus.ok);
      expect(result.value, 2);
      expect(doc.sections[idNote]!.headline, 'Renamed by a script');
      expect(result.record.mutationCount, 1);
      // The undo group is labelled with the run id, so the record's anchor is
      // findable in a history that has no ids of its own.
      expect(result.record.undoEntryId, result.record.runId);
      expect(undo.canUndo, isTrue);
    });

    test('B29-2: the whole run is one undo group', () async {
      final doc = sampleDoc();
      final undo = WebworkUndoStack(doc);
      final before = undo.undoCount;
      final result = await runScript(doc, '''
import 'package:webwork/webwork.dart';

void main() {
  document.createSection(id: '$idNew1', type: 'text', headline: 'One',
      parentId: '$idRoot');
  document.createSection(id: '$idNew2', type: 'text', headline: 'Two',
      parentId: '$idRoot');
}
''');

      expect(result.error?.message, isNull);
      expect(result.record.mutationCount, 2);
      expect(undo.undoCount, before + 1);

      await undo.undo();
      expect(doc.sections[idNew1], isNull);
      expect(doc.sections[idNew2], isNull);
      expect(doc.sections[idRoot]!.children, hasLength(1));
    });

    test('B29-3: a script failure is a value, never a throw', () async {
      final doc = sampleDoc();
      final result = await runScript(doc, '''
import 'package:webwork/webwork.dart';

void main() {
  throw StateError('deliberate');
}
''');

      expect(result.status, ScriptRunStatus.failed);
      expect(result.ok, isFalse);
      expect(result.error, isNotNull);
      expect(result.error!.message, contains('deliberate'));
      expect(result.record.failureReason, contains('deliberate'));
      // A failed run leaves no undo entry: there is nothing to undo.
      expect(result.record.undoEntryId, isNull);
    });

    test('B29-4: a failed run rolls back what it had already applied',
        () async {
      final doc = sampleDoc();
      final undo = WebworkUndoStack(doc);
      final result = await runScript(doc, '''
import 'package:webwork/webwork.dart';

void main() {
  document.createSection(id: '$idNew1', type: 'text', headline: 'One',
      parentId: '$idRoot');
  document.require('$idNote').headline = 'Half-done';
  throw StateError('after two writes');
}
''');

      expect(result.status, ScriptRunStatus.failed);
      // What it *applied* — reporting zero here would hide the case the
      // budget exists for.
      expect(result.record.mutationCount, 2);
      expect(doc.sections[idNew1], isNull);
      expect(doc.sections[idNote]!.headline, 'Note');
      expect(doc.sections[idRoot]!.children, hasLength(1));
      expect(undo.canUndo, isFalse);
    });
  });

  // ───────────────────────────────────────────────────────────────────────
  group('R2 the profile gate — a fact about a program', () {
    test('B29-5: a full-profile script reaches the dcli bridges', () async {
      final result = await runScript(sampleDoc(), dcliProgram);

      expect(result.error?.message, isNull);
      expect(result.status, ScriptRunStatus.ok);
      expect(result.value, 'reached');
      expect(result.record.permissions.dcliBridges, isTrue);
    });

    test('B29-6: an agent-profile script does not', () async {
      final result = await runScript(
        sampleDoc(),
        dcliProgram,
        profile: ScriptProfile.agent,
      );

      expect(result.status, ScriptRunStatus.failed);
      expect(result.record.permissions.dcliBridges, isFalse);
      // The import does not resolve, so it fails at load rather than at first
      // use — which is what an unregistered library means in d4rt.
      expect(result.error!.message, contains('package:tom_dcli/dcli.dart'));
    });

    test('B29-7: a document that withholds dcliBridges makes a full run '
        'behave like an agent one on that axis', () async {
      final doc = sampleDoc();
      doc.updatePreferences('scripting', {
        'full': {'dcliBridges': false},
      });

      final result = await runScript(doc, dcliProgram);

      expect(result.status, ScriptRunStatus.failed);
      expect(result.error!.message, contains('package:tom_dcli/dcli.dart'));
      // The record and the run cannot disagree: the same resolution built both.
      expect(result.record.profile, ScriptProfile.full);
      expect(result.record.permissions.dcliBridges, isFalse);
      expect(result.record.documentWithheld, contains('dcliBridges'));
      expect(result.record.documentNarrowed, isTrue);
    });

    test('B29-8: the settings ceiling withholds it too', () async {
      final result = await runScript(
        sampleDoc(),
        dcliProgram,
        settings: ScriptingPermissionSet.fromMap({
          'full': {'dcliBridges': false},
        }),
      );

      expect(result.status, ScriptRunStatus.failed);
      expect(result.record.permissions.dcliBridges, isFalse);
      // Withheld by the *ceiling*, not by the document — the two are
      // distinguishable in the record, and a diagnostic that confused them
      // would send an operator to the wrong file.
      expect(result.record.documentWithheld, isEmpty);
    });

    test('B29-9: a document cannot widen an agent run', () async {
      final doc = sampleDoc();
      doc.updatePreferences('scripting', {
        'agent': {'dcliBridges': true},
      });

      final result = await runScript(
        doc,
        dcliProgram,
        profile: ScriptProfile.agent,
      );

      expect(result.status, ScriptRunStatus.failed);
      expect(result.record.permissions.dcliBridges, isFalse);
    });
  });

  // ───────────────────────────────────────────────────────────────────────
  group('R3 the deadline', () {
    test('B29-10: a run that exceeds its timeout is timedOut and rolls back',
        () async {
      final doc = sampleDoc();
      // The document narrows the deadline, which is the only layer a test can
      // reach without reconfiguring the app — and narrowing is all it can do.
      doc.updatePreferences('scripting', {
        'full': {'timeoutMs': 700},
      });
      // Bound *after* the preferences write, which is itself an undoable
      // mutation — the history has to start empty for the claim below to be
      // about the run.
      final undo = WebworkUndoStack(doc);

      final result = await runScript(doc, '''
import 'package:webwork/webwork.dart';

void main() {
  document.createSection(id: '$idNew1', type: 'text', headline: 'One',
      parentId: '$idRoot');
  document.createSection(id: '$idNew2', type: 'text', headline: 'Two',
      parentId: '$idRoot');
  var n = 0;
  while (true) {
    n = n + 1;
  }
}
''');

      expect(result.status, ScriptRunStatus.timedOut);
      expect(result.record.permissions.timeout, const Duration(milliseconds: 700));
      expect(result.record.mutationCount, greaterThan(0));
      expect(result.record.undoEntryId, isNull);

      // Newest-first is what makes this restorable at all: reversing oldest
      // first would delete a section the later child slot still references.
      expect(doc.sections[idNew1], isNull);
      expect(doc.sections[idNew2], isNull);
      expect(doc.sections[idRoot]!.children, hasLength(1));
      expect(doc.sections[idRoot]!.children.single.ref.sectionId, idNote);
      expect(undo.canUndo, isFalse);
    }, timeout: const Timeout(Duration(seconds: 30)));

    test('B29-11: a cancelled run is cancelled, not failed', () async {
      final doc = sampleDoc();
      final source = sourceOf('''
import 'package:webwork/webwork.dart';

void main() {
  document.require('$idNote').headline = 'Started';
  var n = 0;
  while (true) {
    n = n + 1;
  }
}
''');
      final cancellation = TomCancellationSource();
      final future = WebworkD4rtScriptHost().run(WebworkScriptRun(
        document: doc,
        source: source,
        cancellation: cancellation.token,
      ));
      await Future<void>.delayed(const Duration(milliseconds: 400));
      cancellation.cancel('the user pressed stop');

      final result = await future;
      expect(result.status, ScriptRunStatus.cancelled);
      expect(result.error!.message, 'the user pressed stop');
      expect(doc.sections[idNote]!.headline, 'Note');
    }, timeout: const Timeout(Duration(seconds: 30)));
  });

  // ───────────────────────────────────────────────────────────────────────
  group('R4 analyze — the cheap gate in front of a run', () {
    test('B29-12: a syntax error is reported with a line', () async {
      final analysis = await WebworkD4rtScriptHost()
          .analyze(sourceOf('void main() {\n  var x = ;\n}\n'));

      expect(analysis.ok, isFalse);
      expect(analysis.errors, isNotEmpty);
      expect(analysis.errors.first.line, 2);
    });

    test('B29-13: an unresolvable import is *not* an error here', () async {
      // Deliberate: `package:webwork/webwork.dart` exists only as a bridge
      // registration, so a resolving analysis would reject every real script.
      final analysis = await WebworkD4rtScriptHost().analyze(sourceOf('''
import 'package:webwork/webwork.dart';

void main() {
  document.require('x');
}
'''));

      expect(analysis.ok, isTrue);
    });

    test('B29-14: analyses are cached on sourceHash', () async {
      final host = WebworkD4rtScriptHost();
      const source = 'void main() {}\n';
      final first = await host.analyze(sourceOf(source));
      final second = await host.analyze(sourceOf(source));
      expect(identical(first, second), isTrue);
    });
  });

  // ───────────────────────────────────────────────────────────────────────
  group('R5 interpreter confinement (arc §5 rule 4)', () {
    final core = '${tomFindRepositoryRoot().path}/tom_webwork_core';

    test('B29-15: core declares neither tom_d4rt nor dcli', () {
      final pubspec = File('$core/pubspec.yaml').readAsStringSync();
      // Only the dependency sections — the prose in `description:` may
      // legitimately name the interpreter it does not link.
      final deps = pubspec.substring(pubspec.indexOf('\ndependencies:'));
      expect(deps, isNot(contains('d4rt')));
      expect(deps, isNot(contains('dcli')));
    });

    test('B29-16: no file in core imports an interpreter', () {
      final offenders = <String>[];
      for (final entity
          in Directory('$core/lib').listSync(recursive: true)) {
        if (entity is! File || !entity.path.endsWith('.dart')) continue;
        final text = entity.readAsStringSync();
        for (final line in text.split('\n')) {
          final trimmed = line.trimLeft();
          if (!trimmed.startsWith('import ') &&
              !trimmed.startsWith('export ')) {
            continue;
          }
          if (trimmed.contains('tom_d4rt') || trimmed.contains('dcli')) {
            offenders.add('${entity.path}: $trimmed');
          }
        }
      }
      expect(offenders, isEmpty);
    });

    test('B29-17: the DOM the script sees is core\'s, not a second model', () {
      // `webworkDomBridges` is hand-written against core's types; if the DOM
      // were ever forked into this package the bridge would stop naming them.
      final names = webworkDomBridges().map((b) => b.nativeType).toList();
      expect(names, contains(WebworkDocumentHandle));
      expect(names, contains(WebworkSectionHandle));
      expect(names, contains(WebworkChildList));
      expect(names, contains(WebworkChildSlot));
    });
  });

  // ───────────────────────────────────────────────────────────────────────
  group('R6 the documented surface', () {
    test('B29-19: the README example runs', () async {
      final doc = sampleDoc();
      final result = await runScript(doc, '''
import 'package:webwork/webwork.dart';

int main() {
  var tagged = 0;
  for (var slot in document.root.children.toList()) {
    // Null when the slot points into another document, which a run scoped to
    // one document cannot reach.
    var section = slot.target;
    if (section != null) {
      section.setCategories(['reviewed']);
      tagged = tagged + 1;
    }
  }
  return tagged;
}
''');

      expect(result.error?.message, isNull);
      expect(result.value, 1);
      expect(doc.sections[idNote]!.categories, ['reviewed']);
    });
  });

  // ───────────────────────────────────────────────────────────────────────
  group('R7 the password exclusion holds at the isolate boundary', () {
    test('B29-18: a script sees a password section but never its fields',
        () async {
      const idPassword = '7f3c9e21-5555-4a5b-8c6d-000000000005';
      final doc = sampleDoc();
      doc.attachSection(WebworkSection(
        id: idPassword,
        headline: 'Bank',
        type: WebworkSectionType.password,
        created: t0,
        content: {'username': 'alexis', 'password': TomProtectedValue.of('hunter2')},
      ));

      final result = await runScript(doc, '''
import 'package:webwork/webwork.dart';

String main() {
  var entry = document.require('$idPassword');
  return entry.headline + '|' + entry.type + '|' +
      entry.content.length.toString();
}
''');

      expect(result.error?.message, isNull);
      // The snapshot is built through `WebworkSectionCodec`, which withholds a
      // password body (format §7.6) — so the exclusion is a property of what
      // crossed the boundary, not of a check the worker could skip.
      expect(result.value, 'Bank|password|0');
      // And the owner's copy is untouched by the round trip.
      expect(doc.sections[idPassword]!.content['password'],
          TomProtectedValue.of('hunter2'));
    });
  });
}
