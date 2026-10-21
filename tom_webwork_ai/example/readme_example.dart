/// The compiled form of the `## Example` section in `../README.md`.
///
/// Every `dart` fence in that section appears here verbatim, and
/// `tom_webwork_core`'s `wonecodeprpb4_package_readme_test.dart` fails if it
/// stops doing so — a snippet that is only displayed has not been shown to
/// compile.
///
/// It is safe to run with no AI server anywhere: `initialize` never throws and
/// the §8 gate is then shut, so the example prints the context and stops.
library;

// ignore_for_file: avoid_print

import 'dart:io';

import 'package:tom_core_llm/io.dart';
import 'package:tom_core_agent_sdk/tom_core_agent_sdk.dart';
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
