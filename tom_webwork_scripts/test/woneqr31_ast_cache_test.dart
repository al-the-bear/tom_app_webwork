/// woneqr31 — the D32 §6.1 parsed-AST cache.
///
/// `tom_d4rt` 1.224.0 splits `execute` at its parse: `D4rt.parse` returns a
/// `D4rtProgram` holding only syntax, and `executeProgram` runs one without
/// parsing again. The resident worker keeps a bounded LRU of them keyed by
/// `ScriptSource.sourceHash`, so re-running an unmodified script does not
/// re-parse it.
///
/// "Does not re-parse" is asserted as a **count**, not a timing: the worker
/// counts every call to `parse`, and the host sums what the worker reports per
/// run. A timing would say the same thing far less reliably — the saving is
/// about 2 ms of a run on a 6.4 kB script.
library;

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_scripts/tom_webwork_scripts.dart';

const idRoot = '7f3c9e21-1111-4a5b-8c6d-00000000a311';

WebworkDocument doc() => WebworkDocument(rootId: idRoot)
  ..adoptSection(WebworkSection(
      id: idRoot, headline: 'Root', type: WebworkSectionType.container))
  ..markClean();

/// One request for [source], as the host would send it.
WebworkScriptRequest request(String source, {int capacity = 32}) =>
    WebworkScriptRequest(
      runId: 'run-${source.hashCode}',
      snapshot: webworkEncodeDocumentSnapshot(doc()),
      source: source,
      sourceHash: WebworkScriptSource(source: source).sourceHash,
      entryPoint: 'main',
      arguments: const [],
      dcliBridges: false,
      agentsApi: false,
      budget: 1000,
      astCacheCapacity: capacity,
    );

/// A resident worker whose `done` payloads are collected, newest last.
(WebworkResidentScriptWorker, List<Map<Object?, Object?>>) worker() {
  final done = <Map<Object?, Object?>>[];
  final w = WebworkResidentScriptWorker((message) {
    if (message[0] == WebworkScriptMessage.done) {
      done.add(message[2]! as Map<Object?, Object?>);
    }
  });
  return (w, done);
}

void main() {
  group('WONEQR31 the worker caches parsed programs', () {
    test('WONEQR31-1: the second run of one source does not parse [1002]', () {
      final (w, done) = worker();
      const source = 'int main() => 41 + 1;';

      w.serve(request(source));
      expect(w.parseCount, 1);
      w.serve(request(source));

      expect(w.parseCount, 1,
          reason: 'D32 §6.1: re-running an unmodified script MUST NOT re-parse');
      expect([for (final d in done) d['value']], [42, 42]);
      expect([for (final d in done) d['parsed']], [true, false],
          reason: 'each run says whether it parsed, which is what the host '
              'counts');
      expect(w.cachedProgramCount, 1);
    });

    test('WONEQR31-2: an edit invalidates exactly the edited script [1002]',
        () {
      final (w, _) = worker();
      w.serve(request('int main() => 1;'));
      w.serve(request('int main() => 2;'));
      w.serve(request('int main() => 1;'));
      w.serve(request('int main() => 2;'));
      expect(w.parseCount, 2,
          reason: 'the key is the content hash: two sources, two parses');
    });

    test('WONEQR31-3: the cache is bounded and least-recently-used [1002]',
        () {
      final (w, _) = worker();
      void runIt(int n) => w.serve(request('int main() => $n;', capacity: 2));

      runIt(1);
      runIt(2);
      runIt(1); // 1 is now the most recent
      runIt(3); // evicts 2, the least recently used
      expect(w.cachedProgramCount, 2);
      expect(w.parseCount, 3);

      runIt(1);
      expect(w.parseCount, 3, reason: '1 survived: it was used after 2');
      runIt(2);
      expect(w.parseCount, 4, reason: '2 was evicted and parses again');
    });

    test('WONEQR31-4: a smaller capacity evicts at once [1002]', () {
      final (w, _) = worker();
      for (var n = 0; n < 5; n++) {
        w.serve(request('int main() => $n;'));
      }
      expect(w.cachedProgramCount, 5);
      w.serve(request('int main() => 9;', capacity: 2));
      expect(w.cachedProgramCount, 2,
          reason: 'the settings group can shrink between runs, and the bound '
              'holds from the run that says so');
    });

    test('WONEQR31-5: a source that will not parse is not cached [1002]', () {
      final (w, done) = worker();
      const broken = 'int main() { var a = ; }';
      w.serve(request(broken));
      w.serve(request(broken));
      expect(w.parseCount, 2);
      expect(w.cachedProgramCount, 0);
      expect([for (final d in done) (d['error']! as Map)['kind']],
          ['parse', 'parse']);
    });

    test('WONEQR31-6: two runs of one cached program share no state [1002]',
        () {
      // The program carries only syntax; `executeProgram` rebuilds the
      // declarations and the environment. A top-level a first run mutates is
      // back at its initializer for the second.
      final (w, done) = worker();
      const source = '''
var counter = 0;
int main() {
  counter = counter + 1;
  return counter;
}
''';
      w.serve(request(source));
      w.serve(request(source));
      expect(w.parseCount, 1);
      expect([for (final d in done) d['value']], [1, 1]);
    });
  });

  group('WONEQR31 through the host', () {
    test('WONEQR31-7: the host reports one parse for repeated runs [1002]',
        () async {
      final host = WebworkD4rtScriptHost();
      addTearDown(host.dispose);
      const source = 'int main() => 7;';

      for (var i = 0; i < 3; i++) {
        final result = await host.run(WebworkScriptRun(
          document: doc(),
          source: WebworkScriptSource(source: source),
        ));
        expect(result.value, 7);
      }
      expect(host.programParseCount, 1,
          reason: 'three runs, one parse, one worker');
      expect(host.workerSpawnCount, 1);
    }, timeout: const Timeout(Duration(seconds: 60)));

    test('WONEQR31-8: the capacity comes from the scripting settings group '
        '[1002]', () async {
      final host = WebworkD4rtScriptHost();
      addTearDown(host.dispose);
      final settings = ScriptingPermissionSet.empty.withAstCacheCapacity(1);

      Future<void> runIt(int n) => host.run(WebworkScriptRun(
            document: doc(),
            source: WebworkScriptSource(source: 'int main() => $n;'),
            settings: settings,
          ));

      await runIt(1);
      await runIt(2); // evicts 1 at capacity 1
      await runIt(1);
      expect(host.programParseCount, 3,
          reason: 'a capacity of one keeps only the last program');
    }, timeout: const Timeout(Duration(seconds: 60)));
  });
}
