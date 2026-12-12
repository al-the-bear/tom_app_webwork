# tom_webwork_ai

Webwork's **AI wiring** (D13). The provider port — `LlmProvider`,
`LlmRequest` and the `LlmEvent` union — is `tom_llm`'s; the transports,
the sessions, the availability gate and the AI server with its install are
`tom_core_agentic`'s `agent_sdk.dart`; the task, the request builder and the context
assembler are `tom_webwork_core`'s. This package states the three things about
that stack that are Webwork's own, and holds the suites that prove Webwork's
guarantees over the real transports.

- **`webworkAiProvider`** — the one provider every Webwork request goes
  through: an `AgentSdkSessionProvider` whose agent tools are declared on the
  in-process MCP server `webwork` (`webworkAiToolServerName`), so the model
  sees each D35 tool as `mcp__webwork__<tool>`, and whose tool use is reported
  only while the D35 §10 `agentTools` switch, read live, says so.
- **`webworkStandaloneAiTransport`** — the standalone transport a desktop root
  runs: the server installed under the app's data folder, on the Node the
  search or `ai.nodePath` names, with `webworkAiScrubbedVariables` — the
  GitHub session token a root may have been launched with — kept out of the
  server child's environment, because that child runs tools.
- **`webworkDiscoverHostedAiWorkspaces`** — the VS Code windows whose CLI
  server answers right now, as the `WebworkAiWorkspaceCandidate`s the settings
  panel's workspace-pin picker offers.

- **`WebworkDesktopAi`** — a desktop root's D13 wiring as one object, which
  both desktop composition roots hold (`tom_webwork_app` and the Forge
  module): the selector over the root's transports, built unpinned and
  rebuilt by `repin` when `ai.hostedWorkspace` or `ai.nodePath` changes, the
  session isolates, the notices as sentences, the provider, the retry and the
  server install — every selector step queued behind the last and followed by
  `onChanged`, so the shell re-reads the §8 gate.
  `webworkDesktopAiTransports` is the production pair (the hosted VS Code CLI
  server, then the standalone Node child under the root's data directory) and
  `webworkDesktopNodeResolver` the Node search it runs, logged to D3 §7.

**The release packaging both desktop applications run** is here too, behind
its own plain-Dart entry point (`packaging.dart`, `webworkPackageDesktopApp`):
`flutter build`, then the AI server's three BSD-3 source files staged in
`<app-executable-dir>/ai/`, then the check that the build carries exactly that
source — no `node_modules`, nothing of the Agent SDK. Each desktop root's
`tool/package_app.dart` is one call into it, so the standalone application and
Webforge are gated by one procedure. It lives here because staging the server
means reaching `agent_sdk.dart`, which seam AGENT-SDK confines to this package
and the roots.

A composition root chooses the transports (`WebworkAiTransportsFor`) and hands
the shell only the provider. Seam **AGENT-SDK** (`tom_webwork_core/tool/package_seams.dart`)
holds that line: only this package and the composition roots declare or import
`tom_core_agentic`'s `agent_sdk.dart`.

## What the suites here prove

- **Privacy over the wire** (`woneprp8_privacy_conformance_test.dart`, D13
  §4): a password never reaches a provider, and nothing is sent the user did
  not ask to send — asserted on what crossed the wire, through both real
  transports (the hosted one against a fixture server in this isolate, the
  standalone one against a child that echoes the prompt it received).
- **The tool relay** (`woneqr27_tool_relay_test.dart`, D35 §7.3): a tool call
  made by the far end comes back over the query's own connection and is
  dispatched through `AgentToolBinding.dispatch` — the registry's gates,
  the password-excluding proxy, the §6 audit — on both transports.
- **The binding guard** (`woneprpd140_tool_binding_guard_test.dart`): a binding
  handed to a provider that reports no tool use is refused before anything is
  sent.
- **The `agentTools` switch** (`woneqr53_agent_tools_switch_test.dart`, D35
  §10): off, the provider reports no tool use and neither transport is handed
  a declaration.
- **The elision note** (`woneqr51_elision_note_test.dart`): a context that left
  sections out says so, by section id only.
- **Agent tools live** (`woneqr27_agent_tools_live_test.dart`): a real model
  calls a real D35 tool through each transport. Skipped unless
  `AGENT_SDK_LIVE=1` (standalone; the server installed, Node ≥ 20, and
  `ANTHROPIC_API_KEY` or the ambient Claude Code login) or
  `AGENT_SDK_LIVE_HOSTED=1` (a VS Code window with the Tom extension's CLI
  server started; `AGENT_SDK_LIVE_WORKSPACE` pins the window). Each half probes
  first with `package:tom_core_agentic/agent_sdk_live_probe.dart`: no model behind the
  transport skips, an unreachable transport fails.

Run the suite with `dart test`: the standalone-transport tests stand an
interpreter in for the server through `Platform.resolvedExecutable`, which
under `flutter test` is `flutter_tester` and cannot be run that way. Every test
file that spawns a child declares a library-level `@Timeout` that clears its
own startup bound (seam TEST-DEADLINE).

## The AI server installed on each desktop host

What `install_agent_sdk_server` (tom_core_agentic, over tom_tool_installer's
`AgentSdkServerInstaller`) chose on each host, from the manual CI's `:package`
stage (install-then-run into a fresh app-data folder, then the packaging
suites with `WEBWORK_REQUIRE_PAYLOAD=1`), Agent SDK 0.3.286:

| Host | Node | Platform package installed | Recorded |
| --- | --- | --- | --- |
| bigbeast (x64 Linux) | 22.24.0 | `linux-x64` (npm also fetched `linux-x64-musl`; the SDK picks by libc). The native CLI `claude` is executable (`-rwxrwxr-x`) | 2026-12-12, qim_fleet-1 |
| legiondary01 (x64 Windows) | 20.20.0 (`C:\Program Files\nodejs`) | `win32-x64` | 2026-12-12, qim_fleet-1 |

npm is the `npm-cli.js` beside the probed Node when there is one (both layouts:
`node_modules\npm` beside `node.exe`, `lib/node_modules/npm` above `bin/node`),
else `npm.cmd` (Windows) or `npm` on `PATH`; tom_tool_installer's
`agent_sdk_server_test.dart` holds all three, and on Windows the runner starts
a `.cmd` through the shell with its arguments, output and exit code.

## Entry point

`package:tom_webwork_ai/tom_webwork_ai.dart` — the AI wiring; and
`package:tom_webwork_ai/packaging.dart` — the release packaging a root's
`tool/package_app.dart` runs with `dart run`. Both are plain Dart (no
Flutter).

## Example

```dart
import 'dart:io';

import 'package:tom_llm/io.dart';
import 'package:tom_core_agentic/agent_sdk.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ai/tom_webwork_ai.dart';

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

  final selector = AgentSdkTransportSelector([
    HostedCliServerAiTransport(), // a running VS Code
    webworkStandaloneAiTransport(
      appDataDirectory: Directory.systemTemp.path, // where Install put it
      node: llmNodeResolverFor(), // PATH, nvm, Homebrew, /usr/local
    ), // our own Node process
  ]);
  await selector.initialize(); // never throws
  // Every run is served from a session in its own isolate (D13 §12.4).
  final sessions = AgentSdkSessionManager();
  final provider = webworkAiProvider(selector: selector, sessions: sessions);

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

License: BSD-3-Clause (see `LICENSE`).

Quest context: `_ai/quests/webwork/` (D13 §2, §4, §8; D35 §7.3, §10).

Status: 0.1.0 — green under `dart test`, which needs no network, no credential
and no editor.
