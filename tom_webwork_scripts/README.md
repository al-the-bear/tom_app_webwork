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
  `TomDiagnostics`) defaulting to the **discard** sink rather than being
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
under **any** resolved set still reaches `dart:io`: the interpreter refuses it by
default, so the host grants it to every interpreter it builds
(`webworkGrantScriptPermissions` — files, processes, sockets and `Platform`),
and `test/woneprpd150_dart_io_test.dart` asserts it under both profiles.
Withholding `dcliBridges` removes an ergonomic path, not a capability — nothing in this package, and no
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
through `WebworkSectionCodec`, which withholds a password section's body (format
§7.6), so no password content crosses into the interpreter's isolate at all.
§5's exclusion holds by the shape of the snapshot rather than by a check the
worker could skip.

## What `analyze` is, and is not

A **syntactic** check. Resolving a Webwork script's types would mean resolving
`package:webwork/webwork.dart`, which exists only as a bridge registration —
there is no source for an analyzer to read. D33 §3 gives the *editor* a real
`AnalysisDriver` over a summary bundle; this is the cheap gate in front of a
run, not a second implementation of that.

Analyses are cached on `sourceHash`. That is the gate's cache; the §6.1 AST
cache, which saves the interpreter's own parse, lives in the worker — see
below.

## The AST cache (D32 §6.1)

`D4rt.parse` returns a `D4rtProgram` holding only syntax, and
`D4rt.executeProgram` runs one without parsing again. The resident worker keeps
a **bounded LRU** of them keyed by `ScriptSource.sourceHash`, which the host
sends with each request, so re-running an unmodified script — or re-evaluating
a lowered formula whose source has not changed — does not re-parse. Measured on
a 6.4 kB script the parse is about 2.2 ms of a 6.7–9 ms run.

- **Keyed by content.** An edit changes the hash, so it invalidates exactly the
  edited script.
- **Bounded.** The capacity is the D3 §1.2 `scripting` settings group's
  `astCacheCapacity` (default 32), carried on every request; a smaller value
  evicts at once. A document's own `preferences.scripting` group may not carry
  the key: the cache is the machine's, not the document's.
- **Process-local, never persisted.** The cache dies with the worker, so a
  timeout, a cancellation, an isolate death or `dispose` empties it.
- **One program, any interpreter, no shared state.** A program holds no
  interpreter state, so one entry serves all four bridge-set interpreters, and
  `executeProgram` rebuilds declarations and environment for every run.
- **A source that will not parse is not cached.**
- **Observable as a count.** `WebworkResidentScriptWorker.parseCount` counts
  calls to `parse`, every `done` says whether its run parsed, and
  `WebworkD4rtScriptHost.programParseCount` sums them: three runs of one source
  report 1.

## The analysis stub (`script_api/`)

D33 §3's editor analyses a script against `script_api/`, a package named
`webwork` whose two libraries **declare** what the bridges provide, since there
is no source behind `package:webwork/webwork.dart`. It is generated, never
hand-written:

```bash
dart run tool/write_script_api.dart
```

The generator reads the same `BridgedClass` values and the same global tables
(`webworkScriptGlobals`, `webworkAgentGlobals`) that registration uses. The
suite fails when the committed stub differs from a fresh render, and it
analyses a real script against the stub (clean) and a misspelled one (not).
The bridges record names and not signatures, so every member is `dynamic` and
a method is a `dynamic` getter: the analyzer checks that a name exists, and the
run checks how it is called. After regenerating, rebuild the editor's summary
scope in both composition roots, as their `buildkit.yaml` says.

## The worker is resident

The isolate outlives a run and serves many. It was spawned per run, which threw
away everything d4rt had built the moment a run ended — and the *spawn* was
never what that cost. Measured on a 6.4 kB script, in one process, alternating:

| | per-run isolate | resident | |
| --- | --- | --- | --- |
| `agent` profile | 6 509 µs / 4 186 µs | 3 391 µs / 2 296 µs | **≈ 47 % less** |
| `full` profile | 3 211 µs / 3 288 µs | 1 719 µs / 1 322 µs | **≈ 50 % less** |

A bare `Isolate.spawn` + round trip + kill is 0.2–0.6 ms of that. The rest was
d4rt re-furnishing an interpreter it had already furnished.

Residency costs three things, and each is answered rather than hoped for:

- **One interpreter per bridge set.** A registered corpus cannot be
  unregistered, so the worker keeps one `D4rt` per *set* of them — the dcli
  corpus and the D35 agents corpus, so four at most. An `agent` run reaches an
  interpreter into which neither was ever registered, so §4.3.1 is still a fact
  about a program. The key is the whole set rather than one flag: two gated
  corpora make four interpreters, and keying on one would have handed a run the
  other corpus because an earlier run with the same key had registered it.
- **The DOM is supplied, not captured.** The registration happens once; the slot
  it reads is repointed at each run's replica. A captured `WebworkDom` would
  have made every run after the first read the first run's document — silently,
  and with the right shape.
- **Each run releases what the interpreter retained.** A resident `D4rt` pins
  its last run's parsed unit, visitor and script-declared environment for the
  life of the instance — the retention d4rt's own `dispose` exists to release,
  and the one residency would otherwise have introduced. It keeps the
  process-global pool, the warm parent and the bound module environments, so it
  costs nothing residency is for, and it leaves the AST cache alone: `dispose`
  releases the module loader's parsed units, while a cached `D4rtProgram`
  holds its own unit outside the loader.
- **An abandoned run discards the worker.** `D4rt.execute` is synchronous, so a
  runaway script cannot be asked to stop and the isolate must be killed. A
  timeout, a cancellation, a rejected write and an isolate death are all treated
  that way. A script that merely *failed* is not: its exception came back
  through a clean `done`, the worker is idle and correct, and respawning would
  charge a full restart for a typo.

## Where a run failed (D33 §5.4)

`WebworkScriptError.frames` has two producers, and the message is neither.

- **A parse failure** is answered by `analyze`, the syntactic gate already
  running in front of every run, which knows each parse error's exact offset.
  d4rt states its own as prose inside the message, so the worker forwards no
  position for a parse failure; the host asks the analyzer again when a run
  comes back `kind: 'parse'`, and the gate and the verdict cannot disagree.
- **A runtime failure** is answered by the interpreter. `D4rt.lastErrorTrace`
  lists the interpreted frames the error passed through, innermost first, each
  with the script function's name and the 1-based line and column of the
  statement it was running. The worker keeps the main program's frames (an
  imported library's lines are somebody else's file) and carries them over the
  port as `WebworkScriptFrame(line, column, member)`. A `throw` three calls
  deep reports three frames. The UI controller maps a spliced line back to the
  section it was written in.

A failure whose producer stated nothing carries no frames — in `tom_d4rt`
1.224.0 that includes an undefined name, which reaches the host with an empty
trace — and the panel shows the message alone.

What this replaced was worse than nothing: the line had been scraped out of the
message with `RegExp(r'[Ll]ine[: ]\s*(\d+)')`, which found the right number for
a parse diagnostic and would equally have found one a user wrote into their own
error text.

The log takes a frame's line and column and **withholds its `member`** (a
function name is program text), and only the message's first line, because
`SourceCodeD4rtException` quotes the whole program in `Problematic code: [...]`
and D3 §7.1 logs locators, never contents.

## What a run prints (D33 §5.4)

Two facts about the interpreter decided the shape, and both were measured
rather than assumed.

**`print` reaches the enclosing zone.** d4rt's `print` is a `NativeFunction`
that calls Dart's, which routes through `Zone.current.print` — so the worker
wraps `execute` in a zone and captures it. Only `execute` is wrapped, so the
worker's own diagnostics are not swallowed into somebody's transcript.

**`dart:io`'s streams are redirected into the transcript.** The host grants
`dart:io`, so a script can write to its `stdout` and `stderr` as well as to
D32 §4.1's sinks in the webwork library — and left alone those lines would go to
a console nobody using the app sees. The worker installs
`WebworkTranscriptStdout` for both through `IOOverrides`, which is what
`dart:io`'s getters consult, and it follows the transcript's rule: `write` and
`writeln` are one line each, and bytes are decoded and split into lines. Every
producer — `print`, the sinks, `dart:io` — calls the same emitter, which buys
the property §5.4 actually wants: both streams arrive through one call, in one
order, over a port that preserves it, so the interleaving is a fact rather than
a reconstruction.

The transcript is **bounded in the worker** — a host-side cap would still have
paid the port for every line of a runaway — and the drop count travels back
with the verdict, because the owner cannot tell "the script stopped printing"
from "the worker stopped sending". It is on the **result** and never on the
record: `webworkLogScriptRun` writes the record to the D3 §7 log, and §7.1 logs
locators and never contents.

A caller receives lines live through `WebworkScriptRun.onOutput`, a sink passed
*in* rather than a `Stream` handed back — a stream obtained after `run()`
returns has already missed whatever the program printed first, and the first
line is the one a debugging session is usually about.

## The host is built by a composition root, and released by it

`WebworkD4rtScriptHost` holds a **resident worker isolate**. Nothing else in a
process knows about it, so the root that builds it releases it — `dispose()`,
and `isDisposed` records that it happened, because an isolate leak is invisible
to a test framework and "the root owns its teardown" would otherwise be a claim
resting on a reading of the source.

`dispose()` is on this class rather than on `WebworkScriptHost`: the port
describes what a caller asks of a host, and only this implementation holds an
isolate. A build that links no host at all gets
`WebworkUnavailableScriptHost`, whose `isAvailable` is false — and D32 §1.2
makes that the **S25 capability seam**, so every script-triggered affordance is
hidden rather than disabled. Scripting is present standalone and may be absent
embedded, with no code fork.

A run's undo group is labelled `Run "<headline>"` (D33 §5.6 — "labelled with the
script section's headline"), resolved from the document at run time rather than
taken as a field, because a headline is a *current* fact about a section. A
program with no section behind it — D34's lowered formulas, a host-synthesized
run — keeps a generic label rather than borrowing one it does not have. The run
id stays on the record, where a log can use it.

`WebworkScriptSource.sourceHash` is **derived, never supplied**: the SHA-256 of
the source, computed in core by the product's one hash (`tomSha256OfText`,
which also names a D21 asset). The shell, this host and an agent tool therefore
cannot name the same program two ways, and the §6.1 cache key and the §7.6
record's `sourceHash` are the same string by construction.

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

  // Whoever builds the host releases it. It keeps a worker isolate resident
  // between runs, and a process does not exit while one is alive.
  final host = WebworkD4rtScriptHost();
  try {
    final result = await host.run(WebworkScriptRun(
      document: document,
      source: WebworkScriptSource(source: program),
    ));

    if (!result.ok) {
      print('${result.status.name}: ${result.error!.message}');
    }
    print(result.record.toDiagnostics());
  } finally {
    await host.dispose();
  }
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
global `document`, the structural classes — `Dom`, `Document`,
`DocumentMetadata`, `Section`, `SectionPath`, `ChildList`, `ChildSlot`, `Ref` —
and the D32 §2.4 **typed content views**, reached as `section.view` (or
`section.contentAs<SheetView>()`):

```dart
var tasks = document.require('<uuid>').view;   // TodoView
tasks.complete('item-id');

var numbers = document.require('<uuid>').view; // SheetView
numbers.setValue('A1', 7);
numbers.cell('B1').value;                      // the COMPUTED value

var prose = document.require('<uuid>').view;   // TextView
prose.appendParagraph('Added by a script.');
prose.setBlockText(1, 'Rewritten.');           // keeps the block's anchor id
prose.text;                                    // this section's own words
prose.expandedText;                            // as a reader sees it, embeds in place
```

One view per section type — `TextView`, `SheetView`, `TodoView`, `KanbanView`,
`CalendarView`, `PasswordView`, `ScriptView`, `DatasetView`, and a bodyless one
for `container`. Every write goes through the same sink the structural handles
use, so a view adds no second write path and the whole run stays one undo
group. Nearly every write is one `updateContent`; the exception is
`SheetView`'s `insertRow` / `deleteRow` / `insertColumn` / `deleteColumn`,
each **one** `restructureSheet` command whose replay performs the whole D7 §6
rewrite on the worker's replica and on the document alike. What a run cannot
reach — sheets in other open documents, the folder's annotation anchors — it
reports in `WebworkScriptResult.sheetShifts`, and the shell follows those into
the same Undo.

The **`formula` namespace** is the D34 §5.2 surface over the same function
objects the grid evaluates with: the 24 catalog functions under the rename
table, the single-range aliases, the operators, the literal constructors and
`formula.sheet(ref)`, which reads a spreadsheet section by 0-based index,
resolving the reference from the run's document through the run's resolver —
a locator is relative to the run's document, so `'main.webwork#<uuid>'` names
the run's own; a reference into another open document is `#REF!` throughout,
because the owner lends no other document to a run (D32 §2.1). Results reach a
script as plain Dart — a number, a
string, a bool, null for a blank, a list for a range — so they can be used in
ordinary expressions; an error stays a `FormulaError` the script can hold, read
`token` from and pass back, because flattened to text it would stop
propagating:

```dart
var total = formula.rangeSum(numbers.range(0, 0, 2, 0)) + 1;
var other = formula.sheet('#<uuid>');
var broken = formula.add(formula.error('#REF!'), 1);   // still #REF!
```

The bridged names are the spec's (`TodoView`), not the Dart class's
(`WebworkTodoContentView`): a script author is writing against D32 §2.4, and the
longer Dart name exists only to stay clear of the content-type packages' widget
names.

The corpus is hand-written rather than generated because it is small, closed,
and deliberately **not** a mirror of the Dart API — `Section.type` is a string
here, matching the D1 §3.1 `type:` key the document itself uses, and the §2.4
typed content views are not in it at all.

## The rest of the D32 §2 surface

`package:webwork/webwork.dart` also provides the D32 §2.1 entry point and the
rest of §4.2's `ScriptContext` as globals:

```dart
dom.documents;                        // every open document's locator
dom.currentDocument.locator;          // where this one is open
dom.parseRef('../guide.webwork#<uuid>').sectionId;
section;                              // the invoking script section, or null
currentSheet;                         // a sheet-scoped run's sheet, or null
args;                                 // the run's arguments, as main() gets them

document.find({'type': 'text'}, sort: ['headline', 'created']);
document.metadata.lifecycleState;     // 'open·clean' | 'open·dirty'
document.deleteSection('<uuid>');
document.save();                      // the owner's save, after the run

var shared = document.section('<uuid>');
shared.path.depth;  shared.parent;  shared.effectiveCategories;
shared.contentAs<SheetView>();        // or an ArgumentError
```

- **A run reaches its own document only.** `dom.documents` lists what the shell
  has open, and `dom.document(other)` refuses rather than answering null: the
  owner holds those documents on the other side of the isolate boundary, and a
  DOM call cannot wait for it. `openIfNeeded` refuses for the same reason — no
  opener is bound inside a run.
- **`document.save()` is the owner's.** It is refused unless the resolved
  permissions say `allowSave` — a `full` run may, an `agent` run may not — and
  the caller bound a save to the run (`WebworkScriptRun.save`; the shell binds
  the lifecycle's, the D3 path its Save button takes). In the worker it is a
  command; the host performs it once the run has kept its writes, so a run that
  fails never saves, and the outcome is on the result
  (`WebworkScriptResult.saved`, or `saveFailure` when storage refused — the
  run's writes are kept either way).
- **A handle to a deleted section throws on read as well as on write**, and the
  run fails with the script's position, as D32 §6.4 says.
- **A password section's `content` is empty** on every handle, and its view's
  `plainText` is the Title.
- **`insertBlock` takes the closed D6 §2.2 set, and `setCategories` the D2 §3.2
  names.** Anything else fails the run.

## The D4rt formula backend (D34 §4.3)

`D4rtFormulaBackend` evaluates a formula by interpreting its **lowered** Dart
expression, behind `tom_core_formula`'s `FormulaEvaluationBackend` port. It is here because
only this package may name an interpreter (S29). Each evaluation runs in an
interpreter furnished with exactly two bridges under
`package:webwork/formula.dart` — `formula`, built from `tom_core_formula`'s
name tables and
holding no catalog function of its own, and `currentSheet` — and granted no
permission. It never shares the script host's interpreter, which carries the
DOM and `dart:io`. A D7 §2.3 reference into another sheet evaluates that
sheet's formula from inside a bridge call, so there is one interpreter per
nesting depth; values stay in the sealed `FormulaValue` hierarchy throughout.

It is **not the default** and is not offered as one. The D34 §4.4 differential
suite (`test/woneqr15_differential_suite_test.dart`) runs every row of
`tom_core_formula`'s conformance corpus (`FormulaCorpus`, from
`package:tom_core_formula/testing.dart` — seven classes, one row per case)
through both backends and requires structurally equal results; a catalog
addition adds rows, not code. `tool/formula_backend_benchmark.dart` is the §4.5
promotion gate (G1–G5, `runFormulaPromotionGate`) with the native backend
measured in the same run. On the
development MacBook Pro it reports G1 and G4 failing — a cold load of 10 000
formula cells takes about 1.9 s against native's 0.19 s, about ten times slower
— and G2, G3 and G5 passing, so native stays the default. The desktop root
selects the backend from the `formulaBackend` device setting at start-up.

## What an agent-initiated run can see (D35 §4)

An agent-initiated run (`ScriptProfile.agent`) gets the **scope-bound proxy**
as its `document`: a password section is not there at all, and its slot in a
parent reads `isOpaque`, keeping its index. The owner applies such a run's
writes through the proxy's sink again, against the real document, rather than
trusting what the worker's replica accepted. A user-initiated run's `document`
is the whole document (§4.7). Every **agent tool call** receives the proxy
whatever the profile, so a user's script calling `agents.invoke` meets the same
absence an agent does.

## Audit entries of a script's agent tool calls (D35 §6.3)

A user's script that calls `agents.invoke` records each call in a log inside the
worker. Each batch goes back to the owner as a port message as the call ends, so
a run the owner abandons still reports the calls it completed. They arrive on
`WebworkScriptResult.agentAudit`, marked rolled back when the run did not
survive; the caller appends them to its own log. An agent-initiated run needs
none of this, because its writes are replayed inside the calling tool's zone and
observed there.

## Budgets a tool-driven run is held to (D35 §10)

`WebworkScriptRun` may carry its own `stepBudget` and `timeBudget`, which a
tool-driven run takes from its D35 invocation. The host applies the **tighter**
of each and its own ceiling — the mutation budget and the resolved permission
timeout — so an agent's run can be held tighter than a user's, never looser. A
run that exceeds either is abandoned and rolled back like any failed run.

## The agents corpus, and the guard it is

`package:webwork/agents.dart` is a **second** library, registered only when the
resolved permissions say `agentsApi` — exactly as the dcli corpus is gated on
`dcliBridges`. It provides a global `agents`, which renders the D35 §3 tool
registry:

```dart
import 'package:webwork/agents.dart';

var hits = agents.invoke('webwork_find_sections', {'query': 'quick fox'});
var toc  = agents.invoke('webwork_get_toc', {});
agents.invoke('webwork_update_section', {'sectionId': id, 'headline': 'New'});
```

Two classes, not one method per tool: the registry *is* the surface, and a
bridge with ten members would be a second enumeration of it. Refusals arrive as
an `AgentToolError` carrying the D35 §3.6 `code`, so a script reacts to
`E_NOT_FOUND` rather than matching prose.

**Withholding it removes no capability.** A `full` script reaches the same
document through `document`, and reaches nothing through `agents` it could not
reach otherwise. What the corpus adds is the half of the surface that is not a
DOM walk — the D2 §5 index, the D2 §6 table of contents, the cross-document
list — in the same words an agent uses. The `agent` profile withholds it
**solely** as the agent → script → agent recursion guard (D32 §4.3.1,
D-D32-6), and that is the only thing the missing registration is claimed to
achieve.

**A script cannot start another script**, and that is structural twice over.
`webwork_run_script` is not in this presentation at all — `webworkScriptAgentTools`
is the registry filtered by `needsExecution`, and seam **D35-2** fails the
build if this package reaches for the unfiltered set — so calling it is
`E_INVALID_ARGUMENT: No tool named …`, indistinguishable from a typo, as §3.6
requires. And the tool context grants no execution consent, so
`webwork_create_script_section` with `run: true` is refused before the section
is created. Authoring *is* offered, because §3.4's point is that an
agent-written script is a reviewable artefact before it is a running program.

License: GPL-3.0-or-later (all `tom_webwork_*` packages adopt the
`kdbx` / `appflowy_editor` license as the product license). The dependency arrow
is Webwork → Forge, never the reverse.

Quest context: `_ai/quests/webwork/` (D32 §4; D33; arc §5 rule 4, seam S30).

Status: 0.1.0 — green under `dart test`, which needs no network, no credential
and no editor.

Measurements in this file are medians over eight runs, alternating arms in one
process so that JIT warm-up cannot fall entirely on one of them.

The dcli-gate tests run against the real `tom_d4rt_dcli` corpus rather than a
stub, because a gate observed through a stub is a gate nobody tested.

The agents-gate tests are the dcli-gate tests' shape for the second flag,
deliberately — so the two gates are demonstrably one mechanism rather than two
that resemble each other.
