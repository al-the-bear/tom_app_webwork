/// What Webwork asks a model for, and the one place such a request is built.
///
/// The provider port is `tom_core_llm`'s: a provider implements `LlmProvider`
/// and answers an `LlmRequest` with a stream of `LlmEvent`s (spec_ai_integration
/// §2). Webwork adds what a request is *for* — the [WebworkAiTask] — and
/// [webworkAiRequest] builds the request from what an integration point holds:
/// the instruction, the context the §3 assembler produced and what it left
/// out, and the tools an agent run may call. The task travels as the
/// request's purpose, so a provider and the session registry route on it
/// without naming Webwork.
///
/// The context is already assembled and **password-free**; a provider sends
/// it verbatim and never re-reads the document. Keeping assembly out of the
/// provider is what makes the privacy guarantee structural: a provider has no
/// access to raw sections, only to text a password-excluding assembler
/// produced.
library;

import 'package:tom_core_llm/tom_core_llm.dart';

import 'context_assembler.dart';

/// The kind of assistance requested, driving prompt framing and which
/// integration point invoked the provider (spec_ai_integration §5).
enum WebworkAiTask {
  /// Generate or expand section body content.
  generate,

  /// Help complete a todo item ("execute" a task).
  todoExecution,

  /// Propose categories for a section.
  categorize,

  /// Rank sections by semantic similarity to a query.
  semanticSearch,

  /// Summarize a section or subtree.
  summarize,

  /// D35: an agent run — the model acts on the document through the tool
  /// binding the request carries.
  agent,
}

/// The request for [task] with [instruction], sent with the assembled
/// [context].
///
/// The context goes to the model's system channel, followed by §3's note on
/// what it leaves out ([webworkAiElisionNote]), so a context that is
/// incomplete never reads as complete; the instruction is the user channel.
/// [contextMetadata] is summarised on the request for the trail, which records
/// which sections a run drew on and never their text. [model] overrides the
/// provider's default; [sessionId] picks the session the run belongs to,
/// which otherwise follows from the task. A request that draws on an
/// encrypted document keeps its trail in memory.
LlmRequest webworkAiRequest({
  required WebworkAiTask task,
  required String instruction,
  String context = '',
  WebworkAiContextMetadata contextMetadata = WebworkAiContextMetadata.none,
  String? model,
  LlmToolBinding? toolBinding,
  bool drawsOnEncryptedDocument = false,
  String? sessionId,
}) {
  final note = webworkAiElisionNote(contextMetadata);
  final system = note == null
      ? context
      : context.isEmpty
          ? note
          : '$context\n\n$note';
  return LlmRequest(
    prompt: WirePrompt(
      system: system,
      user: instruction,
      anchorHash: '',
      roleId: task.name,
    ),
    options: LlmOptions(model: model, sessionId: sessionId),
    context: LlmContextSummary(
      includedIds: contextMetadata.includedSectionIds,
      elidedCount: contextMetadata.elidedSectionIds.length,
      excludedCount: contextMetadata.excludedSectionIds.length,
      length: context.length,
    ),
    toolBinding: toolBinding,
    keepTrailInMemory: drawsOnEncryptedDocument,
  );
}
