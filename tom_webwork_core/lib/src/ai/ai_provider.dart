/// The AI provider **port** and its request/capability value types
/// (spec_ai_integration §2). This layer is pure Dart and lives in
/// `tom_webwork_core`: it must never pull Flutter, `package:kdbx`, or any
/// network client. The one wave-1 concrete provider (Anthropic, reached
/// indirectly through a CLI-server transport) implements [WebworkAiProvider] in
/// a separate package (`tom_webwork_ai`); the editor UI depends only on this
/// port.
library;

import '../agents/agent_binding.dart';
import 'ai_error.dart';
import 'ai_sessions.dart';
import 'context_assembler.dart';
import 'trail_event.dart';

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
  ///
  /// **False when omitted** (§2.1: "an omission default of absent"). Tool use
  /// is a capability a provider has to claim; one that says nothing about it
  /// is a completion-only provider and never sees a tool declaration.
  final bool canUseTools;

  /// Soft budget (in approximate tokens) for the assembled request context.
  /// The context assembler truncates to this, dropping outer-scope material
  /// first (spec_ai_integration §3).
  final int maxContextTokens;

  const WebworkAiCapabilities({
    required this.canComplete,
    required this.canEmbed,
    this.canUseTools = false,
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

  /// How [context] was assembled — above all, what it leaves out (§3): the
  /// sections dropped to fit the budget and the sections excluded because
  /// their document opted out of AI. A provider tells the model about both
  /// ([webworkAiElisionNote]), so a context that is incomplete never reads as
  /// complete. [WebworkAiContextMetadata.none] for a request with no context.
  final WebworkAiContextMetadata contextMetadata;

  /// Free-form provider parameters (temperature, model hint, …). Must never
  /// carry section content.
  final Map<String, Object?> parameters;

  /// The D35 §7.3 tool binding — `{invocation, registry}` — for a request
  /// that may call document tools; null for every other request.
  ///
  /// Present only when the provider reports
  /// [WebworkAiCapabilities.canUseTools]: a provider that reports false never
  /// sees one. Per request, so an invocation's scope and consent end with it.
  final WebworkAgentToolBinding? toolBinding;

  /// Whether this request draws on an encrypted (`.webwork.kdbx`) document —
  /// its focus, its context or its tool scope (D13 §12.7 rule 2).
  ///
  /// Such a run's trail is kept in memory and written to no file unless the
  /// user turns persistence on for its session. The caller that assembled the
  /// request is the one that knows which documents it drew on, so it says so
  /// here; the flag travels into the trail on the run's `userPrompt`.
  final bool drawsOnEncryptedDocument;

  /// The session the run happens in (D13 §12.1, §12.8): a built-in one or one
  /// the user created. Null runs it in the built-in session of its [task]
  /// ([webworkAiSessionFor]).
  final String? sessionId;

  const WebworkAiRequest({
    required this.task,
    required this.prompt,
    this.context = '',
    this.contextMetadata = WebworkAiContextMetadata.none,
    this.parameters = const {},
    this.toolBinding,
    this.drawsOnEncryptedDocument = false,
    this.sessionId,
  });
}

/// The provider port (spec_ai_integration §2.1). One narrow contract every
/// backend satisfies; the assembler, editor actions, and semantic search
/// depend on this, never on a concrete client.
abstract class WebworkAiProvider {
  const WebworkAiProvider();

  /// The single gate for every AI feature (spec_ai_integration §8). When
  /// false the UI hides/disables AI affordances rather than erroring, and
  /// semantic search degrades to lexical search.
  bool get isAvailable;

  /// Why [isAvailable] is false, in one sentence, or null when it is true.
  ///
  /// **The gate is a boolean; the explanation is not.** §8 requires an
  /// unreachable backend to leave its affordances hidden or disabled rather
  /// than failing when pressed — which it does, and which on its own leaves the
  /// user with a control that is greyed out for no stated reason. The ordinary
  /// wave-1 case is the one worth naming: a VS Code CLI server does not start
  /// with the editor, so a developer whose editor is running and whose ports
  /// are all closed is told nothing by the gate alone.
  ///
  /// Credential-free and content-free, like every §4 rule-3 message, because
  /// this one is rendered in the UI rather than only logged.
  String? get unavailableReason => null;

  /// What this provider can do; consumers read it before offering a feature.
  WebworkAiCapabilities get capabilities;

  /// The trails of this provider's sessions (D13 §12.4), or null for a
  /// provider that runs no sessions.
  WebworkAiTrails? get trails => null;

  /// Runs [request] and streams what the run does (D13 §12.3): from
  /// [WebworkAiRunStarted] to [WebworkAiRunEnded] inclusive — the prompt, the
  /// far end's start, thinking, text, tool calls and their results, retries,
  /// usage, and how it ended. Implementations that lack completion support
  /// (`capabilities.canComplete == false`) throw [UnsupportedError].
  ///
  /// A run that fails once started says so **in the stream** — a
  /// [WebworkAiRunError] and then [WebworkAiRunEnded] — and the stream does
  /// not error: a trail records a failure as it records everything else.
  /// Cancelling the subscription cancels the run.
  Stream<WebworkAiTrailEvent> run(WebworkAiRequest request);

  /// The answer to [request], streamed as it arrives — [run] reduced to its
  /// text ([webworkAiAnswerText]). Not a second request path (§12.3).
  ///
  /// A failed run fails the stream with a [WebworkAiTransportException] and
  /// nothing else: its `message` is what a §5 surface shows.
  Stream<String> complete(WebworkAiRequest request) =>
      webworkAiAnswerText(run(request));

  /// Returns an embedding vector for [text], used by semantic search.
  /// Implementations that lack embedding support (`capabilities.canEmbed ==
  /// false`) throw [UnsupportedError].
  Future<List<double>> embed(String text);
}

/// A provider that is never available (spec_ai_integration §8). The default
/// wiring when no backend is configured or the user has opted out globally;
/// every feature gate reads false, so the UI stays clean.
/// What a build that wired no AI at all says for itself.
///
/// Declared once because two places produce it — this file's null provider and
/// the transport selector's empty-candidate branch — and they are the same
/// user-facing fact. Two literals would let one be reworded and leave the app
/// saying different things about the same situation depending on which path
/// produced it.
///
/// It says **not configured** rather than **could not be reached**: shipping
/// without AI is a build decision, and the second phrasing would accuse a
/// backend nobody asked for.
const webworkAiNotConfiguredReason = 'AI is not configured in this build.';

class WebworkUnavailableAiProvider extends WebworkAiProvider {
  /// [unavailableReason] defaults to the one true thing this provider can say
  /// about itself: no AI was wired at all.
  ///
  /// That is a **build** decision rather than a failure — a root may ship
  /// without AI — so the sentence says "not configured" and never "could not
  /// be reached", which would be an accusation about a backend nobody asked
  /// for.
  const WebworkUnavailableAiProvider({
    this.unavailableReason = webworkAiNotConfiguredReason,
  });

  @override
  bool get isAvailable => false;

  @override
  final String? unavailableReason;

  @override
  WebworkAiCapabilities get capabilities => WebworkAiCapabilities.none;

  @override
  Stream<WebworkAiTrailEvent> run(WebworkAiRequest request) =>
      throw UnsupportedError('No AI provider is configured.');

  @override
  Stream<String> complete(WebworkAiRequest request) =>
      throw UnsupportedError('No AI provider is configured.');

  @override
  Future<List<double>> embed(String text) =>
      throw UnsupportedError('No AI provider is configured.');
}
