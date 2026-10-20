/// Webwork's side of an AI request: the one builder an integration point uses,
/// and the assembler whose output it carries.
library;

import 'package:test/test.dart';
import 'package:tom_core_llm/tom_core_llm.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

void main() {
  test('WONECMPS14-R1: the request carries the task as its purpose, the '
      'instruction as the user channel and the context as the system '
      'channel', () {
    final request = webworkAiRequest(
      task: WebworkAiTask.summarize,
      instruction: 'Summarize the chapter.',
      context: '# Chapter\n\nBody.',
      model: 'opus',
      sessionId: 'notes',
      drawsOnEncryptedDocument: true,
    );
    expect(request.purpose, 'summarize');
    expect(request.prompt.user, 'Summarize the chapter.');
    expect(request.prompt.system, '# Chapter\n\nBody.');
    expect(request.options.model, 'opus');
    expect(request.options.sessionId, 'notes');
    expect(request.keepTrailInMemory, isTrue);
    expect(request.context.length, '# Chapter\n\nBody.'.length);
  });

  test('WONECMPS14-R2: what the context leaves out is said after it, and '
      'summarised by count for the trail', () {
    final request = webworkAiRequest(
      task: WebworkAiTask.generate,
      instruction: 'Go on.',
      context: 'Body.',
      contextMetadata: const WebworkAiContextMetadata(
        approxTokens: 2,
        truncated: true,
        includedSectionIds: ['c1'],
        elidedSectionIds: ['c2', 'c3'],
        excludedSectionIds: ['c4'],
      ),
    );
    expect(request.prompt.system, startsWith('Body.\n\n'));
    expect(request.prompt.system, contains('c4'));
    expect(request.context.includedIds, ['c1']);
    expect(request.context.elidedCount, 2);
    expect(request.context.excludedCount, 1);
    expect(request.context.length, 'Body.'.length);
  });

  test('WONECMPS14-R3: the agent task runs in the chat session', () {
    expect(llmSessionFor(WebworkAiTask.agent.name), llmChatSession);
    expect(llmSessionFor(WebworkAiTask.summarize.name), llmDefaultSession);
  });

  test('WONECMPS14-R4: the assembler names the sections the context carries '
      '[1012]', () {
    const idRoot = '00000000-0000-4000-8000-0000000a1610';
    const idChild = '00000000-0000-4000-8000-0000000a1611';
    final document = WebworkDocument.of(rootId: idRoot, sections: [
      WebworkSection(
        id: idRoot,
        headline: 'Root',
        type: WebworkSectionType.container,
        children: const [WebworkChild(ref: WebworkRef(sectionId: idChild))],
      ),
      WebworkSection(
        id: idChild,
        headline: 'Child',
        type: WebworkSectionType.text,
        content: {'format': webworkDocFormat, 'blocks': <Object?>[]},
      ),
    ]);
    final assembled =
        const WebworkAiContextAssembler().assemble(document, idRoot);
    expect(assembled.metadata.includedSectionIds, [idRoot, idChild]);
  });
}
