# tom_webwork_ai

Webwork's **AI adapter** (D13): **one** provider over **one** transport seam
with **two** implementations (§2.3). The provider port — `LlmProvider`,
`LlmRequest` and the `LlmEvent` union — is `tom_core_llm`'s; the task, the
request builder and the context assembler live in `tom_webwork_core`. This
package is only the Anthropic implementation of that port.

- **`AnthropicWebworkAiProvider`** — the single D13 §2 provider. It hands the
  transport's delta stream through untouched, and on a transport-level failure
  closes the availability gate once rather than failing again on the next
  attempt. It sends the request's two channels as they are: the user channel
  is the instruction, and the system channel is the context `webworkAiRequest`
  built — the assembled text followed by core's `webworkAiElisionNote`
  whenever sections were left out, dropped for the budget or excluded because
  their document opted out of AI, so an incomplete context never reads as
  complete. The note names sections by id only. Every run it ends carries its
  `LlmCallReport`, kept by an `LlmRunAccount` from the run's own events.
- **The AI server: shipped as source, installed by the user** — a build
  carries `node/`'s three files (`webwork_ai_server.js`, `package.json`,
  `package-lock.json`) in `<app-executable-dir>/ai/` and **no `node_modules`**:
  Anthropic's Claude Agent SDK is proprietary and is not redistributed. When
  the user presses Install in the §8 notice, `WebworkAiServerInstaller` runs
  `npm ci --omit=dev` into `<app-data>/ai/` and `verifyWebworkAiPayloadFor`
  checks the result before anything calls it installed. `stageWebworkAiServer`
  and `verifyWebworkAiServerSource` are the build side, used by
  `tom_webwork_app`'s `tool/package_app.dart` (`--verify` is the release gate).
  See [Installing the AI server](#installing-the-ai-server).

- **`WebworkAiTransport` + `HostedCliServerAiTransport` /
  `StandaloneNodeAiTransport`** — Anthropic is reached *indirectly*, either
  through a running VS Code CLI server (port scan plus a
  `workspace.getInfoVce` identity handshake) or through a Node child process
  speaking the same wire. The standalone path enforces a **Node version
  floor** (currently 20) rather than mere resolvability: the Agent SDK spawns
  the Claude Code CLI as a *grandchild* that inherits the interpreter, so an
  older runtime that answers `--version` would probe as available and then fail
  with an unreadable child error instead of the remedy sentence. A version
  string the probe cannot parse passes, so a non-Node interpreter standing in
  for the server in tests is not rejected on a format it never promised.

  That floor is **declared twice and checked**, not read at runtime: npm needs
  it in `node/package.json`'s `engines.node`, and the probe needs it as a number
  on a path that still works when `WEBWORK_AI_SERVER_SCRIPT` points at a bare
  script with no manifest beside it — so a runtime read would need a constant to
  fall back on and would hide the duplication inside the fallback. A test parses
  the manifest and fails when the two disagree, refusing a range it cannot read
  exactly rather than approximating one. A second, **directional** check reads
  the Agent SDK's own `engines.node` from the tracked lockfile and requires this
  floor to be **at least** it: stricter is a safe deliberate position, looser
  readmits the grandchild failure the floor exists to prevent.

  The hosted path resolves with **one** `scanBridgePorts` pass and matches
  locally, rather than calling the upstream first-match helper when a workspace
  is pinned and scanning when it is not. That helper returns the first match and
  stops, and a caller cannot report what the callee declined to look for — so a
  pin matching two VS Code windows used to be resolved silently. It is now named
  through `selectionNotice`. A pin selects a **workspace, not a window**, and
  two windows with the same workspace open are indistinguishable to it; every
  such server reaches the same Anthropic account, so the choice is made
  deterministically (lowest port) and *reported* rather than refused.

  `discoverHostedAiWorkspaces` exposes that same scan as a list of
  `WebworkAiWorkspaceCandidate`s. It lives here rather than in a composition
  root so the root needs no dependency of its own on
  `tom_vscode_scripting_api`, and it is what lets the D3 §1.2 `ai` group's
  workspace pin be **offered rather than typed** — a window's identity is the
  basename of its open `.code-workspace` without the extension, which is
  routinely not the folder name a user would guess.

  It also distinguishes **its own SIGTERM from a child crash**. `close()` marks
  itself, so a connect still waiting for the ready line reports "the transport
  was closed while its server was starting" rather than "the server exited with
  code -15 before it was ready" — the same event, and two very different
  diagnoses, one of which sends the reader after a crash that never happened.
  That misattribution is what turned one slow start into two failures
  (`woneprpc25`).
- **`CliServerAiChannel`** — the wire both transports hold, rather than a base
  class they extend. Every Agent SDK message a run receives goes through an
  `SdkTrailTranslator`, which makes it the D13 §12.3 trail event it means:
  `system/init` (the model and the tools offered), thinking and text as they
  stream, each tool call with its arguments and the result that answers it, an
  announced retry with its attempt, delay and cause, and the result's usage and
  end. Text and thinking arrive twice — as partial-message deltas and again in
  the turn's assembled message — and are emitted once, from the deltas, so the
  trail is live; a turn that never streamed is emitted from its assembled
  message. An assistant message the SDK writes to report a failure (an invalid
  key reads "Invalid API key · …") is not text. Anything else is
  `WebworkAiLiveness`; a message type §12.3 has no row for says so, and the
  provider logs it once per run as `ai.transport.unmapped`, by its type alone.
  The query asks for adaptive, summarized thinking, so the model decides how
  much a request needs and what reaches the trail is readable. The channel
  holds no stall bound. What it keeps is what only the wire can know: a
  credential rejection — announced as a `system/api_retry` carrying a 401, or
  stated at once as an `authentication_failed` assistant message — is a
  `remote` failure at once, with the query cancelled. The query sets
  `includePartialMessages`, because without it a thinking model is silent until
  its answer is complete and the provider's gap bound would be a cap on model
  latency wearing a liveness bound's name. A recording of a real run through
  each transport is kept under `test/fixtures/sdk_messages/`, replayed by the
  offline suite and re-recorded by the live one
  (`WEBWORK_AI_RECORD=1 test/wonetesta16_full_event_stream_live_test.dart`).
- **The run and its bound** (`boundedAiRun`, D13 §2.3, §12.3) — applied by
  `AnthropicWebworkAiProvider.run` over whatever stream a transport returns,
  so a transport cannot escape it by not holding the channel. The run opens
  with the request's prelude (what it is, and its instruction with a summary
  of its context — never the context text), carries every trail event the
  transport delivers, and ends in exactly one `runEnded`; a failure is a
  `LlmRunError` in the trail rather than a stream error, and
  `complete` — the answer text — is derived from the run. A run that hears
  nothing at all — no event, no liveness — for `defaultAiStallTimeout` ends as
  a stall, an error and a `timeout`, and its transport stream is cancelled,
  which aborts the remote query. The bound is a *gap*, not a total
  budget — every event resets it, so a long completion is never cut off while
  a dead one is — and it exists because the far end can accept a query and then
  say nothing for longer than a caller should wait: with an invalid credential
  Agent SDK 0.1.77 emitted `system/init` and then stayed silent for about
  three minutes while it retried the 401 invisibly. A stall is **not**
  `unreachable` and does not close the §8 gate — the server is up and
  answering. The bound sits at ten times the largest silence a long thinking
  completion was measured to contain, and that figure is re-measured on demand
  over both transports by `test/woneprpd165_stall_gap_measure_live_test.dart`,
  behind its own gate (`WEBWORK_AI_LIVE_MEASURE=1`, ~170k input tokens per
  transport). `test/woneqrc9_stall_bound_test.dart` proves the bound over a
  fake transport that holds no channel at all.
- **`WebworkAiTransportSelector`** — owns the §8 availability gate. It probes
  the candidates in preference order; `initialize()` **never throws**, because
  "nothing reachable" is the ordinary offline case and must leave the app fully
  usable with every AI affordance gated off. `isAvailable` is a field read, and
  `notices` emits once per unavailability episode rather than per query. Each
  transport also reports an **`unavailableReason`**, phrased as a sentence
  naming the remedy: no CLI server listening on the scanned port range (and
  which extension command starts one), the server script missing from where the
  build put it, or no Node runtime at or above the floor (and what to install).
  The three have three different fixes, so collapsing them into one "not
  reachable" string told the user nothing they could act on; the composition
  root maps the per-transport reasons down to the one sentence it shows.

  The selector **retains** that sentence as its own `unavailableReason`, and the
  distinction from `notices` is lifetime rather than content: a notice
  interrupts, so it is rate-limited to one per episode and consumed on display;
  a reason only answers when asked, so it stays current for as long as the
  affordance is greyed out — including across repeated failures inside one
  episode, where the notice is deliberately silent. A build that configured no
  transports says **not configured**, which is a different fact from "nothing
  answered" and the only one of the two that does not accuse a backend nobody
  asked for. A transport that was *reached* can also have something to say:
  `selectionNotice` carries it on the same stream, which is why the type is
  `WebworkAiNotice` rather than an unavailability-only one.

  There is exactly **one** branch on `LlmErrorKind` in the whole
  product — the §8 gate — so a host that is present and cannot serve (an
  under-floor Node, an unstarted CLI server) stays `unreachable` and the
  distinction a user needs lives in the message. Two transports, three causes,
  one kind.

  Because the message is what the user gets, **every** place this package
  raises `unreachable` is held to saying what to fix: a test walks `lib/`,
  finds each site, and requires it to be classified — a remedy site whose
  message names the fix, or an exemption with its reason — and asserts the
  count, so a new site with a bare message fails
  (`test/woneprpd103_unreachable_messages_test.dart`). The one exemption with a
  user-visible cause is a standalone server that dies before it is ready: only
  the child knows why, so its last stderr lines go into the message, whether or
  not a stderr sink is bound. The exit code and those lines arrive on different
  pipes and the exit can come first, so the report waits for stderr to close —
  bounded by `StandaloneNodeAiTransport.stderrDrainBound` (2 s), because a
  grandchild that inherited the pipe can hold it open after the child is gone.
  Composed without the wait, the report said "wrote nothing to stderr" once in
  twenty suite runs.

  `LlmTransportException` and its kind are **declared in
  `tom_webwork_core`**, beside the provider port, not here. They are the one
  failure type a provider's stream carries, and the shell has to recognise
  them: a §5 surface shows a stated failure's `message` and nothing else, and
  the shell may not name this package (S26). A type it could not name would
  only reach the user through `toString()`, which is a log line.

The package deliberately holds **no HTTP client and no credential store**. The
far end owns the Anthropic key in both paths: Webwork either never sees it
(hosted) or hands it straight into a child process's environment and forgets it
(standalone). Capabilities are static per transport and `canEmbed` is false, so
D13 §6 search stays lexical in wave 1.

## Installing the AI server

Webwork's standalone AI transport runs a small Node.js server,
`webwork_ai_server.js`, which is Webwork's own code under GPL-3.0-or-later.
That server runs on **Anthropic's Claude Agent SDK**
(`@anthropic-ai/claude-agent-sdk`), and the SDK is **proprietary software**:
© Anthropic PBC, all rights reserved, usable under Anthropic's terms
(<https://code.claude.com/docs/en/legal-and-compliance>). It is not open
source, so Webwork does **not ship it** — redistributing it inside a GPL
application is not ours to do. Instead the desktop app carries only the
server's source and its lockfile, and **you install the SDK yourself**, from
the app, when you decide to use AI.

**What Install does.** When AI is unavailable because the server is not
installed, the AI notice and the status-line indicator offer **Install…**.
The dialog says what will be downloaded; nothing is downloaded until you press
Install. Then Webwork:

1. checks that Node.js **20 or newer** is available — the same search and
   the same check the AI gate uses (below), so without one Install is not
   offered and the notice says where it looked;
2. reads the shipped `package-lock.json` and checks that the locked SDK
   version ships a Claude Code CLI for your Node's platform (`darwin-arm64`,
   `win32-x64`, …) — on Windows on ARM with an SDK that has no `win32-arm64`
   build, it refuses and tells you to use the x64 Node.js instead;
3. runs `npm ci --omit=dev` with that Node's own npm, into a staging folder
   beside `<app-data>/ai/`, downloading the SDK, its native Claude Code CLI for
   your platform (~220 MB) and their dependencies from the npm registry;
4. checks the installed tree (the SDK's entry point and peers, the CLI binary
   and its executable bit) and only then moves it to `<app-data>/ai/`, where
   the standalone transport runs it. A failed install leaves the previous state
   untouched and shows npm's last lines.

`<app-data>` is the app's platform support folder (on macOS
`~/Library/Application Support/<bundle id>/`). The install is ~280 MB in
total. When an app update moves the locked SDK version, AI reports the install
as outdated and Install updates it.

**Under whose terms.** By installing, you obtain the Agent SDK and the Claude
Code CLI from Anthropic under Anthropic's terms, not under Webwork's licence.
The SDK's open-source dependencies (`@anthropic-ai/sdk`,
`@modelcontextprotocol/sdk`, `zod`, …) keep their own MIT/ISC/BSD licences.
See `THIRD_PARTY.md` § "The AI server payload".

**Removing it.** Delete `<app-data>/ai/`. AI then reports "not installed"
again; nothing else depends on it.

**Which Node.js.** The app never spawns the bare name `node`: a macOS app
started from Finder gets `/usr/bin:/bin:/usr/sbin:/sbin` as its `PATH`, on
which `node` is nowhere, however many Nodes the machine has. Instead the
standalone transport runs a search (`llmDiscoverNode` in
`tom_webwork_core`, behind `tom_webwork_io.dart`): every `PATH` entry, then
`~/.nvm/versions/node/*/bin/node` newest first, then `/opt/homebrew/bin/node`
and `/usr/local/bin/node` (on Windows `node.exe` on `PATH` and
`C:\Program Files\nodejs\node.exe`). Each candidate that exists is asked its
version and the first at or above 20 wins — by version, not by position, so
a v16 in `/usr/local/bin` ahead of everything is passed over for nvm's v22.
The search is made once, on the transport's first probe, and the probe, the
connect and Install all run the one executable it chose; a search that found
nothing runs again on Retry. What it looked at and found is written to the
diagnostics log as `ai.node.resolved`, and when nothing qualifies the AI
notice says so in those terms — "`/usr/local/bin/node` is v16.17.0, below
20; nothing under ~/.nvm/versions/node" — rather than "no Node.js runtime".

To use a particular Node, set **Settings › AI › Node.js for the AI server**
(`ai.nodePath`, D13 §9): type the path or choose the executable with the
file dialog, and press **Discover** to see what the search finds without it.
A set path *replaces* the search — the transport runs that executable and
nothing else, so a path to an old Node is reported as too old rather than
quietly passed over.

**From a terminal** (what the `:package` stage of `tom_webwork_build` does):

```bash
dart run tom_webwork_ai:install_ai_server --app-data <dir> [--node <node>]
```

Without `--node` the installer runs the same search the app runs and prints
what it found; with it, the given executable is used as `ai.nodePath` would
be.

**Developers** can skip all of this: `npm ci --omit=dev` in
`tom_webwork_ai/node` and `WEBWORK_AI_SERVER_SCRIPT` pointing at
`node/webwork_ai_server.js` run the server from the checkout.

## Two things a live run and a shutdown can rely on

**A satisfied live gate is not a credentialed backend.**
`package:tom_webwork_ai/live_probe.dart` (`probeWebworkAiModel`) runs one tiny
completion with a 30 s bound before a live AI suite spends minutes on real
ones: a model answering runs the suite, a transport that connects with no model
behind it **skips** it with a sentence naming the credential, and an
unreachable transport **fails**. Measured: +2.3–2.6 s on a credentialed run;
an unusable key skips after the bound instead of failing after the 120 s stall.
A separate entry point because only the live suites use it.

**Closing a channel waits at most two seconds** (`CliServerAiChannel.closeBound`).
`Socket.close()` completes through a continuation queued in the zone the socket
was last written in; a zone that never runs again — `testWidgets`' fake-async
zone after the test body, or in effect a far end that stops reading — would
hold the close for ever, and the standalone transport kills its child only
after the channel closes. Past the bound the socket finishes on its own.

## Sessions (D13 §12.4)

`AnthropicWebworkAiProvider` runs every request in a session, and every
session in an isolate of its own, through a `WebworkAiSessionManager` the
composition root builds once and disposes when it unmounts — before the
transport selector. The isolate holds the transport's connection, the request
loop and the liveness bound, and is kept between runs; two sessions run at the
same time, and a death, a hang or a cancel in one leaves the other running.

- **What crosses.** A transport cannot be sent to an isolate, so each answers
  `sessionCopy`: a function over primitives that builds a copy of it there.
  The hosted copy reuses the port the selector found. The standalone copy
  starts its own Node child, because the server accepts one client. Having
  chosen, the selector closes the connection it verified with.
- **One run per session.** A second run in a busy session throws
  `LlmSessionBusyException` at once. The session is free again when its
  run's `runEnded` arrives.
- **Cancel.** The caller's stream ends with `runEnded(cancelled)` at once. A
  session that has not acknowledged within `cancelGrace` (2 s) is killed, and
  the next run spawns a new one.
- **Tool calls run here.** A D35 call made in a session comes back to the
  main isolate and is executed through the request's binding, against the
  document the main isolate owns.
- **Logs.** `ai.run.started`, `ai.run.ended` and `ai.session.failed`, none
  carrying text.

`WebworkAiSessionHosting.inProcess` runs the same worker in the main isolate.
It exists for test stand-ins whose state a copy cannot carry.

**Replaying a recorded run.** `test/fixtures/sdk_messages/` holds real Agent
SDK runs recorded through each transport. `tool/write_trail_replay.dart
<recording> <out>` translates one with the transports' own translator into the
trail events a run produces and writes them as JSON — what a UI test's
stand-in transport replays (`tom_webwork_app/test/fixtures/trail_runs/`).

## Document tools (D35 §7.3)

Both transports report `canUseTools: true` and carry tool calls the same way,
over the connection the query already uses. When a `LlmRequest` carries a
`toolBinding`, `AnthropicWebworkAiProvider` hands the transport a
`WebworkAiToolSet` — the registry's declarations and a function that answers a
call with text — and `CliServerAiChannel` declares those tools on an in-process
MCP server (`McpSdkServerConfig` named `webwork`, so the model sees
`mcp__webwork__<tool>`). The server crosses the wire as a descriptor and the far
end rebuilds it: the VS Code extension's `AgentSdkBridge` on the hosted path,
`node/webwork_ai_server.js` on the standalone one. Each call comes back as the
server→client request `agentSdk.toolCall {streamId, server, tool, args}`, is
dispatched through `WebworkAgentToolBinding.dispatch` — the registry's gates,
the password-excluding proxy, the §6 audit and the §7.4 step record — and is
answered with `{content: [{type: text, text}], isError}`. A refusal is an
answer with `isError: true`; a tool name the request did not declare has no
handler and is answered with a JSON-RPC error. No socket, port or pipe is added
(D35 §7.2).

Such a query has the SDK's own tools off (`tools: []`), `allowedTools` exactly
the declared document tools, `strictMcpConfig: true` so no MCP server from the
far end's settings is reachable, and `maxTurns: agentRunMaxTurns` (24) instead
of a plain completion's 1. A request without a binding is a plain completion
exactly as before: no tools, no MCP server, one turn.

A provider whose transport reports `canUseTools: false` and is handed a
`toolBinding` anyway refuses it **before anything is sent**, because the prompt
without its tools would run an agent that cannot act while appearing to.

**The `agentTools` master switch (D35 §10)** is held here, below the shell:
`AnthropicWebworkAiProvider.agentToolsEnabled` is read on every request, and
while it answers false the provider reports `canUseTools: false` and refuses a
binding exactly as above — so neither transport is handed a tool declaration.
The desktop root wires it to the shell's `agentTools.enabled`; a provider built
without it is on.

## Entry point

`package:tom_webwork_ai/tom_webwork_ai.dart` — the only one. It is plain Dart
(no Flutter).

## Example

```dart
import 'dart:io';

import 'package:tom_core_llm/io.dart';
import 'package:tom_webwork_ai/tom_webwork_ai.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

const sectionId = '11111111-1111-4111-8111-111111111111';

Future<void> main() async {
  final document = WebworkDocument(rootId: sectionId)
    ..createSection(
      id: sectionId,
      headline: 'Release notes',
      type: WebworkSectionType.text,
      content: {
        'format': 'appflowy-doc/1',
        'blocks': [
          {
            'type': 'paragraph',
            'data': {
              'delta': [
                {'insert': 'The formula engine now recalculates transitively.'},
              ],
            },
          },
        ],
      },
    );

  // The context is assembled from the document regardless of availability:
  // §4 assembly is a pure, local walk that never reaches the network.
  final context = WebworkAiContextAssembler().assemble(document, sectionId);
  print(context.text);
  // # Release notes
  //
  // The formula engine now recalculates transitively.

  final selector = WebworkAiTransportSelector([
    HostedCliServerAiTransport(), // a running VS Code
    StandaloneNodeAiTransport(
      node: llmNodeResolverFor(), // PATH, nvm, Homebrew, /usr/local
      apiKey: Platform.environment['ANTHROPIC_API_KEY'],
    ), // our own Node process
  ]);
  await selector.initialize(); // never throws
  // Every run is served from a session in its own isolate (D13 §12.4).
  final sessions = WebworkAiSessionManager();
  final provider = AnthropicWebworkAiProvider(
    selector: selector,
    sessions: sessions,
  );

  if (provider.isAvailable) {
    await for (final delta in llmAnswerText(
      provider.run(
        webworkAiRequest(
          task: WebworkAiTask.summarize,
          instruction: 'Summarize this section.',
          context: context.text,
        ),
      ),
    )) {
      stdout.write(delta);
    }
  } else {
    // The ordinary offline case: the app stays fully usable, gated off.
    print('AI unavailable');
  }
  await sessions.dispose();
  await selector.dispose();
}
```

The compiled form of this section is
[`example/readme_example.dart`](example/readme_example.dart): every fence above
appears there verbatim, so a snippet that drifts from the API fails a test
rather than a reader.

License: GPL-3.0-or-later (all `tom_webwork_*` packages adopt the
`kdbx` / `appflowy_editor` license as the product license).

Quest context: `_ai/quests/webwork/` (D13 §2, §6, §8).

Run this package's suite with `dart test`, not `flutter test`: the
standalone-transport tests stand an interpreter in for the server through
`Platform.resolvedExecutable`, which under `flutter test` is `flutter_tester`
and cannot be run that way.

Status: 0.1.0 — green under `dart test`, which needs no network, no credential
and no editor.

The live Anthropic round-trips are skipped by default and gated separately,
because each needs something different present:

- `WEBWORK_AI_LIVE_HOSTED=1`, with VS Code running **and its CLI server
  started** — the server does not come up with the editor; start it with the
  "Start CLI Server" command (`tomAi.cliServer.start`), whose autostart is off
  by default.
- `WEBWORK_AI_LIVE=1`, with the Node server installed (`cd node && npm
  install`). No `ANTHROPIC_API_KEY` is required: with none set the Agent SDK
  authenticates from the ambient Claude Code login and reports
  `apiKeySource: "none"`. Export one only to use a different credential.

**A key handed to the standalone transport is the only credential its server
can use.** `apiKey` given, the child starts without any of the app's
`ANTHROPIC_*` or `CLAUDE*` variables and with `CLAUDE_CONFIG_DIR` pointing at
an empty directory of its own — made per child under the
constructor's `credentialIsolationRoot` (`<data>/ai/isolated-config/` for a
transport built with `forApp`) and removed when the transport closes. The Claude Code CLI keeps its login under its configuration
directory, so a machine's login cannot answer in place of the key: an invalid
key is reported as "no model" rather than silently replaced. With no key the
child inherits the app's environment, and the ambient login answers.

## Deadlines in tests that spawn a child

A test that starts a server child is bounded twice: by the transport's
`startupTimeout` and by the harness. Those two were **both 30s** — `dart test`'s
default — and equality is not a tie, because the harness timer starts earlier: it
covers `setUp`, the fixture server's own bind, and the two `node --version`
spawns `probe()` and `connect()` each perform before the server is spawned at
all. So the harness bound was reached first, always, and the transport's bound
could essentially never fire.

When the harness fires it abandons the body **mid-`connect()`**, leaving a live
child for `tearDown` to SIGTERM — which the in-flight connect then reported as
the child dying on its own. One slow start produced a timeout, a second failure
naming a phantom crash, and a third in the next file whose privacy guard
refused to claim a pass it had not earned.

The rule is `harness >= 2 × startup`, and it is **checked rather than
remembered**, for every `tom_webwork_*` package: the package audit's
TEST-DEADLINE seam (`tom_webwork_core/tool/package_seams.dart`) discovers the
test files that spawn — directly, or by naming a declaration from a file that
does, because the privacy suite spawns only through the transport it builds —
and requires each to declare a library-level `@Timeout` that clears its own
startup bound. `package:test` parses that annotation itself and accepts only a
literal, so the number cannot *be* the shared constant; it is checked against
it instead.

This is deliberately not "raise the timeout until it passes". `spawnStartupTimeout`
is unchanged at 30s, so the load at which a start is judged too slow is exactly
where it was. What changed is that exceeding it is reported once, truthfully, by
the layer that knows why.
