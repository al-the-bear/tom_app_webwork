/// The AI provider **port** and its request/capability value types
/// (spec_ai_integration §2). This layer is pure Dart and lives in
/// `tom_webwork_core`: it must never pull Flutter, `package:kdbx`, or any
/// network client. The one wave-1 concrete provider (Anthropic, reached
/// indirectly through a CLI-server transport) implements [WebworkAiProvider] in
/// a separate package (`tom_webwork_ai`); the editor UI depends only on this
/// port.
library;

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
}

/// What a concrete provider can do (spec_ai_integration §2.2). The UI reads
/// this to hide features a provider cannot serve — e.g. semantic search is
/// disabled when [canEmbed] is false — instead of surfacing runtime errors
/// (§8, graceful degradation).
class WebworkAiCapabilities {
  /// Whether [WebworkAiProvider.complete] is supported.
  final bool canComplete;

  /// Whether [WebworkAiProvider.embed] is supported.
  final bool canEmbed;

  /// Whether the provider can drive the D35 document tools — i.e. whether the
  /// far end supports tool use at all. The agent surface (D35) reads this
  /// before offering an agent run; a completion-only provider reports false
  /// and the agent affordances stay hidden exactly as in §8.
  final bool canUseTools;

  /// Soft budget (in approximate tokens) for the assembled request context.
  /// The context assembler truncates to this, dropping outer-scope material
  /// first (spec_ai_integration §3).
  final int maxContextTokens;

  const WebworkAiCapabilities({
    required this.canComplete,
    required this.canEmbed,
    required this.canUseTools,
    required this.maxContextTokens,
  });

  /// A provider that can do nothing — the effective capabilities of an
  /// unavailable provider.
  static const none = WebworkAiCapabilities(
    canComplete: false,
    canEmbed: false,
    canUseTools: false,
    maxContextTokens: 0,
  );
}

/// A single, self-contained request to a provider (spec_ai_integration §2.1).
///
/// The [context] is the already-assembled, **password-free** document context
/// (produced by [WebworkAiContextAssembler]); the provider sends [prompt] and
/// [context] verbatim and never re-reads the document. Keeping assembly out of
/// the provider is what makes the privacy guarantee structural: a provider has
/// no access to raw sections, only to text a password-excluding assembler
/// produced.
class WebworkAiRequest {
  /// The integration point that raised this request.
  final WebworkAiTask task;

  /// The user- or feature-supplied instruction.
  final String prompt;

  /// Assembled, password-free document context, or empty when the feature
  /// sends no context (e.g. a free-form generation).
  final String context;

  /// Free-form provider parameters (temperature, model hint, …). Must never
  /// carry section content.
  final Map<String, Object?> parameters;

  const WebworkAiRequest({
    required this.task,
    required this.prompt,
    this.context = '',
    this.parameters = const {},
  });
}

/// The provider port (spec_ai_integration §2.1). One narrow contract every
/// backend satisfies; the assembler, editor actions, and semantic search
/// depend on this, never on a concrete client.
abstract class WebworkAiProvider {
  /// The single gate for every AI feature (spec_ai_integration §8). When
  /// false the UI hides/disables AI affordances rather than erroring, and
  /// semantic search degrades to lexical search.
  bool get isAvailable;

  /// What this provider can do; consumers read it before offering a feature.
  WebworkAiCapabilities get capabilities;

  /// Streams the completion for [request] token-by-token so the editor can
  /// render progressively. Implementations that lack completion support
  /// (`capabilities.canComplete == false`) throw [UnsupportedError].
  Stream<String> complete(WebworkAiRequest request);

  /// Returns an embedding vector for [text], used by semantic search.
  /// Implementations that lack embedding support (`capabilities.canEmbed ==
  /// false`) throw [UnsupportedError].
  Future<List<double>> embed(String text);
}

/// A provider that is never available (spec_ai_integration §8). The default
/// wiring when no backend is configured or the user has opted out globally;
/// every feature gate reads false, so the UI stays clean.
class UnavailableWebworkAiProvider implements WebworkAiProvider {
  const UnavailableWebworkAiProvider();

  @override
  bool get isAvailable => false;

  @override
  WebworkAiCapabilities get capabilities => WebworkAiCapabilities.none;

  @override
  Stream<String> complete(WebworkAiRequest request) =>
      throw UnsupportedError('No AI provider is configured.');

  @override
  Future<List<double>> embed(String text) =>
      throw UnsupportedError('No AI provider is configured.');
}
