/// woneprpc108 — the shell's scripting controller: the gate, the refusals and
/// the device-local run state.
///
/// The item's premise was that the D32 host "is complete and tested, and
/// nothing in the shipping app constructs it". True — and the interesting part
/// is not the wire, it is what the shell has to decide once the wire exists.
/// Four decisions live here and each is checked below:
///
///  1. **Absent, not disabled, when no host is linked.** D32 §1.2 says every
///     script-triggered affordance is *hidden* when `tom_webwork_scripts` is
///     not linked — the S25 capability seam. The item's own DONE-WHEN asked for
///     "unavailable rather than hiding it"; the spec is normative and the AI
///     precedent it cites agrees with the spec, because an action that can
///     never apply in this build is exactly the "absent" case.
///  2. **Disabled when `language` is not `dart`** (§5.1) — a body field, so
///     editing it is what turns the affordance back on.
///  3. **One run per section, refused with a notice** (§5.5), never queued.
///  4. **Run state is device state** (§5.4) — never in `content`, never
///     dirtying a document, dropped when the document closes.
library;

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const idRoot = '00000000-0000-4000-8000-0000000c1081';
const idScript = '00000000-0000-4000-8000-0000000c1082';
const idText = '00000000-0000-4000-8000-0000000c1083';

WebworkDocument doc({String language = 'dart'}) {
  final d = WebworkDocument(rootId: idRoot);
  d.adoptSection(WebworkSection(
    id: idRoot,
    headline: 'Handbook',
    type: WebworkSectionType.container,
    children: [
      WebworkChild(ref: WebworkRef(sectionId: idScript)),
      WebworkChild(ref: WebworkRef(sectionId: idText)),
    ],
  ));
  d.adoptSection(WebworkSection(
    id: idScript,
    headline: 'Tidy up',
    type: WebworkSectionType.script,
    content: {'language': language, 'source': 'int main() => 1;'},
  ));
  d.adoptSection(WebworkSection(
      id: idText, headline: 'Notes', type: WebworkSectionType.text));
  d.markClean();
  return d;
}

/// A host that answers when a test tells it to.
///
/// Deliberately *not* the D4rt host: `tom_webwork_ui` may name neither
/// `tom_webwork_scripts` nor an interpreter (seam ARC5-R4), and the behaviour
/// under test here is the controller's — what it does between a request and an
/// answer, which a real interpreter would only make slower and less
/// observable.
class FakeScriptHost implements WebworkScriptHost {
  FakeScriptHost({this.isAvailable = true});

  @override
  final bool isAvailable;

  final List<WebworkScriptRun> runs = [];
  Completer<WebworkScriptResult>? pending;

  @override
  Future<WebworkScriptResult> run(WebworkScriptRun run) {
    runs.add(run);
    final completer = Completer<WebworkScriptResult>();
    pending = completer;
    // The host's own contract: a cancellation ends the run as a *value*, which
    // is what lets the controller treat cancel and failure alike (§5.6).
    unawaited(run.cancellation.whenCancelled.then((reason) {
      if (completer.isCompleted) return;
      completer.complete(result(
        status: ScriptRunStatus.cancelled,
        error: WebworkScriptError(reason, kind: 'cancelled'),
      ));
    }));
    return completer.future;
  }

  void finish({ScriptRunStatus status = ScriptRunStatus.ok, Object? value}) {
    final completer = pending!;
    pending = null;
    if (!completer.isCompleted) {
      completer.complete(result(status: status, value: value));
    }
  }

  WebworkScriptResult result({
    required ScriptRunStatus status,
    Object? value,
    WebworkScriptError? error,
  }) =>
      WebworkScriptResult(
        record: ScriptRunRecord.fromResolution(
          resolveScriptPermissions(
            profile: ScriptProfile.full,
            settings: ScriptingPermissionSet.empty,
            document: ScriptingPermissionSet.empty,
          ),
          runId: 'run-1',
          startedAt: DateTime.now().toUtc(),
          sourceHash: 'hash',
          status: status,
          elapsed: const Duration(milliseconds: 7),
        ),
        value: value,
        error: error,
      );

  @override
  Future<WebworkScriptAnalysis> analyze(WebworkScriptSource source) async =>
      WebworkScriptAnalysis.clean;
}

void main() {
  // ───────────────────────────────────────────────────────────────────────
  group('R1 the gate', () {
    test('WONEPRPC108-1: a controller with no host is unavailable [0923]', () {
      final scripts = WebworkScriptController();
      addTearDown(scripts.dispose);

      expect(scripts.isAvailable, isFalse);
      expect(scripts.host, isA<WebworkUnavailableScriptHost>(),
          reason: 'non-null and unavailable, so "this build has no scripting" '
              'is a state the surface can describe rather than a null every '
              'call site has to test for');
    });

    test('WONEPRPC108-2: a host makes it available, and the language gate is '
        'separate [0923]', () {
      final scripts = WebworkScriptController(host: FakeScriptHost());
      addTearDown(scripts.dispose);
      final document = doc();

      expect(scripts.isAvailable, isTrue);
      expect(scripts.cannotRunReason(document.sections[idScript]!), isNull);

      // §5.1 — a body field, so this is the *disabled* case rather than the
      // absent one: editing the language turns it back on.
      final other = doc(language: 'python');
      final reason = scripts.cannotRunReason(other.sections[idScript]!);
      expect(reason, isNotNull);
      expect(reason, contains('python'));
      expect(reason, contains('dart'),
          reason: 'the tooltip names the value that would work, because the '
              'user can supply it');

      // And a section that is not a script at all can never run.
      expect(scripts.cannotRunReason(document.sections[idText]!), isNotNull);
    });
  });

  // ───────────────────────────────────────────────────────────────────────
  group('R2 a run, and what the controller holds while it goes', () {
    test('WONEPRPC108-3: state moves idle → running → finished [0923]',
        () async {
      final host = FakeScriptHost();
      final scripts = WebworkScriptController(host: host);
      addTearDown(scripts.dispose);
      final document = doc();

      expect(scripts.stateFor('a.webwork', idScript),
          WebworkScriptRunState.idle);
      expect(scripts.resultFor('a.webwork', idScript), isNull);

      final pending = scripts.run(
        document: document,
        locator: 'a.webwork',
        section: document.sections[idScript]!,
      );
      expect(scripts.stateFor('a.webwork', idScript),
          WebworkScriptRunState.running);
      expect(scripts.isRunning('a.webwork', idScript), isTrue);
      // §5.4 — a running panel offers Cancel and no verdict, so the previous
      // result must not still be readable as though it were this run's.
      expect(scripts.resultFor('a.webwork', idScript), isNull);
      expect(scripts.runningFor('a.webwork', idScript), isNotNull);

      host.finish(value: 1);
      await pending;

      expect(scripts.stateFor('a.webwork', idScript),
          WebworkScriptRunState.finished);
      expect(scripts.resultFor('a.webwork', idScript)!.value, 1);
      expect(scripts.runningFor('a.webwork', idScript), isNull);

      // The discriminating case, and the one §5.4 is actually about: a
      // *second* run, with a verdict already on the section. Asserting null
      // before the first run proves nothing — there is no result either way —
      // so a controller that simply returned whatever it held would pass. The
      // old verdict must not be readable as though it were this run's.
      final second = scripts.run(
        document: document,
        locator: 'a.webwork',
        section: document.sections[idScript]!,
      );
      expect(scripts.resultFor('a.webwork', idScript), isNull,
          reason: 'the previous verdict is not attributed to the run now '
              'going');
      host.finish(value: 2);
      await second;
      expect(scripts.resultFor('a.webwork', idScript)!.value, 2);
    });

    test('WONEPRPC108-4: the run carries the locator, the section and the '
        'settings ceiling [0923]', () async {
      final host = FakeScriptHost();
      final scripts = WebworkScriptController(
        host: host,
        settings: ScriptingPermissionSet.fromMap({
          'full': {'dcliBridges': false},
        }),
      );
      addTearDown(scripts.dispose);
      final document = doc();

      final pending = scripts.run(
        document: document,
        locator: 'a.webwork',
        section: document.sections[idScript]!,
      );
      host.finish();
      await pending;

      final run = host.runs.single;
      expect(identical(run.document, document), isTrue);
      expect(run.documentLocator, 'a.webwork',
          reason: 'the D35 agents corpus reports it, so a run started from the '
              'shell names the real document rather than the placeholder');
      expect(run.source.sectionId, idScript);
      expect(run.source.source, 'int main() => 1;');
      // The shell cannot compute a hash: the one implementation lives in the
      // host's own package, which it may not name (S26).
      expect(run.source.sourceHash, isNull);
      expect(run.settings.forProfile(ScriptProfile.full).dcliBridges, isFalse,
          reason: 'the D3 §1.2 ceiling reaches the run — without it every run '
              'would resolve against the built-in defaults whatever the user '
              'had configured');
    });

    test('WONEPRPC108-5: a second run is refused, not queued [0923]',
        () async {
      // §5.5 — "refused with an 'already running' notice rather than queued".
      // A queue would run the program twice, the second time against a document
      // the first run had already changed.
      final host = FakeScriptHost();
      final log = WebworkInMemoryDiagnostics();
      final scripts =
          WebworkScriptController(host: host, diagnostics: log);
      addTearDown(scripts.dispose);
      final document = doc();

      final first = scripts.run(
        document: document,
        locator: 'a.webwork',
        section: document.sections[idScript]!,
      );
      final second = await scripts.run(
        document: document,
        locator: 'a.webwork',
        section: document.sections[idScript]!,
      );

      expect(second, isNull);
      expect(host.runs, hasLength(1), reason: 'the host saw one run');
      expect(scripts.pendingNotice, contains('already running'));
      // Shown *and* recorded: the snack bar is consumed on display, so a
      // refusal nobody was watching would otherwise leave no trace.
      final event = log.events.last;
      expect(event.operation, 'script.run.refused');
      expect(event.fields['reason'], 'already-running');
      expect(event.fields['sectionId'], idScript);
      expect(event.fields.values.join(' '), isNot(contains('int main')),
          reason: 'a diagnostic carries locators and a reason, never source');

      host.finish();
      await first;
    });

    test('WONEPRPC108-6: refusals when the gate is shut [0923]', () async {
      final log = WebworkInMemoryDiagnostics();
      final scripts = WebworkScriptController(diagnostics: log);
      addTearDown(scripts.dispose);
      final document = doc();

      expect(
          await scripts.run(
            document: document,
            locator: 'a.webwork',
            section: document.sections[idScript]!,
          ),
          isNull);
      expect(log.events.last.fields['reason'], 'unavailable');

      // The language gate refuses through the same predicate the menu reads.
      final python = doc(language: 'python');
      final runnable = WebworkScriptController(host: FakeScriptHost());
      addTearDown(runnable.dispose);
      expect(
          await runnable.run(
            document: python,
            locator: 'a.webwork',
            section: python.sections[idScript]!,
          ),
          isNull);
      expect(runnable.pendingNotice, contains('python'));
    });

    test('WONEPRPC108-7: cancel ends the run as a value [0923]', () async {
      final host = FakeScriptHost();
      final scripts = WebworkScriptController(host: host);
      addTearDown(scripts.dispose);
      final document = doc();

      final pending = scripts.run(
        document: document,
        locator: 'a.webwork',
        section: document.sections[idScript]!,
      );
      scripts.cancel('a.webwork', idScript);
      final result = await pending;

      expect(result!.status, ScriptRunStatus.cancelled,
          reason: 'a cancelled run is a value and rolls back exactly as a '
              'failed one does (§5.6) — there is no second stop path');
      expect(scripts.stateFor('a.webwork', idScript),
          WebworkScriptRunState.finished);

      // Cancelling an idle section is a no-op rather than an error: a Cancel
      // control can be pressed a moment after the run ended.
      scripts.cancel('a.webwork', idScript);
      scripts.cancel('nope.webwork', idScript);
    });
  });

  // ───────────────────────────────────────────────────────────────────────
  group('R3 run state is device state (§5.4)', () {
    test('WONEPRPC108-8: nothing is written to the document [0923]', () async {
      final host = FakeScriptHost();
      final scripts = WebworkScriptController(host: host);
      addTearDown(scripts.dispose);
      final document = doc();
      final before = Map<String, Object?>.from(
          document.sections[idScript]!.content);

      final pending = scripts.run(
        document: document,
        locator: 'a.webwork',
        section: document.sections[idScript]!,
      );
      host.finish(value: 1);
      await pending;

      expect(document.sections[idScript]!.content, before);
      expect(document.dirty, isFalse,
          reason: 'a run that wrote nothing leaves the document clean — the '
              'verdict is device state and marks nothing');
    });

    test('WONEPRPC108-9: closing the document drops it [0923]', () async {
      final host = FakeScriptHost();
      final scripts = WebworkScriptController(host: host);
      addTearDown(scripts.dispose);
      final document = doc();

      final pending = scripts.run(
        document: document,
        locator: 'a.webwork',
        section: document.sections[idScript]!,
      );
      host.finish();
      await pending;
      expect(scripts.stateFor('a.webwork', idScript),
          WebworkScriptRunState.finished);

      scripts.forget('a.webwork', idScript);
      expect(
          scripts.stateFor('a.webwork', idScript), WebworkScriptRunState.idle);

      // And the whole-document form, which is what the shell calls when a
      // document leaves the open set.
      final again = scripts.run(
        document: document,
        locator: 'a.webwork',
        section: document.sections[idScript]!,
      );
      host.finish();
      await again;
      scripts.forgetDocument('a.webwork');
      expect(
          scripts.stateFor('a.webwork', idScript), WebworkScriptRunState.idle);
      expect(scripts.resultFor('a.webwork', idScript), isNull);
    });

    test('WONEPRPC108-10: two locators holding the same section id do not '
        'collide [0923]', () async {
      // The same document open twice under two names is ordinary — a copy, a
      // merge pane — and the section ids are identical in both.
      final host = FakeScriptHost();
      final scripts = WebworkScriptController(host: host);
      addTearDown(scripts.dispose);
      final a = doc();

      final pending = scripts.run(
        document: a,
        locator: 'a.webwork',
        section: a.sections[idScript]!,
      );
      host.finish(value: 'a');
      await pending;

      expect(scripts.stateFor('a.webwork', idScript),
          WebworkScriptRunState.finished);
      expect(scripts.stateFor('b.webwork', idScript),
          WebworkScriptRunState.idle);

      scripts.forgetDocument('b.webwork');
      expect(scripts.resultFor('a.webwork', idScript)!.value, 'a',
          reason: 'forgetting one document does not reach into another');
    });

    test('WONEPRPC108-11: a run that outlives its document reports and is not '
        'restored [0923]', () async {
      // Closing a tab mid-run drops the entry. Re-creating it when the answer
      // arrives would put a verdict back on a section nobody is looking at,
      // and leave it there.
      final host = FakeScriptHost();
      final scripts = WebworkScriptController(host: host);
      addTearDown(scripts.dispose);
      final document = doc();

      final pending = scripts.run(
        document: document,
        locator: 'a.webwork',
        section: document.sections[idScript]!,
      );
      scripts.forgetDocument('a.webwork');
      host.finish(value: 9);

      expect((await pending)!.value, 9, reason: 'the caller still hears');
      expect(
          scripts.stateFor('a.webwork', idScript), WebworkScriptRunState.idle);
    });

    test('WONEPRPC108-12: disposing cancels what is still running [0923]',
        () async {
      final host = FakeScriptHost();
      final scripts = WebworkScriptController(host: host);
      final document = doc();

      final pending = scripts.run(
        document: document,
        locator: 'a.webwork',
        section: document.sections[idScript]!,
      );
      scripts.dispose();

      expect((await pending)!.status, ScriptRunStatus.cancelled,
          reason: 'a workspace that closed does not leave a run going');
      // The **host** is not disposed here: this object did not build it, and
      // the composition root that did is the only one that knows whether
      // anybody else holds it.
      expect(host.isAvailable, isTrue);
    });
  });
}
