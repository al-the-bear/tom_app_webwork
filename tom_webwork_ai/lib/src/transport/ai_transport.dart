/// The [WebworkAiTransport] seam (spec_ai_integration §2.3).
///
/// This file is deliberately host-free: it names nothing about VS Code, about
/// Node, about sockets or child processes. It is the whole contract the D13
/// provider is written against, so the hosted and standalone paths are two
/// implementations of one thing rather than two features that happen to do
/// something similar.
///
/// The surface is the minimum a provider needs:
///
///  - **send** a composed prompt (instruction + already-assembled context),
///  - **stream** the completion back,
///  - **report errors** in one typed shape with a machine-readable kind,
///  - **cancel** a running completion,
///  - **probe** reachability without side effects, so §8's availability gate
///    can be answered before any feature is offered.
///
/// Cancellation is the Dart-idiomatic form: **cancelling the subscription to
/// the stream returned by [WebworkAiTransport.complete] aborts the remote
/// completion.** There is no separate `cancel(requestId)` method, because a
/// request id would be a wire detail leaking into the seam and a second way to
/// express something `StreamSubscription.cancel` already expresses exactly.
library;

import 'package:tom_webwork_core/tom_webwork_core.dart';

/// One completion request at the transport layer.
///
/// [context] is **already assembled and already password-free** — the
/// transport receives text, never sections, so it structurally cannot reach a
/// password field (spec_ai_integration §4 rule 1). Nothing in this class can
/// hold a [WebworkSection]; that is the point of it existing rather than
/// passing a [WebworkAiRequest] straight through.
class WebworkAiCompletionRequest {
  /// The feature-supplied instruction.
  final String prompt;

  /// The assembled, password-free document context. Empty when the feature
  /// sends none.
  final String context;

  /// An optional system prompt. Feature-supplied, never document-derived.
  final String? systemPrompt;

  /// An optional model override; null means the far end's default.
  final String? model;

  /// The D35 document tools the model may call during this request, or null
  /// for a plain completion that can act on nothing.
  ///
  /// Narrow on purpose, like [context]: the transport is handed declarations
  /// and a function that answers a call **with text**, never the binding, the
  /// registry or a document. The tool runs in the app, behind its own gates
  /// and its password-excluding proxy; the transport only relays.
  final WebworkAiToolSet? tools;

  const WebworkAiCompletionRequest({
    required this.prompt,
    this.context = '',
    this.systemPrompt,
    this.model,
    this.tools,
  });

  /// The single string actually put on the wire.
  ///
  /// Composition lives here, on the value object, so both transports send
  /// byte-identical prompts for the same request — the two paths differ in how
  /// they reach a server, never in what they say to it.
  String get wirePrompt =>
      context.isEmpty ? prompt : '$prompt\n\n---\n\n$context';
}

/// One tool as the model is told about it: the D35 registry entry's name,
/// summary and JSON-Schema arguments, unchanged.
typedef WebworkAiToolDeclaration = ({
  String name,
  String description,
  Map<String, Object?> inputSchema,
});

/// What a tool call answers the model: the result or the §3.6 refusal, as
/// text, and whether it is a refusal.
typedef WebworkAiToolAnswer = ({bool isError, String text});

/// The tools a request offers, reduced to what a transport needs to relay a
/// call (D35 §7.3).
final class WebworkAiToolSet {
  /// Every tool the model may call, generated from the registry.
  final List<WebworkAiToolDeclaration> declarations;

  /// Runs the call [name] with [arguments] and answers the model. A refusal is
  /// an answer with `isError: true`, never a throw.
  final Future<WebworkAiToolAnswer> Function(
    String name,
    Map<String, Object?> arguments,
  ) call;

  const WebworkAiToolSet({required this.declarations, required this.call});

  /// The tool set of [binding]: its registry's declarations, each call
  /// dispatched back into it — so the gates, the proxy, the §6 audit and the
  /// §7.4 step record all apply, and nothing here can declare a tool the
  /// registry does not hold.
  factory WebworkAiToolSet.fromBinding(WebworkAgentToolBinding binding) =>
      WebworkAiToolSet(
        declarations: [
          for (final tool in binding.registry.tools)
            (
              name: tool.name,
              description: tool.summary,
              inputSchema: tool.arguments.toJsonSchema(),
            ),
        ],
        call: (name, arguments) async {
          final answer = await binding.dispatch(name, arguments);
          return (isError: answer.isError, text: answer.toText());
        },
      );
}

/// The seam. One contract; the hosted and standalone paths implement it and
/// are selected at startup (spec_ai_integration §2.3).
abstract class WebworkAiTransport {
  /// A stable, human-readable identifier used in diagnostics and in the
  /// settings UI ("AI: connected via …"). Not a display string.
  String get id;

  /// What the far end can do. Static per transport rather than a wire
  /// round-trip: both wave-1 transports reach the same Anthropic models
  /// through the same Agent SDK, so the answer is known without asking, and a
  /// capability handshake would invent a question whose answer is fixed.
  WebworkAiCapabilities get capabilities;

  /// Whether a live connection is currently held.
  bool get isConnected;

  /// Tests reachability **without side effects and without throwing**.
  ///
  /// Returns false rather than raising, because the caller is answering §8's
  /// availability question, not performing an operation. A probe must not
  /// leave a connection behind that [connect] would then have to reconcile.
  Future<bool> probe();

  /// Why the last [probe] answered false, phrased as a remedy.
  ///
  /// A bool is the right answer for the *gate* and the wrong answer for the
  /// *user*: "not reachable" is true of a missing Node runtime, a missing
  /// server script and an editor whose CLI server was never started, and those
  /// three have nothing in common except that none of them is actionable from
  /// that sentence. [connect] already produces a remedy-naming message, but a
  /// candidate that fails to probe is never connected — so without this the
  /// careful message is only ever seen in the race where a server disappears
  /// between the scan and the handshake.
  ///
  /// Null means "no reason recorded" — either the transport was never probed,
  /// or the probe succeeded. Implementations set it on every false probe.
  String? get unavailableReason => null;

  /// Something the user should be told **once** about a transport that is
  /// working, or null when there is nothing to say.
  ///
  /// Distinct from [unavailableReason] in the one way that matters: this does
  /// not degrade anything. The gate stays open, the completion is served, and
  /// the note exists because the transport resolved an ambiguity the user could
  /// not see it resolve. A fact like that has to reach the user through the
  /// same channel as a failure — it is worth exactly one sentence and never a
  /// second — but it must not be phrased or delivered as one.
  String? get selectionNotice => null;

  /// Establishes the connection. Throws [WebworkAiTransportException] with
  /// [WebworkAiTransportErrorKind.unreachable] when no server can be reached.
  Future<void> connect();

  /// Streams a completion. The stream emits text deltas in order and closes on
  /// completion; it emits a [WebworkAiTransportException] as its error.
  ///
  /// Cancelling the subscription aborts the remote completion.
  Stream<String> complete(WebworkAiCompletionRequest request);

  /// Releases the connection and everything the transport owns — for the
  /// standalone path, that includes terminating the child process it started.
  Future<void> close();
}
