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

/// Why a transport call failed. Callers switch on this rather than on message
/// text; the message is for the user and the diagnostics log, the kind is for
/// control flow.
enum WebworkAiTransportErrorKind {
  /// This transport cannot serve: nothing listening, discovery found no
  /// matching endpoint, the child process refused to start, or the runtime it
  /// needs is present but below the version floor. This is the only kind that
  /// means "degrade to unavailable" rather than "this request failed"
  /// (spec_ai_integration §8).
  ///
  /// The last of those is a *configuration* fault the user can fix rather than
  /// a backend that is down, and it is deliberately **not** a kind of its own.
  /// The two facts differ for a reader and not for a caller: this enum exists
  /// for control flow — the comment above says so — and the control flow is
  /// identical, because an under-floor runtime is permanent until the machine
  /// changes and so must close the gate exactly as an absent server does. A
  /// second kind would need §8's admission rule widened to name it, would
  /// oblige the one place that branches here to test two values instead of
  /// one, and would change no behaviour at all. What the user needs is in the
  /// [WebworkAiTransportException.message], which names the version found and
  /// the version required.
  unreachable,

  /// A server answered but broke the wire contract (unparseable frame,
  /// unknown message shape, a chunk for an unknown stream).
  protocol,

  /// The far end reported a failure of the model call itself — an invalid
  /// credential, a rate limit, a refused request.
  remote,

  /// The caller cancelled, or the transport was closed under a live request.
  cancelled,

  /// The far end accepted the request and then went quiet past the deadline.
  timeout,
}

/// The single error type crossing the seam.
class WebworkAiTransportException implements Exception {
  /// What went wrong, in machine-readable form.
  final WebworkAiTransportErrorKind kind;

  /// A human-readable explanation, safe to show and safe to log: it must never
  /// contain document content or a credential (spec_ai_integration §4 rule 3).
  final String message;

  /// The id of the transport that failed, for diagnostics.
  final String transportId;

  /// The underlying error, if any. Not shown to the user.
  final Object? cause;

  const WebworkAiTransportException(
    this.kind,
    this.message, {
    required this.transportId,
    this.cause,
  });

  @override
  String toString() =>
      'WebworkAiTransportException($transportId, ${kind.name}): $message';
}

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

  const WebworkAiCompletionRequest({
    required this.prompt,
    this.context = '',
    this.systemPrompt,
    this.model,
  });

  /// The single string actually put on the wire.
  ///
  /// Composition lives here, on the value object, so both transports send
  /// byte-identical prompts for the same request — the two paths differ in how
  /// they reach a server, never in what they say to it.
  String get wirePrompt =>
      context.isEmpty ? prompt : '$prompt\n\n---\n\n$context';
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
