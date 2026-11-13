/// woneprpc103 — the worker isolate outlives a run, and what that costs.
///
/// §6.1 wants a parsed-AST cache keyed on `sourceHash`, and the per-run isolate
/// made one impossible: nothing could both survive a run and be reachable by
/// the next one. The worker is now resident, which is the structural half of
/// that; the cache itself, over `D4rt.parse`/`executeProgram`, is pinned in
/// `woneqr31_ast_cache_test.dart`. Runs here go through it, so the isolation
/// properties below (WONEPRPC103-2/-3) hold for a cached program too.
///
/// So what this file pins is what residency actually is, and what it must never
/// cost:
///
/// * one worker serves many runs (the property; the speed is measured, not
///   asserted — see the notes on `workerSpawnCount`);
/// * one interpreter per bridge set, so the §4.3.1 gate stays a fact about a
///   program even when an interpreter is reused;
/// * a run cannot see the previous run's document, declarations or writes;
/// * a timeout, a cancellation or a death **discards** the worker, so nothing a
///   broken run left behind can reach the next one;
/// * two runs cannot interleave.
library;

import 'dart:async';

import 'package:test/test.dart';
import 'package:tom_basics/utilities.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_scripts/tom_webwork_scripts.dart';

const idRoot = '7f3c9e21-1111-4a5b-8c6d-000000000001';
const idNote = '7f3c9e21-2222-4a5b-8c6d-000000000002';

WebworkDocument doc({String headline = 'Note'}) {
  final d = WebworkDocument.of(rootId: idRoot, sections: [
    WebworkSection(
      id: idRoot,
      headline: 'Root',
      type: WebworkSectionType.container,
      children: [WebworkChild(ref: WebworkRef(sectionId: idNote))],
    ),
    WebworkSection(
      id: idNote,
      headline: headline,
      type: WebworkSectionType.text,
      content: {'text': 'A note.'},
    ),
  ]);
  d.markClean();
  return d;
}

WebworkScriptSource src(String source) => WebworkScriptSource(
    source: source);

Future<WebworkScriptResult> run(
  WebworkD4rtScriptHost host,
  WebworkDocument document,
  String source, {
  ScriptProfile profile = ScriptProfile.agent,
  TomCancellationToken? cancellation,
}) =>
    host.run(WebworkScriptRun(
      document: document,
      source: src(source),
      profile: profile,
      settings: ScriptingPermissionSet.empty,
      cancellation: cancellation ?? TomCancellationToken.none,
    ));

/// A script that never ends, having first made one visible mutation.
const forever = '''
import 'package:webwork/webwork.dart';

void main() {
  document.require('$idNote').headline = 'Started';
  var n = 0;
  while (true) { n = n + 1; }
}
''';

void main() {
  group('WONEPRPC103 the worker is resident', () {
    test('WONEPRPC103-1: one worker serves many runs [0922]', () async {
      final host = WebworkD4rtScriptHost();
      addTearDown(host.dispose);

      expect(host.workerSpawnCount, 0,
          reason: 'nothing is spawned before the first run — a host that is '
              'built and never used costs an object, not an isolate');

      for (var i = 0; i < 4; i++) {
        final result = await run(host, doc(), 'int main() => $i;');
        expect(result.status, ScriptRunStatus.ok);
        expect(result.value, i);
      }

      expect(host.workerSpawnCount, 1,
          reason: 'four runs, one isolate. This is the whole item: the per-run '
              'isolate threw away everything d4rt had built the moment a run '
              'ended, and the spawn was never what that cost');
    }, timeout: const Timeout(Duration(seconds: 60)));

    test('WONEPRPC103-2: a later run never sees an earlier one\'s document '
        '[0922]', () async {
      // The hazard residency introduces. The `document` global is registered
      // once, into an interpreter that serves every run, so a registration that
      // captured a `WebworkDom` rather than a supplier would make every run
      // after the first read the *first* run's replica — silently, and with the
      // right shape.
      final host = WebworkD4rtScriptHost();
      addTearDown(host.dispose);

      final first = doc(headline: 'FIRST');
      final firstResult = await run(host, first, '''
import 'package:webwork/webwork.dart';
String main() {
  var note = document.require('$idNote');
  var was = note.headline;
  note.headline = 'CHANGED BY RUN ONE';
  return was;
}
''');
      expect(firstResult.value, 'FIRST');
      expect(first.sections[idNote]!.headline, 'CHANGED BY RUN ONE');

      final second = doc(headline: 'SECOND');
      final secondResult = await run(host, second, '''
import 'package:webwork/webwork.dart';
String main() => document.require('$idNote').headline;
''');

      expect(secondResult.value, 'SECOND',
          reason: 'the second run reads its own document. "CHANGED BY RUN ONE" '
              'would mean the interpreter kept the first run\'s DOM; "FIRST" '
              'would mean it kept the first snapshot');
      expect(first.sections[idNote]!.headline, 'CHANGED BY RUN ONE',
          reason: 'and the first document was not touched again');
    }, timeout: const Timeout(Duration(seconds: 60)));

    test('WONEPRPC103-3: a later run cannot reach an earlier one\'s '
        'declarations [0922]', () async {
      // The other half of cross-run isolation: script-declared state. A
      // resident interpreter that did not reset its global environment between
      // runs would let one script leave a top-level behind for the next.
      final host = WebworkD4rtScriptHost();
      addTearDown(host.dispose);

      final planted = await run(host, doc(), '''
int plantedByRunOne() => 7;
int main() => plantedByRunOne();
''');
      expect(planted.status, ScriptRunStatus.ok);
      expect(planted.value, 7);

      final later = await run(host, doc(), 'int main() => plantedByRunOne();');
      expect(later.status, ScriptRunStatus.failed,
          reason: 'the declaration did not survive into the next run');
      expect(later.value, isNull);
    }, timeout: const Timeout(Duration(seconds: 60)));

    test('WONEPRPC103-4: a timeout discards the worker [0922]', () async {
      // `D4rt.execute` is synchronous, so a runaway script cannot be asked to
      // stop: the isolate must be killed, and the residency dies with it. That
      // is the restart cost, and it is also what makes "no poisoned interpreter
      // survives" structural rather than a claim — there is no interpreter left
      // to be poisoned.
      final host = WebworkD4rtScriptHost();
      addTearDown(host.dispose);

      final warmUp = await run(host, doc(), 'int main() => 1;');
      expect(warmUp.status, ScriptRunStatus.ok);
      expect(host.workerSpawnCount, 1);

      final timing = doc();
      timing.updatePreferences('scripting', {
        'agent': {'timeoutMs': 700},
      });
      final result = await run(host, timing, forever);

      expect(result.status, ScriptRunStatus.timedOut);
      expect(timing.sections[idNote]!.headline, 'Note',
          reason: 'the mutation it managed was rolled back, newest-first');
      expect(host.workerSpawnCount, 1,
          reason: 'the worker is discarded, not respawned eagerly — a host that '
              'spawned a replacement nobody needed would pay for every timeout '
              'twice');

      // And the next run gets a working host, from a *new* isolate.
      final after = await run(host, doc(), 'int main() => 42;');
      expect(after.status, ScriptRunStatus.ok);
      expect(after.value, 42);
      expect(host.workerSpawnCount, 2,
          reason: 'the timed-out worker was not reused');
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('WONEPRPC103-5: a cancellation discards it too [0922]', () async {
      final host = WebworkD4rtScriptHost();
      addTearDown(host.dispose);
      await run(host, doc(), 'int main() => 1;');
      expect(host.workerSpawnCount, 1);

      final cancelled = doc();
      final source = TomCancellationSource();
      final future = run(host, cancelled, forever, cancellation: source.token);
      await Future<void>.delayed(const Duration(milliseconds: 400));
      source.cancel('the user pressed stop');

      final result = await future;
      expect(result.status, ScriptRunStatus.cancelled);
      expect(cancelled.sections[idNote]!.headline, 'Note');

      final after = await run(host, doc(), 'int main() => 9;');
      expect(after.value, 9);
      expect(host.workerSpawnCount, 2,
          reason: 'a cancelled run leaves an interpreter mid-statement, which '
              'is as unknown a state as a timed-out one');
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('WONEPRPC103-6: an abandoned run\'s writes never reach the next one '
        '[0922]', () async {
      // The failure a shared port makes possible and a per-run isolate could
      // not: a `command` still in flight when its run is abandoned, applied to
      // whatever is running now — after the abandoned run's rollback has
      // already reversed everything else. Every message carries its run id for
      // this one reason.
      final host = WebworkD4rtScriptHost();
      addTearDown(host.dispose);

      final abandoned = doc();
      abandoned.updatePreferences('scripting', {
        'agent': {'timeoutMs': 500},
      });
      // Writes all the way to the deadline, so a command is plausibly in
      // flight when the run is abandoned — but only every thousandth
      // iteration, because writing on every one exhausts the §6.2 mutation
      // budget first and the run ends `failed` rather than `timedOut`. (That
      // is the budget working; it is just not the ending this test is about.)
      final timedOut = await run(host, abandoned, '''
import 'package:webwork/webwork.dart';
void main() {
  var note = document.require('$idNote');
  var n = 0;
  while (true) {
    n = n + 1;
    if (n % 1000 == 0) { note.headline = 'spin \$n'; }
  }
}
''');
      expect(timedOut.status, ScriptRunStatus.timedOut);
      expect(abandoned.sections[idNote]!.headline, 'Note');

      final next = doc(headline: 'UNTOUCHED');
      final result = await run(host, next, 'int main() => 1;');
      expect(result.status, ScriptRunStatus.ok);
      expect(next.sections[idNote]!.headline, 'UNTOUCHED',
          reason: 'no write from the abandoned run landed on the next '
              'document');
      expect(next.dirty, isFalse,
          reason: 'and the next document was not even touched');
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('WONEPRPC103-7: concurrent runs are serialized, not interleaved '
        '[0922]', () async {
      // One worker, one synchronous interpreter: a second run cannot execute
      // while the first is running whatever the host does. Queueing makes that
      // a property rather than an accident — two runs sharing one port with no
      // queue would interleave their command streams onto whichever sink the
      // listener happened to be holding.
      final host = WebworkD4rtScriptHost();
      addTearDown(host.dispose);

      final a = doc();
      final b = doc();
      final both = await Future.wait([
        run(host, a, '''
import 'package:webwork/webwork.dart';
int main() {
  var note = document.require('$idNote');
  for (var i = 0; i < 50; i++) { note.headline = 'a\$i'; }
  return 1;
}
'''),
        run(host, b, '''
import 'package:webwork/webwork.dart';
int main() {
  var note = document.require('$idNote');
  for (var i = 0; i < 50; i++) { note.headline = 'b\$i'; }
  return 2;
}
'''),
      ]);

      expect(both.map((r) => r.status), everyElement(ScriptRunStatus.ok));
      expect(both.map((r) => r.value), [1, 2]);
      expect(a.sections[idNote]!.headline, 'a49',
          reason: 'A ended with its own last write, not with one of B\'s');
      expect(b.sections[idNote]!.headline, 'b49');
      expect(host.workerSpawnCount, 1,
          reason: 'and both went through the one worker');
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('WONEPRPC103-8: the two bridge sets get two interpreters [0922]',
        () async {
      // Residency's other hazard: a registered corpus cannot be withdrawn, so
      // an interpreter that served a `full` run would resolve
      // `package:tom_dcli/dcli.dart` for every later script — including an `agent`
      // one whose resolved permissions withheld it. §4.3.1 stays a fact about
      // a program because the worker keeps one interpreter per flag.
      final host = WebworkD4rtScriptHost();
      addTearDown(host.dispose);

      const dcli = '''
import 'package:tom_dcli/dcli.dart';
String main() => exists('.') ? 'reached' : 'reached';
''';

      final full = await run(host, doc(), dcli, profile: ScriptProfile.full);
      expect(full.status, ScriptRunStatus.ok);
      expect(full.value, 'reached');

      // Same worker, same process, immediately afterwards.
      final agent = await run(host, doc(), dcli, profile: ScriptProfile.agent);
      expect(agent.status, ScriptRunStatus.failed,
          reason: 'the agent profile must not inherit the corpus the full run '
              'registered — which is exactly what one shared interpreter would '
              'have given it');
      expect(host.workerSpawnCount, 1,
          reason: 'two interpreters, one isolate');
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('WONEPRPC103-10: a script that merely fails keeps the worker [0922]',
        () async {
      // The discard is narrow on purpose. A thrown exception and an exhausted
      // mutation budget both come back through a clean `done` — the worker
      // finished the run and is idle — so respawning would charge a full
      // restart for a typo, which is the commonest ending there is while
      // somebody is writing a script. Only a run that was ABANDONED mid-
      // execution leaves a state nobody can describe.
      final host = WebworkD4rtScriptHost(mutationBudget: 2);
      addTearDown(host.dispose);
      await run(host, doc(), 'int main() => 1;');
      expect(host.workerSpawnCount, 1);

      final threw = await run(host, doc(), 'int main() => throw "boom";');
      expect(threw.status, ScriptRunStatus.failed);
      expect(host.workerSpawnCount, 1,
          reason: 'a script exception is the script failing, not the worker');

      final budget = await run(host, doc(), '''
import 'package:webwork/webwork.dart';
void main() {
  var note = document.require('$idNote');
  for (var i = 0; i < 20; i++) { note.headline = 'x\$i'; }
}
''');
      expect(budget.status, ScriptRunStatus.failed);
      // And it says so. A script's overrun is thrown inside an interpreted
      // frame, so d4rt wraps it — which left the one §6.2 mechanism a user can
      // act on arriving as an opaque `RuntimeD4rtException` that tells somebody
      // whose loop writes too much nothing about their loop.
      expect(budget.error!.kind, 'budget');
      expect(budget.error!.message, startsWith('WebworkDomBudgetException'));
      expect(budget.error!.message, contains('budget of 2'));
      expect(budget.error!.message, isNot(contains('Unexpected error')),
          reason: "d4rt's wrapper prefix is stripped: what is left is the "
              'sentence that names the limit');
      expect(host.workerSpawnCount, 1,
          reason: 'the budget stopping a run is the budget working, and it '
              'stops the run through the same clean report');

      final after = await run(host, doc(), 'int main() => 3;');
      expect(after.value, 3);
      expect(host.workerSpawnCount, 1,
          reason: 'and the worker that served all of them is still the one');
    }, timeout: const Timeout(Duration(seconds: 60)));

    test('WONEPRPC103-9: dispose releases the worker [0922]', () async {
      final host = WebworkD4rtScriptHost();
      await run(host, doc(), 'int main() => 1;');
      expect(host.workerSpawnCount, 1);

      await host.dispose();
      // Disposing twice is safe: there is nothing to release the second time.
      await host.dispose();

      final after = await run(host, doc(), 'int main() => 2;');
      expect(after.value, 2,
          reason: 'a disposed host is still usable — dispose releases the '
              'isolate, it does not retire the object');
      expect(host.workerSpawnCount, 2);
      await host.dispose();
    }, timeout: const Timeout(Duration(seconds: 60)));
  });
}
