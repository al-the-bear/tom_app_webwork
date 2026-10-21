/// woneqr31 — the D32 §6.1 parsed-AST cache, through Webwork's host.
///
/// The cache itself — a bounded LRU of `D4rtProgram`s keyed by the source
/// hash, re-running an unmodified script without parsing it, an edit
/// invalidating exactly the edited script, a parse failure never cached, two
/// runs of one program sharing no state — is `tom_d4rt_host`'s and is held by
/// its `HOST-W1` cases. What is Webwork's is that the host keys it on
/// `ScriptSource.sourceHash` and sizes it from the D3 §1.2 `scripting`
/// settings group.
///
/// "Does not re-parse" is asserted as a **count**, not a timing: the host
/// sums what the worker reports per run.
library;

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_scripts/tom_webwork_scripts.dart';

const idRoot = '7f3c9e21-1111-4a5b-8c6d-00000000a311';

WebworkDocument doc() => WebworkDocument.of(rootId: idRoot, sections: [
  WebworkSection(
  id: idRoot, headline: 'Root', type: WebworkSectionType.container),
])
  ..markClean();

void main() {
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
