# tom_webwork_ai

Webwork's **AI adapter** (D13): **one** provider over **one** transport seam
with **two** implementations (§2.3). The `WebworkAiProvider` port, the request
and task types, and the context assembler all live in `tom_webwork_core` —
this package is only the Anthropic implementation of that port.

- **`AnthropicWebworkAiProvider`** — the single D13 §2 provider. It hands the
  transport's delta stream through untouched, and on a transport-level failure
  closes the availability gate once rather than failing again on the next
  attempt.
- **`WebworkAiTransport` + `HostedCliServerAiTransport` /
  `StandaloneNodeAiTransport`** — Anthropic is reached *indirectly*, either
  through a running VS Code CLI server (port scan plus a
  `workspace.getInfoVce` identity handshake) or through a Node child process
  speaking the same wire.
- **`WebworkAiTransportSelector`** — owns the §8 availability gate. It probes
  the candidates in preference order; `initialize()` **never throws**, because
  "nothing reachable" is the ordinary offline case and must leave the app fully
  usable with every AI affordance gated off. `isAvailable` is a field read, and
  `notices` emits once per unavailability episode rather than per query. Each
  transport also reports an **`unavailableReason`**, phrased as a sentence
  naming the remedy: no CLI server listening on the scanned port range (and
  which extension command starts one), the server script missing from where the
  build put it, or no Node runtime resolvable (and what to install). The three
  have three different fixes, so collapsing them into one "not reachable" string
  told the user nothing they could act on; the composition root maps the
  per-transport reasons down to the one sentence it shows.

The package deliberately holds **no HTTP client and no credential store**. The
far end owns the Anthropic key in both paths: Webwork either never sees it
(hosted) or hands it straight into a child process's environment and forgets it
(standalone). Capabilities are static per transport and `canEmbed` is false, so
D13 §6 search stays lexical in wave 1.

## Entry point

`package:tom_webwork_ai/tom_webwork_ai.dart` — the only one. It is plain Dart
(no Flutter).

## Example

```dart
import 'dart:io';

import 'package:tom_webwork_ai/tom_webwork_ai.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

const sectionId = '11111111-1111-4111-8111-111111111111';

Future<void> main() async {
  final document = WebworkDocument(rootId: sectionId)
    ..add(WebworkSection(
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
    ));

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
      apiKey: Platform.environment['ANTHROPIC_API_KEY'],
    ), // our own Node process
  ]);
  await selector.initialize(); // never throws
  final provider = AnthropicWebworkAiProvider(selector: selector);

  if (!provider.isAvailable) {
    // The ordinary offline case: the app stays fully usable, gated off.
    print('AI unavailable');
    return;
  }

  await for (final delta in provider.complete(WebworkAiRequest(
    task: WebworkAiTask.summarize,
    prompt: 'Summarize this section.',
    context: context.text,
  ))) {
    stdout.write(delta);
  }
}
```

License: GPL-3.0-or-later (all `tom_webwork_*` packages adopt the
`kdbx` / `appflowy_editor` license as the product license).

Quest context: `_ai/quests/webwork/` (D13 §2, §6, §8).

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
