/// D13 §12.5: a trail as a reader sees it — the records of §12.2 folded into
/// entries.
///
/// A record is what crossed the port, one per delta. A reader wants a run's
/// thinking as one block, its text as one block, and a tool call with its
/// result under it. The fold is here rather than in the trail view because the
/// trail file (§12.6) groups the same way, and two folds would disagree about
/// where one block ends.
///
/// The fold is total over the trail event kinds and keeps their order: a
/// thinking or text block is continued only while the same kind keeps arriving
/// in the same run, and anything else from that run closes it.
library;

import 'dart:convert';

import 'ai_provider.dart';
import 'trail_event.dart';

/// What an entry shows — the trail view's filter.
enum WebworkAiTrailEntryKind {
  /// The run header: task, transport, model, instruction.
  run,

  /// The model's thinking.
  thinking,

  /// The model's answer text.
  text,

  /// A tool call with its result.
  tool,

  /// Retries, stalls, notices, errors and session events.
  notice,

  /// The run's outcome, duration, tokens and cost.
  summary,
}

/// One entry of a folded trail.
sealed class WebworkAiTrailEntry {
  /// The session the entry belongs to.
  final String sessionId;

  /// The run, or null for a session event.
  final String? runId;

  /// When the entry's first record was made (UTC).
  final DateTime at;

  WebworkAiTrailEntry(this.sessionId, this.runId, this.at);

  /// The filter group this entry belongs to.
  WebworkAiTrailEntryKind get kind;

  /// The entry as plain text — what *Copy* puts on the clipboard.
  String get plainText;
}

/// A run's header (§12.5): when, over which transport, for which task, and
/// what the user asked.
final class WebworkAiTrailRunEntry extends WebworkAiTrailEntry {
  final WebworkAiTask task;
  final String transportId;
  String? _instruction;
  List<String> _contextSectionIds = const [];
  int _contextLength = 0;
  int _elided = 0;
  int _excluded = 0;
  String? _model;
  List<String> _tools = const [];

  WebworkAiTrailRunEntry._(
    super.sessionId,
    super.runId,
    super.at, {
    required this.task,
    required this.transportId,
  });

  /// The user's instruction, once the run reported it.
  String? get instruction => _instruction;

  /// The sections the context drew on, by id — never their text (§12.7).
  List<String> get contextSectionIds => _contextSectionIds;

  /// The context's length in characters.
  int get contextLength => _contextLength;

  /// Sections cut from the context for length.
  int get elidedCount => _elided;

  /// Sections left out because AI is off for them.
  int get excludedCount => _excluded;

  /// The model the far end reported.
  String? get model => _model;

  /// The tools the far end offered.
  List<String> get tools => _tools;

  @override
  WebworkAiTrailEntryKind get kind => WebworkAiTrailEntryKind.run;

  @override
  String get plainText => [
        '${task.name} via $transportId'
            '${_model == null ? '' : ' ($_model)'} — ${at.toIso8601String()}',
        if (_instruction != null) 'User: $_instruction',
        if (_contextSectionIds.isNotEmpty || _contextLength > 0)
          'Context: ${_contextSectionIds.length} section(s), '
              '$_contextLength characters',
      ].join('\n');
}

/// The model's thinking, deltas joined.
final class WebworkAiTrailThinkingEntry extends WebworkAiTrailEntry {
  final StringBuffer _text = StringBuffer();

  WebworkAiTrailThinkingEntry._(super.sessionId, super.runId, super.at);

  String get text => _text.toString();

  @override
  WebworkAiTrailEntryKind get kind => WebworkAiTrailEntryKind.thinking;

  @override
  String get plainText => 'Thinking:\n$text';
}

/// The model's answer text, deltas joined.
final class WebworkAiTrailTextEntry extends WebworkAiTrailEntry {
  final StringBuffer _text = StringBuffer();

  WebworkAiTrailTextEntry._(super.sessionId, super.runId, super.at);

  String get text => _text.toString();

  @override
  WebworkAiTrailEntryKind get kind => WebworkAiTrailEntryKind.text;

  @override
  String get plainText => text;
}

/// Where a tool call is.
enum WebworkAiToolStatus {
  /// No result yet.
  running,

  /// The tool answered.
  done,

  /// The tool answered with an error.
  failed,
}

/// A tool call and, once it arrived, its result.
final class WebworkAiTrailToolEntry extends WebworkAiTrailEntry {
  final String callId;
  final String name;
  final Map<String, Object?> arguments;
  WebworkAiToolResult? _result;

  WebworkAiTrailToolEntry._(
    super.sessionId,
    super.runId,
    super.at, {
    required this.callId,
    required this.name,
    required this.arguments,
  });

  /// The result, or null while the call is running.
  WebworkAiToolResult? get result => _result;

  WebworkAiToolStatus get status => switch (_result) {
        null => WebworkAiToolStatus.running,
        WebworkAiToolResult(isError: true) => WebworkAiToolStatus.failed,
        _ => WebworkAiToolStatus.done,
      };

  /// The arguments as indented JSON; a value JSON cannot hold is its text.
  String get argumentsJson => const JsonEncoder.withIndent('  ', _jsonText)
      .convert(arguments);

  static Object? _jsonText(Object? value) => value.toString();

  @override
  WebworkAiTrailEntryKind get kind => WebworkAiTrailEntryKind.tool;

  @override
  String get plainText => [
        'Tool $name $argumentsJson',
        switch (_result) {
          null => '(running)',
          final r => '${r.isError ? 'Error' : 'Result'}: ${r.text}',
        },
      ].join('\n');
}

/// What a notice entry reports.
enum WebworkAiTrailNoticeKind { session, retry, stall, notice, error }

/// A line between the blocks: a retry, a stall, a notice, an error, or a
/// session opening or closing.
final class WebworkAiTrailNoticeEntry extends WebworkAiTrailEntry {
  final WebworkAiTrailNoticeKind noticeKind;
  final String message;

  /// Whether the line reports a failure, which a view shows in the error
  /// colour.
  final bool isError;

  WebworkAiTrailNoticeEntry._(
    super.sessionId,
    super.runId,
    super.at, {
    required this.noticeKind,
    required this.message,
    this.isError = false,
  });

  @override
  WebworkAiTrailEntryKind get kind => WebworkAiTrailEntryKind.notice;

  @override
  String get plainText => message;
}

/// A run's last line: its outcome, how long it took, and what it cost.
final class WebworkAiTrailSummaryEntry extends WebworkAiTrailEntry {
  final WebworkAiRunOutcome outcome;
  final Duration duration;
  final int toolCalls;
  final int? rounds;

  /// The model, from the far end's start.
  final String? model;

  /// The run's usage, when the far end reported one.
  final WebworkAiUsage? usage;

  WebworkAiTrailSummaryEntry._(
    super.sessionId,
    super.runId,
    super.at, {
    required this.outcome,
    required this.duration,
    required this.toolCalls,
    required this.rounds,
    required this.model,
    required this.usage,
  });

  @override
  WebworkAiTrailEntryKind get kind => WebworkAiTrailEntryKind.summary;

  /// The summary as one line: `completed · 1.2 s · 2 tool calls · …`.
  String get line {
    final u = usage;
    final seconds = (duration.inMilliseconds / 1000).toStringAsFixed(1);
    return [
      outcome.name,
      '$seconds s',
      '$toolCalls tool call${toolCalls == 1 ? '' : 's'}',
      if (rounds != null) '$rounds round${rounds == 1 ? '' : 's'}',
      ?model,
      if (u?.inputTokens != null) '${u!.inputTokens} in',
      if (u?.outputTokens != null) '${u!.outputTokens} out',
      if (u?.cacheReadTokens case final read? when read > 0) '$read cached',
      if (u?.costUsd != null) '\$${u!.costUsd!.toStringAsFixed(4)}',
    ].join(' · ');
  }

  @override
  String get plainText => line;
}

/// The words for a silence of [silence].
String _seconds(Duration silence) =>
    '${(silence.inMilliseconds / 1000).toStringAsFixed(0)} s';

/// Folds [records] into entries, in the order their first record arrived.
///
/// Records from several sessions may be interleaved (the trail view's **All**
/// tab): each run's blocks are continued across the interleaving, so a text
/// block holds one run's text however another session's records arrived
/// between its deltas.
List<WebworkAiTrailEntry> webworkAiTrailEntries(
  Iterable<WebworkAiTrailRecord> records,
) {
  final entries = <WebworkAiTrailEntry>[];
  // Per run: the header, the block still being continued, the tool calls by
  // id, the usage reported so far.
  final headers = <String, WebworkAiTrailRunEntry>{};
  final open = <String, WebworkAiTrailEntry>{};
  final calls = <String, WebworkAiTrailToolEntry>{};
  final usage = <String, WebworkAiUsage>{};

  String key(WebworkAiTrailRecord r) => '${r.sessionId}\u0000${r.runId}';

  WebworkAiTrailRunEntry header(WebworkAiTrailRecord r, {
    WebworkAiTask task = WebworkAiTask.generate,
    String transportId = '',
  }) =>
      headers.putIfAbsent(key(r), () {
        final entry = WebworkAiTrailRunEntry._(
          r.sessionId,
          r.runId,
          r.at,
          task: task,
          transportId: transportId,
        );
        entries.add(entry);
        return entry;
      });

  void add(WebworkAiTrailRecord r, WebworkAiTrailEntry entry) {
    open.remove(key(r));
    entries.add(entry);
  }

  void notice(
    WebworkAiTrailRecord r,
    WebworkAiTrailNoticeKind kind,
    String message, {
    bool isError = false,
  }) =>
      add(
        r,
        WebworkAiTrailNoticeEntry._(
          r.sessionId,
          r.runId,
          r.at,
          noticeKind: kind,
          message: message,
          isError: isError,
        ),
      );

  for (final r in records) {
    switch (r.event) {
      case WebworkAiSessionOpened(:final sessionKind):
        notice(r, WebworkAiTrailNoticeKind.session,
            'Session ${r.sessionId} opened (${sessionKind.name}).');
      case WebworkAiSessionClosed(:final reason, :final message):
        final failed = reason == WebworkAiSessionCloseReason.failed;
        notice(
          r,
          WebworkAiTrailNoticeKind.session,
          'Session ${r.sessionId} ${failed ? 'failed' : 'closed'}'
          '${message == null ? '' : ': $message'}.',
          isError: failed,
        );
      case WebworkAiRunStarted(:final task, :final transportId):
        open.remove(key(r));
        header(r, task: task, transportId: transportId);
      case final WebworkAiUserPrompt prompt:
        header(r)
          .._instruction = prompt.instruction
          .._contextSectionIds = prompt.contextSectionIds
          .._contextLength = prompt.contextLength
          .._elided = prompt.elidedCount
          .._excluded = prompt.excludedCount;
      case WebworkAiSystemInit(:final model, :final tools):
        header(r)
          .._model = model
          .._tools = tools;
      case WebworkAiThinkingDelta(:final text):
        final current = open[key(r)];
        if (current is WebworkAiTrailThinkingEntry) {
          current._text.write(text);
        } else {
          final block = WebworkAiTrailThinkingEntry._(r.sessionId, r.runId, r.at)
            .._text.write(text);
          entries.add(block);
          open[key(r)] = block;
        }
      case WebworkAiTextDelta(:final text):
        final current = open[key(r)];
        if (current is WebworkAiTrailTextEntry) {
          current._text.write(text);
        } else {
          final block = WebworkAiTrailTextEntry._(r.sessionId, r.runId, r.at)
            .._text.write(text);
          entries.add(block);
          open[key(r)] = block;
        }
      case WebworkAiToolCall(:final callId, :final name, :final arguments):
        final call = WebworkAiTrailToolEntry._(
          r.sessionId,
          r.runId,
          r.at,
          callId: callId,
          name: name,
          arguments: arguments,
        );
        calls['${key(r)}\u0000$callId'] = call;
        add(r, call);
      case final WebworkAiToolResult result:
        final call = calls['${key(r)}\u0000${result.callId}'];
        if (call == null) {
          // A result whose call this trail does not hold — its run was trimmed
          // to the newest runs mid-way. Shown, not dropped.
          final orphan = WebworkAiTrailToolEntry._(
            r.sessionId,
            r.runId,
            r.at,
            callId: result.callId,
            name: '(unknown tool)',
            arguments: const {},
          ).._result = result;
          add(r, orphan);
        } else {
          call._result = result;
          open.remove(key(r));
        }
      case WebworkAiRetry(:final attempt, :final delay, :final cause):
        notice(
          r,
          WebworkAiTrailNoticeKind.retry,
          'Retrying'
          '${attempt == null ? '' : ' (attempt $attempt)'}'
          '${delay == null ? '' : ' in ${_seconds(delay)}'}'
          '${cause == null ? '' : ': $cause'}.',
        );
      case WebworkAiStall(:final silence):
        notice(r, WebworkAiTrailNoticeKind.stall,
            'Nothing arrived for ${_seconds(silence)}; the run was abandoned.',
            isError: true);
      case WebworkAiTrailNotice(:final message):
        notice(r, WebworkAiTrailNoticeKind.notice, message);
      case WebworkAiRunError(:final message):
        notice(r, WebworkAiTrailNoticeKind.error, message, isError: true);
      case final WebworkAiUsage reported:
        usage[key(r)] = reported;
      case WebworkAiRunEnded(
          :final outcome,
          :final duration,
          :final toolCalls,
          :final rounds,
        ):
        add(
          r,
          WebworkAiTrailSummaryEntry._(
            r.sessionId,
            r.runId,
            r.at,
            outcome: outcome,
            duration: duration,
            toolCalls: toolCalls,
            rounds: rounds,
            model: headers[key(r)]?.model,
            usage: usage[key(r)],
          ),
        );
    }
  }
  return entries;
}
