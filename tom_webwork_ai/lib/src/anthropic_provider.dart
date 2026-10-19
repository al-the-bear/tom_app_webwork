/// The one concrete D13 provider (spec_ai_integration §2.3).
///
/// There is exactly one provider implementation in wave 1, and it is thin by
/// design: it holds no HTTP client, no credential, and no document. Everything
/// host-specific lives below the [WebworkAiTransport] seam, so "hosted" and
/// "standalone" are a startup choice rather than two code paths through this
/// class.
///
/// **Privacy is structural here, not procedural** (spec_ai_integration §4).
/// The provider receives a [WebworkAiRequest] whose `context` is a string the
/// password-excluding [WebworkAiContextAssembler] produced. It has no reference
/// to a document, no section accessor, and no way to obtain one — so there is
/// no code path by which a password field could reach the wire, and the rule
/// is enforced by the shape of the types rather than by a check someone has to
/// remember to write.
///
/// **Sending is explicit** (§4 rule 4). This class starts no timers, subscribes
/// to no document stream, and performs no work that is not the direct result of
/// a caller invoking [complete]. Connecting a transport writes nothing to the
/// wire; only a completion does.
library;

import 'package:tom_webwork_core/tom_webwork_core.dart';

import 'sessions/session_manager.dart';
import 'stall_bound.dart';
import 'transport/ai_transport.dart';
import 'transport_selector.dart';

/// Anthropic, reached indirectly through whichever transport was selected.
class AnthropicWebworkAiProvider extends WebworkAiProvider {
  /// Owns the availability verdict and the active transport.
  final WebworkAiTransportSelector selector;

  /// An optional system prompt sent with every completion. Feature-supplied
  /// configuration, never document-derived.
  final String? systemPrompt;

  /// An optional model override; null means the transport's default.
  final String? model;

  /// The D35 §10 `agentTools.enabled` switch, read live — null for a build
  /// that has no such setting, which is the switch on.
  ///
  /// Off, this provider **reports no tool use** and refuses a request that
  /// carries a binding, so neither transport is ever handed a tool
  /// declaration: the switch is held here, below the shell, rather than by
  /// every affordance remembering to check it. A callback for the reason
  /// [selector] is not a settings store: the setting lives with the shell,
  /// which this package may not name.
  final bool Function()? agentToolsEnabled;

  /// The D13 §2.3 liveness bound: the longest silence a completion may
  /// contain before it is abandoned as
  /// [WebworkAiTransportErrorKind.timeout].
  ///
  /// Held **here**, above the transport seam, because this is the one place
  /// every completion passes: a transport cannot escape it by not
  /// constructing the CLI-server channel. A constant rather than a §9
  /// setting — it is a liveness threshold, not a preference, and a user has
  /// no way to know a good value for it; see [defaultAiStallTimeout] for the
  /// measurement behind the default. Settable only so a test can prove the
  /// bound with a fake transport in milliseconds rather than minutes.
  final Duration stallGap;

  const AnthropicWebworkAiProvider({
    required this.selector,
    this.systemPrompt,
    this.model,
    this.agentToolsEnabled,
    this.stallGap = defaultAiStallTimeout,
    required this.sessions,
  });

  /// The sessions every run is served from (D13 §12.4): the agent run in
  /// `chat`, the §5 actions in `default`, each in its own isolate.
  final WebworkAiSessionManager sessions;

  /// The sessions' consolidated trails, for the trail view.
  @override
  WebworkAiTrails get trails => sessions.trails;

  /// The §8 gate, delegated to the selector. Free to read; see
  /// [WebworkAiTransportSelector].
  @override
  bool get isAvailable => selector.isAvailable;

  /// The selector's retained explanation, so a disabled affordance can say why.
  @override
  String? get unavailableReason => selector.unavailableReason;

  /// The active transport's capabilities, or [WebworkAiCapabilities.none] when
  /// there is none — so a UI that reads capabilities before checking
  /// availability still gets a correct "nothing is offered" answer.
  ///
  /// `canUseTools` is the transport's answer AND the `agentTools` switch.
  @override
  WebworkAiCapabilities get capabilities {
    final reached = selector.active?.capabilities ?? WebworkAiCapabilities.none;
    if (!reached.canUseTools || (agentToolsEnabled?.call() ?? true)) {
      return reached;
    }
    return WebworkAiCapabilities(
      canComplete: reached.canComplete,
      canEmbed: reached.canEmbed,
      maxContextTokens: reached.maxContextTokens,
    );
  }

  /// The run (D13 §12.3, §12.4): served from the request's session, where the
  /// transport's events are bounded by [stallGap] (see [boundedAiRun]) and
  /// streamed back here. Throws [WebworkAiSessionBusyException] when that
  /// session already has a run. Cancelling the stream cancels the run.
  /// [complete] is derived from this.
  @override
  Stream<WebworkAiTrailEvent> run(WebworkAiRequest request) {
    // D35 §7.3: a provider that reports no tool use never sees a tool
    // declaration. Reaching here with one is a caller that skipped the
    // capability check, and sending the prompt without the tools would run an
    // agent that cannot act while appearing to.
    if (request.toolBinding != null && !capabilities.canUseTools) {
      throw UnsupportedError(
        'This AI provider cannot use document tools; check '
        'capabilities.canUseTools before binding them.',
      );
    }
    final transport = selector.active;
    if (transport == null) {
      // §8: features are gated off, so reaching here is a caller bug rather
      // than a runtime condition to recover from.
      throw UnsupportedError(
        'No AI transport is available; check isAvailable before completing.',
      );
    }

    final binding = request.toolBinding;
    final completion = WebworkAiCompletionRequest(
      prompt: request.prompt,
      context: webworkContextForModel(request),
      systemPrompt: systemPrompt,
      model: model ?? request.parameters['model'] as String?,
      // D35 §7.3: the binding's registry, declared to the model for this
      // request only; each call is dispatched back into the binding.
      tools: binding == null ? null : WebworkAiToolSet.fromBinding(binding),
    );

    // D13 §12.1/§12.4: in the request's session, which refuses when busy.
    return sessions.run(
      sessionId: request.sessionId ?? webworkAiSessionFor(request.task),
      transport: transport,
      request: completion,
      prelude: webworkAiRunPrelude(request, transportId: transport.id),
      stallGap: stallGap,
      // The backend is gone, not merely unhappy: close the gate and report
      // once, so the editor hides the affordance instead of failing again on
      // the next attempt.
      onFailure: (failure) {
        if (failure.kind == WebworkAiTransportErrorKind.unreachable) {
          selector.markLost(failure);
        }
      },
    );
  }

  /// Anthropic exposes no embeddings API, so this provider never supports
  /// embedding and §6 semantic search degrades to lexical for the whole of
  /// wave 1. Throwing [UnsupportedError] is the port's contract for a
  /// capability the provider does not have.
  @override
  Future<List<double>> embed(String text) => throw UnsupportedError(
        'The Anthropic provider offers no embeddings; semantic search '
        'degrades to lexical search (spec_ai_integration §6, §8).',
      );
}

/// The context as the model receives it: the assembled text, followed by
/// D13 §3's note on what it leaves out ([webworkAiElisionNote]).
///
/// A context the budget truncated, or one a `$ref` into an opted-out document
/// left a gap in, would otherwise read as the whole of what the request
/// covers — and a summary written from it would say so with confidence. The
/// note is after the text, so the model reads the material first and the
/// caveat about it second, and it names sections by id only: the excluded
/// ones belong to documents whose every word is withheld.
String webworkContextForModel(WebworkAiRequest request) {
  final note = webworkAiElisionNote(request.contextMetadata);
  if (note == null) return request.context;
  return request.context.isEmpty ? note : '${request.context}\n\n$note';
}
