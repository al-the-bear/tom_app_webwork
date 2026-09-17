# tom_webwork_scripts

The D32 §4.1 **`WebworkScriptHost`**, implemented over the D4rt interpreter —
**the one package in the product that may name an interpreter** (arc §5 rule 4).
`tom_webwork_core` declares the port and depends on neither `tom_d4rt` nor
`dcli`; `tom_webwork_core/tool/package_seams.dart` fails the build, at source
level rather than at the pubspec, if that ever stops being true.

- **`WebworkD4rtScriptHost`** — runs one D33 `script` section against one
  document. Permissions resolve **once**, at the top of `run`, from the three
  D32 §4.3.2 layers; everything downstream reads the resolved set and nothing
  re-derives it, so the run and its `ScriptRunRecord` cannot disagree about
  what was permitted. The record is minted through
  `ScriptRunRecord.fromResolution`, which is the only constructor that takes a
  resolution.
- **`registerWebworkScriptBridges`** — furnishes the interpreter for one run:
  the §2 DOM bridge corpus unconditionally, the `tom_d4rt_dcli` corpus **only**
  when the resolved permissions say `dcliBridges`. That gate is what makes
  `dcliBridges: false` a fact about a *program* rather than about a data
  structure: an unregistered library does not resolve, so
  `import 'package:dcli/dcli.dart'` fails at load rather than at first use.
- **The worker isolate** (`script_worker.dart`) — the far side of §6.2.
- **The §7.6 audit line** — the host takes a `diagnostics:` sink (a core
  `WebworkDiagnostics`) defaulting to the **discard** sink rather than being
  nullable, so there is no null check at the log site and no build in which
  forgetting to bind diagnostics changes what a script does. §7.6 calls the
  record an audit, and an audit written when the caller remembers to call the
  logger is a report — present on the path its author was thinking about and
  absent on the one that actually went wrong. So the host writes it itself, at
  `run`'s **single** result-construction point, which every ending funnels
  through: ok, failed, cancelled, timed out, unavailable. The level comes from
  the outcome; a narrowing document raises `documentWithheld` as a field but
  **not** the level (D-D32-5 again — it is a fact, not a complaint). The line
  carries the `sourceHash`, never the program, since a script is arbitrary text
  somebody pasted into a document and a log that quoted it would be a log that
  cannot be attached to a bug report.

A script's own failure is a **value**, never a throw (§3.3 rule 4). `run`
throwing means the *host* failed, which is a different thing.

## It is not a sandbox

D-D32-5, and it is load-bearing: a resolved `ScriptPermissions` is a
bridge-registration set plus two behavioural flags and a deadline. A script
under **any** resolved set still reaches `dart:io`. Withholding `dcliBridges`
removes an ergonomic path, not a capability — nothing in this package, and no
message derived from it, may describe a preference as containing a script.

## Why the DOM is replicated rather than marshalled

§6.2 describes the DOM as marshalled across the isolate boundary. Taken
literally that would mean a blocking call per DOM access, and it is not
implementable: `D4rt.execute` is **synchronous**, and Dart offers no
synchronous cross-isolate call. A script's `document.root` cannot await
anything.

So the boundary is crossed once in each direction instead of once per access:

- **Reads are local.** The worker rebuilds a `WebworkDocument` replica from a
  primitives snapshot (a live document is unsendable — it owns a broadcast
  `StreamController`) and the DOM reads it directly. A script therefore sees
  its own writes, which is the property that matters and the one a write-only
  channel would lose.
- **Writes are values.** Each becomes a `WebworkDomCommand`, applied to the
  replica *first* and then streamed to the owner, who applies it through the D2
  §2.3 mutation API. `SendPort` preserves order, so the owner replays the
  writes in the order the script made them — which is exactly what D2 §8.2
  promises about the change stream.

The owner's document therefore trails the worker's replica by the port's
latency. Nothing reads the owner's document during a run — the run *is* the
editor's operation — and a run that fails, times out or is cancelled rolls back
whatever had landed, newest-first, which is what §3.1 requires either way.

**The password exclusion comes free at that boundary.** The snapshot is encoded
through `SectionCodec`, which withholds a password section's body (format
§7.6), so no password content crosses into the interpreter's isolate at all.
§5's exclusion holds by the shape of the snapshot rather than by a check the
worker could skip.

## What `analyze` is, and is not

A **syntactic** check. Resolving a Webwork script's types would mean resolving
`package:webwork/webwork.dart`, which exists only as a bridge registration —
there is no source for an analyzer to read. D33 §3 gives the *editor* a real
`AnalysisDriver` over a summary bundle; this is the cheap gate in front of a
run, not a second implementation of that.

Analyses are cached on `sourceHash`. This is **not** the §6.1 AST cache, and
the difference is structural rather than an omission: an AST is not sendable,
and §6.2 puts the interpreter in a worker isolate spawned per run and killed at
the deadline, so there is no process in which a parsed unit both survives a run
and is reachable by the next. Caching the *analysis*, which is a list of plain
values, is the part of §6.1 this arrangement can honour; the rest waits on a
resident worker.

## Entry point

`package:tom_webwork_scripts/tom_webwork_scripts.dart` — the only one.

## Example

```dart
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_scripts/tom_webwork_scripts.dart';

Future<void> main(List<String> args) async {
  final WebworkDocument document = openTheDocument();
  const program = '''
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
''';

  final result = await WebworkD4rtScriptHost().run(WebworkScriptRun(
    document: document,
    source: WebworkScriptSource(
      source: program,
      sourceHash: webworkScriptSourceHash(program),
    ),
  ));

  if (!result.ok) {
    print('${result.status.name}: ${result.error!.message}');
  }
  print(result.record.toDiagnostics());
}
```

The compiled form of this section is
[`example/readme_example.dart`](example/readme_example.dart): every fence above
appears there verbatim, so a snippet that drifts from the API fails a test
rather than a reader.

## The script-facing surface

A script imports `package:webwork/webwork.dart` — the *product's* name, not
this Dart package's, because D33 sources are stored in documents and read by
people, so the import line is part of the user-facing surface. It provides a
global `document` and four bridged classes: `Document`, `Section`, `ChildList`
and `ChildSlot`.

The corpus is hand-written rather than generated because it is small, closed,
and deliberately **not** a mirror of the Dart API — `Section.type` is a string
here, matching the D1 §3.1 `type:` key the document itself uses, and the §2.4
typed content views are not in it at all.

License: GPL-3.0-or-later (all `tom_webwork_*` packages adopt the
`kdbx` / `appflowy_editor` license as the product license). The dependency arrow
is Webwork → Forge, never the reverse.

Quest context: `_ai/quests/webwork/` (D32 §4; D33; arc §5 rule 4, seam S30).

Status: 0.1.0 — green under `dart test`, which needs no network, no credential
and no editor.

The dcli-gate tests run against the real `tom_d4rt_dcli` corpus rather than a
stub, because a gate observed through a stub is a gate nobody tested.
