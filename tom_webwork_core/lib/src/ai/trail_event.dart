/// The D13 §12.2 trail event model: what an AI run did, as a closed sealed
/// type.
///
/// Every consumer — the provider, the session manager, the trail view, the
/// trail file writer — switches over [WebworkAiTrailEvent] exhaustively, so a
/// new kind is a compile error in each of them rather than a silent default.
/// Every event converts to and from a map of primitives
/// ([WebworkAiTrailEvent.toMap], [WebworkAiTrailEvent.fromMap]), because a
/// session runs in its own isolate (§12.4) and its events cross to the main
/// isolate as messages.
///
/// What an event may carry is decided by §12.7: what crossed the provider
/// port and nothing more. [WebworkAiUserPrompt] names the context by section
/// id and length and never holds its text.
library;

import 'dart:async';

import 'ai_error.dart';
import 'ai_provider.dart';

/// What kind of session a trail belongs to (§12.1).
enum WebworkAiSessionKind {
  /// A Webwork session: `default`, `chat`.
  internal,

  /// A session bound to a quest folder — reserved (§12.8).
  quest,
}

/// Why a session's isolate ended (§12.4).
enum WebworkAiSessionCloseReason {
  /// The app closed it.
  closed,

  /// It died or was stopped.
  failed,
}

/// How a run ended (§12.2).
enum WebworkAiRunOutcome { completed, cancelled, failed, timeout }

/// One thing an AI run, or the session it runs in, did.
sealed class WebworkAiTrailEvent {
  const WebworkAiTrailEvent();

  /// The event's wire name, the `kind` of [toMap].
  String get kind;

  /// The event as a map of primitives, `kind` included.
  Map<String, Object?> toMap() => {'kind': kind, ..._fields()};

  Map<String, Object?> _fields();

  /// The event [map] describes. Throws [FormatException] for a map that is
  /// not one — an unknown kind or a missing field.
  static WebworkAiTrailEvent fromMap(Map<String, Object?> map) {
    String text(String key) {
      final value = map[key];
      if (value is String) return value;
      throw FormatException('trail event ${map['kind']}: $key is missing');
    }

    int? count(String key) => (map[key] as num?)?.toInt();
    Duration? millis(String key) {
      final value = count(key);
      return value == null ? null : Duration(milliseconds: value);
    }

    return switch (map['kind']) {
      'sessionOpened' => WebworkAiSessionOpened(
          sessionId: text('sessionId'),
          sessionKind: WebworkAiSessionKind.values.byName(text('sessionKind')),
        ),
      'sessionClosed' => WebworkAiSessionClosed(
          WebworkAiSessionCloseReason.values.byName(text('reason')),
          message: map['message'] as String?,
        ),
      'runStarted' => WebworkAiRunStarted(
          task: WebworkAiTask.values.byName(text('task')),
          transportId: text('transportId'),
        ),
      'userPrompt' => WebworkAiUserPrompt(
          instruction: text('instruction'),
          contextSectionIds: [
            for (final id in (map['contextSectionIds'] as List? ?? const []))
              id as String,
          ],
          contextLength: count('contextLength') ?? 0,
          elidedCount: count('elidedCount') ?? 0,
          excludedCount: count('excludedCount') ?? 0,
          drawsOnEncryptedDocument: map['drawsOnEncryptedDocument'] == true,
        ),
      'systemInit' => WebworkAiSystemInit(
          model: map['model'] as String?,
          tools: [for (final t in (map['tools'] as List? ?? const [])) t as String],
        ),
      'thinkingDelta' => WebworkAiThinkingDelta(text('text')),
      'textDelta' => WebworkAiTextDelta(text('text')),
      'toolCall' => WebworkAiToolCall(
          callId: text('callId'),
          name: text('name'),
          arguments: (map['arguments'] as Map? ?? const {})
              .cast<String, Object?>(),
        ),
      'toolResult' => WebworkAiToolResult(
          callId: text('callId'),
          isError: map['isError'] == true,
          text: text('text'),
          fullLength: count('fullLength') ?? text('text').length,
        ),
      'retry' => WebworkAiRetry(
          attempt: count('attempt'),
          delay: millis('delayMs'),
          cause: map['cause'] as String?,
        ),
      'usage' => WebworkAiUsage(
          inputTokens: count('inputTokens'),
          outputTokens: count('outputTokens'),
          cacheReadTokens: count('cacheReadTokens'),
          cacheWriteTokens: count('cacheWriteTokens'),
          costUsd: (map['costUsd'] as num?)?.toDouble(),
          apiDuration: millis('apiMs'),
          models: [
            for (final m in (map['models'] as List? ?? const []))
              WebworkAiModelUsage.fromMap((m as Map).cast<String, Object?>()),
          ],
        ),
      'stall' => WebworkAiStall(millis('silenceMs') ?? Duration.zero),
      'notice' => WebworkAiTrailNotice(text('message')),
      'error' => WebworkAiRunError(
          WebworkAiTransportErrorKind.values.byName(text('errorKind')),
          text('message'),
        ),
      'runEnded' => WebworkAiRunEnded(
          WebworkAiRunOutcome.values.byName(text('outcome')),
          rounds: count('rounds'),
          toolCalls: count('toolCalls') ?? 0,
          duration: millis('durationMs') ?? Duration.zero,
        ),
      final kind => throw FormatException('not a trail event kind: $kind'),
    };
  }
}

/// A session's isolate started (§12.4).
final class WebworkAiSessionOpened extends WebworkAiTrailEvent {
  final String sessionId;
  final WebworkAiSessionKind sessionKind;

  const WebworkAiSessionOpened({
    required this.sessionId,
    required this.sessionKind,
  });

  @override
  String get kind => 'sessionOpened';

  @override
  Map<String, Object?> _fields() =>
      {'sessionId': sessionId, 'sessionKind': sessionKind.name};
}

/// A session's isolate ended; [message] says why when it [reason] is
/// [WebworkAiSessionCloseReason.failed].
final class WebworkAiSessionClosed extends WebworkAiTrailEvent {
  final WebworkAiSessionCloseReason reason;
  final String? message;

  const WebworkAiSessionClosed(this.reason, {this.message});

  @override
  String get kind => 'sessionClosed';

  @override
  Map<String, Object?> _fields() =>
      {'reason': reason.name, if (message != null) 'message': message};
}

/// A run began: what it does and which transport serves it.
final class WebworkAiRunStarted extends WebworkAiTrailEvent {
  final WebworkAiTask task;
  final String transportId;

  const WebworkAiRunStarted({required this.task, required this.transportId});

  @override
  String get kind => 'runStarted';

  @override
  Map<String, Object?> _fields() =>
      {'task': task.name, 'transportId': transportId};
}

/// The instruction a run was given, and **a summary of** its context — the
/// sections it drew on, its length, what it left out. Never the context text
/// (§12.7): a trail is a plaintext file a user may keep for days.
final class WebworkAiUserPrompt extends WebworkAiTrailEvent {
  final String instruction;
  final List<String> contextSectionIds;
  final int contextLength;
  final int elidedCount;
  final int excludedCount;

  /// Whether the run draws on an encrypted document, so its trail is kept in
  /// memory only (§12.7 rule 2).
  final bool drawsOnEncryptedDocument;

  const WebworkAiUserPrompt({
    required this.instruction,
    this.contextSectionIds = const [],
    this.contextLength = 0,
    this.elidedCount = 0,
    this.excludedCount = 0,
    this.drawsOnEncryptedDocument = false,
  });

  /// The prompt of [request]: its instruction and its context's summary.
  factory WebworkAiUserPrompt.of(WebworkAiRequest request) {
    final metadata = request.contextMetadata;
    return WebworkAiUserPrompt(
      instruction: request.prompt,
      contextSectionIds: metadata.includedSectionIds,
      contextLength: request.context.length,
      elidedCount: metadata.elidedSectionIds.length,
      excludedCount: metadata.excludedSectionIds.length,
      drawsOnEncryptedDocument: request.drawsOnEncryptedDocument,
    );
  }

  @override
  String get kind => 'userPrompt';

  @override
  Map<String, Object?> _fields() => {
        'instruction': instruction,
        'contextSectionIds': contextSectionIds,
        'contextLength': contextLength,
        'elidedCount': elidedCount,
        'excludedCount': excludedCount,
        if (drawsOnEncryptedDocument) 'drawsOnEncryptedDocument': true,
      };
}

/// The far end started: its model and the tools it offers. No credential and
/// no working directory — §12.7.
final class WebworkAiSystemInit extends WebworkAiTrailEvent {
  final String? model;
  final List<String> tools;

  const WebworkAiSystemInit({this.model, this.tools = const []});

  @override
  String get kind => 'systemInit';

  @override
  Map<String, Object?> _fields() =>
      {if (model != null) 'model': model, 'tools': tools};
}

/// A piece of the model's thinking.
final class WebworkAiThinkingDelta extends WebworkAiTrailEvent {
  final String text;

  const WebworkAiThinkingDelta(this.text);

  @override
  String get kind => 'thinkingDelta';

  @override
  Map<String, Object?> _fields() => {'text': text};

  @override
  String toString() => 'WebworkAiThinkingDelta(${text.length} chars)';
}

/// A piece of the answer, in order. The answer is the concatenation of a
/// run's text deltas ([webworkAiAnswerText]).
final class WebworkAiTextDelta extends WebworkAiTrailEvent {
  final String text;

  const WebworkAiTextDelta(this.text);

  @override
  String get kind => 'textDelta';

  @override
  Map<String, Object?> _fields() => {'text': text};

  @override
  String toString() => 'WebworkAiTextDelta(${text.length} chars)';
}

/// The model called a tool. [arguments] is the call's JSON input.
final class WebworkAiToolCall extends WebworkAiTrailEvent {
  final String callId;
  final String name;
  final Map<String, Object?> arguments;

  const WebworkAiToolCall({
    required this.callId,
    required this.name,
    this.arguments = const {},
  });

  @override
  String get kind => 'toolCall';

  @override
  Map<String, Object?> _fields() =>
      {'callId': callId, 'name': name, 'arguments': arguments};
}

/// What the tool call [callId] answered. [fullLength] is the length of the
/// whole result; a writer that clips [text] reports it.
final class WebworkAiToolResult extends WebworkAiTrailEvent {
  final String callId;
  final bool isError;
  final String text;
  final int fullLength;

  const WebworkAiToolResult({
    required this.callId,
    required this.isError,
    required this.text,
    required this.fullLength,
  });

  @override
  String get kind => 'toolResult';

  @override
  Map<String, Object?> _fields() => {
        'callId': callId,
        'isError': isError,
        'text': text,
        'fullLength': fullLength,
      };
}

/// The far end announced it will retry a failed API call.
final class WebworkAiRetry extends WebworkAiTrailEvent {
  final int? attempt;
  final Duration? delay;
  final String? cause;

  const WebworkAiRetry({this.attempt, this.delay, this.cause});

  @override
  String get kind => 'retry';

  @override
  Map<String, Object?> _fields() => {
        if (attempt != null) 'attempt': attempt,
        if (delay != null) 'delayMs': delay!.inMilliseconds,
        if (cause != null) 'cause': cause,
      };
}

/// One model's share of a run's [WebworkAiUsage].
final class WebworkAiModelUsage {
  final String model;
  final int? inputTokens;
  final int? outputTokens;
  final int? cacheReadTokens;
  final int? cacheWriteTokens;
  final double? costUsd;

  const WebworkAiModelUsage({
    required this.model,
    this.inputTokens,
    this.outputTokens,
    this.cacheReadTokens,
    this.cacheWriteTokens,
    this.costUsd,
  });

  factory WebworkAiModelUsage.fromMap(Map<String, Object?> map) =>
      WebworkAiModelUsage(
        model: map['model'] as String? ?? '',
        inputTokens: (map['inputTokens'] as num?)?.toInt(),
        outputTokens: (map['outputTokens'] as num?)?.toInt(),
        cacheReadTokens: (map['cacheReadTokens'] as num?)?.toInt(),
        cacheWriteTokens: (map['cacheWriteTokens'] as num?)?.toInt(),
        costUsd: (map['costUsd'] as num?)?.toDouble(),
      );

  Map<String, Object?> toMap() => {
        'model': model,
        if (inputTokens != null) 'inputTokens': inputTokens,
        if (outputTokens != null) 'outputTokens': outputTokens,
        if (cacheReadTokens != null) 'cacheReadTokens': cacheReadTokens,
        if (cacheWriteTokens != null) 'cacheWriteTokens': cacheWriteTokens,
        if (costUsd != null) 'costUsd': costUsd,
      };
}

/// What a run cost. Every field is optional: a far end reports what it has.
final class WebworkAiUsage extends WebworkAiTrailEvent {
  final int? inputTokens;
  final int? outputTokens;
  final int? cacheReadTokens;
  final int? cacheWriteTokens;
  final double? costUsd;
  final Duration? apiDuration;
  final List<WebworkAiModelUsage> models;

  const WebworkAiUsage({
    this.inputTokens,
    this.outputTokens,
    this.cacheReadTokens,
    this.cacheWriteTokens,
    this.costUsd,
    this.apiDuration,
    this.models = const [],
  });

  @override
  String get kind => 'usage';

  @override
  Map<String, Object?> _fields() => {
        if (inputTokens != null) 'inputTokens': inputTokens,
        if (outputTokens != null) 'outputTokens': outputTokens,
        if (cacheReadTokens != null) 'cacheReadTokens': cacheReadTokens,
        if (cacheWriteTokens != null) 'cacheWriteTokens': cacheWriteTokens,
        if (costUsd != null) 'costUsd': costUsd,
        if (apiDuration != null) 'apiMs': apiDuration!.inMilliseconds,
        'models': [for (final m in models) m.toMap()],
      };
}

/// The run was abandoned because nothing arrived for [silence] (§2.3).
final class WebworkAiStall extends WebworkAiTrailEvent {
  final Duration silence;

  const WebworkAiStall(this.silence);

  @override
  String get kind => 'stall';

  @override
  Map<String, Object?> _fields() => {'silenceMs': silence.inMilliseconds};
}

/// Something that is neither model output nor a failure.
final class WebworkAiTrailNotice extends WebworkAiTrailEvent {
  final String message;

  const WebworkAiTrailNotice(this.message);

  @override
  String get kind => 'notice';

  @override
  Map<String, Object?> _fields() => {'message': message};
}

/// The run failed: the §2.3 failure kind and its sentence.
final class WebworkAiRunError extends WebworkAiTrailEvent {
  final WebworkAiTransportErrorKind errorKind;
  final String message;

  const WebworkAiRunError(this.errorKind, this.message);

  @override
  String get kind => 'error';

  @override
  Map<String, Object?> _fields() =>
      {'errorKind': errorKind.name, 'message': message};
}

/// The run is over. [rounds] is the far end's turn count when it reported
/// one.
final class WebworkAiRunEnded extends WebworkAiTrailEvent {
  final WebworkAiRunOutcome outcome;
  final int? rounds;
  final int toolCalls;
  final Duration duration;

  const WebworkAiRunEnded(
    this.outcome, {
    this.rounds,
    this.toolCalls = 0,
    this.duration = Duration.zero,
  });

  @override
  String get kind => 'runEnded';

  @override
  Map<String, Object?> _fields() => {
        'outcome': outcome.name,
        if (rounds != null) 'rounds': rounds,
        'toolCalls': toolCalls,
        'durationMs': duration.inMilliseconds,
      };
}

/// One trail entry: an [event] in the session [sessionId], the run [runId]
/// (absent for a session event), the [seq]uence number within the session and
/// the UTC time [at] it was recorded (§12.2).
final class WebworkAiTrailRecord {
  final String sessionId;
  final String? runId;
  final int seq;
  final DateTime at;
  final WebworkAiTrailEvent event;

  WebworkAiTrailRecord({
    required this.sessionId,
    this.runId,
    required this.seq,
    required DateTime at,
    required this.event,
  }) : at = at.toUtc();

  Map<String, Object?> toMap() => {
        'sessionId': sessionId,
        if (runId != null) 'runId': runId,
        'seq': seq,
        'at': at.microsecondsSinceEpoch,
        'event': event.toMap(),
      };

  factory WebworkAiTrailRecord.fromMap(Map<String, Object?> map) =>
      WebworkAiTrailRecord(
        sessionId: map['sessionId']! as String,
        runId: map['runId'] as String?,
        seq: (map['seq']! as num).toInt(),
        at: DateTime.fromMicrosecondsSinceEpoch(
          (map['at']! as num).toInt(),
          isUtc: true,
        ),
        event: WebworkAiTrailEvent.fromMap(
          (map['event']! as Map).cast<String, Object?>(),
        ),
      );
}

/// The two events every run opens with: what it is, and what it was asked.
List<WebworkAiTrailEvent> webworkAiRunPrelude(
  WebworkAiRequest request, {
  required String transportId,
}) =>
    [
      WebworkAiRunStarted(task: request.task, transportId: transportId),
      WebworkAiUserPrompt.of(request),
    ];

/// The answer a run gives: the concatenation of its [WebworkAiTextDelta]s, in
/// order (§12.3 — `complete` is derived from `run`).
///
/// A [WebworkAiRunError] fails the stream with a [WebworkAiTransportException]
/// of its kind and sentence, naming the transport the run's
/// [WebworkAiRunStarted] named; a run that ends without one ends the text.
/// Cancelling the subscription cancels the run.
Stream<String> webworkAiAnswerText(Stream<WebworkAiTrailEvent> run) {
  var transportId = 'unknown';
  return run.transform(
    StreamTransformer<WebworkAiTrailEvent, String>.fromHandlers(
      handleData: (event, sink) {
        switch (event) {
          case WebworkAiRunStarted():
            transportId = event.transportId;
          case WebworkAiTextDelta():
            if (event.text.isNotEmpty) sink.add(event.text);
          case WebworkAiRunError():
            sink.addError(WebworkAiTransportException(
              event.errorKind,
              event.message,
              transportId: transportId,
            ));
          case WebworkAiSessionOpened() ||
                WebworkAiSessionClosed() ||
                WebworkAiUserPrompt() ||
                WebworkAiSystemInit() ||
                WebworkAiThinkingDelta() ||
                WebworkAiToolCall() ||
                WebworkAiToolResult() ||
                WebworkAiRetry() ||
                WebworkAiUsage() ||
                WebworkAiStall() ||
                WebworkAiTrailNotice() ||
                WebworkAiRunEnded():
            break;
        }
      },
    ),
  );
}
