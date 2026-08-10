/// The D32 §6.2 worker isolate: what runs on the far side of the port.
///
/// ## Why a replica, and not marshalled calls
///
/// §6.2 describes the DOM as marshalled across the isolate boundary. Taken
/// literally that means a blocking call per DOM access — and it is not
/// implementable, for one hard reason: `D4rt.execute` is **synchronous**, and
/// Dart offers no synchronous cross-isolate call. A script's `document.root`
/// cannot await anything.
///
/// So the boundary is crossed once, in each direction, rather than per access:
///
/// * **Reads** are local. The worker rebuilds a [WebworkDocument] replica from
///   a primitives snapshot (a live document is unsendable — it owns a broadcast
///   `StreamController`) and the DOM reads it directly. A script therefore sees
///   its own writes, which is the property that matters and the one a
///   write-only channel would lose.
/// * **Writes** are values. Each becomes a [WebworkDomCommand], applied to the
///   replica first and then streamed to the owner, who applies it through the
///   D2 §2.3 mutation API. `SendPort` preserves order, so the owner replays the
///   writes in the order the script made them — which is exactly what D2 §8.2
///   promises about the change stream.
///
/// The consequence worth stating plainly: the owner's document trails the
/// worker's replica by the port's latency. Nothing reads the owner's document
/// during a run — the run *is* the editor's operation — and a run that fails
/// mid-stream rolls back whatever had landed, newest-first, which is what
/// D32 §3.1 requires of a partially-applied run either way.
library;

import 'dart:isolate';

import 'package:tom_d4rt/d4rt.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import 'script_bridges.dart';

/// Message tags on the worker → owner port. Strings rather than an enum because
/// the value crosses an isolate boundary and an enum would have to be encoded
/// anyway; naming them here keeps the two ends from drifting.
abstract final class WebworkScriptMessage {
  /// One DOM write, as `WebworkDomCommand.toMap()`.
  static const command = 'command';

  /// The run finished. Payload: `{status, value, error}`.
  static const done = 'done';
}

/// Everything the worker needs, as sendable primitives.
///
/// A class rather than a bare map so the two ends share one spelling of every
/// key; it encodes to a map at the port because that is what a port carries.
class WebworkScriptRequest {
  final Map<String, Object?> snapshot;
  final String source;
  final String entryPoint;
  final List<Object?> arguments;
  final bool dcliBridges;
  final int budget;

  const WebworkScriptRequest({
    required this.snapshot,
    required this.source,
    required this.entryPoint,
    required this.arguments,
    required this.dcliBridges,
    required this.budget,
  });

  Map<String, Object?> toMap() => {
        'snapshot': snapshot,
        'source': source,
        'entryPoint': entryPoint,
        'arguments': arguments,
        'dcliBridges': dcliBridges,
        'budget': budget,
      };

  static WebworkScriptRequest fromMap(Map<Object?, Object?> map) =>
      WebworkScriptRequest(
        snapshot: Map<String, Object?>.from(map['snapshot']! as Map),
        source: map['source']! as String,
        entryPoint: map['entryPoint']! as String,
        arguments: List<Object?>.from(map['arguments']! as List),
        dcliBridges: map['dcliBridges']! as bool,
        budget: map['budget']! as int,
      );
}

/// The isolate entry point.
///
/// Top-level and public because `Isolate.spawn` requires a top-level or static
/// function, and because the tests run it in-process to exercise the body
/// without a spawn.
void webworkScriptWorkerMain(List<Object?> payload) {
  final port = payload[0]! as SendPort;
  final request = WebworkScriptRequest.fromMap(payload[1]! as Map);
  runWebworkScriptWorker(request, (message) => port.send(message));
}

/// The worker body, with the port abstracted to a plain callback.
///
/// Separated from [webworkScriptWorkerMain] so a test can drive it without an
/// isolate: the interesting behaviour (bridge gating, replica-then-forward
/// ordering, error shape) is all here, and none of it is about isolates.
void runWebworkScriptWorker(
  WebworkScriptRequest request,
  void Function(List<Object?> message) send,
) {
  Object? value;
  Map<String, Object?>? error;
  var status = ScriptRunStatus.ok;

  try {
    final replica = webworkDecodeDocumentSnapshot(request.snapshot);
    final sink = WebworkReplicaDomSink(
      replica,
      (command) => send([WebworkScriptMessage.command, command.toMap()]),
      budget: request.budget,
    );
    final dom = WebworkDom(replica, sink);

    final interpreter = D4rt();
    registerWebworkScriptBridges(
      interpreter,
      dom,
      // Only the one flag the worker can act on. The rest of the resolved set
      // is enforced where it applies — `timeout` by the owner's deadline (a
      // process cannot reliably stop itself), `allowSave` at the save call,
      // `agentsApi` by the D35 bridge set — so passing the whole record here
      // would suggest this function honours things it does not.
      ScriptPermissions(
        dcliBridges: request.dcliBridges,
        agentsApi: false,
        allowSave: false,
        timeout: Duration.zero,
      ),
    );

    value = _sendableValue(interpreter.execute(
      source: request.source,
      name: request.entryPoint,
      positionalArgs: request.arguments,
    ));
  } on WebworkDomBudgetException catch (e) {
    status = ScriptRunStatus.failed;
    error = {'message': e.toString(), 'kind': 'budget'};
  } catch (e, stack) {
    status = ScriptRunStatus.failed;
    error = _errorMap(e, stack);
  }

  send([
    WebworkScriptMessage.done,
    {
      'status': status.name,
      'value': value,
      'error': ?error,
    },
  ]);
}

/// Turns whatever a script returned into something a port can carry.
///
/// A script may return an interpreted instance, a bridged handle, or a closure —
/// none of which are sendable, and none of which mean anything on the far side
/// even if they were. Primitives and collections of primitives pass through;
/// everything else is reduced to its `toString()`, which is what a caller can
/// actually use.
Object? _sendableValue(Object? value) {
  if (value == null || value is num || value is bool || value is String) {
    return value;
  }
  if (value is List) return [for (final entry in value) _sendableValue(entry)];
  if (value is Map) {
    return {
      for (final entry in value.entries)
        entry.key.toString(): _sendableValue(entry.value),
    };
  }
  return value.toString();
}

/// The §6.4 error shape: a message, a kind, and a line when one can be found.
Map<String, Object?> _errorMap(Object error, StackTrace stack) {
  final message = error.toString();
  return {
    'message': message,
    'kind': error.runtimeType.toString(),
    'line': ?_lineOf(message),
  };
}

/// Best-effort line extraction from a d4rt diagnostic.
///
/// Best-effort on purpose: d4rt's messages carry a line for parse and runtime
/// errors but not for every failure, and a fabricated line is worse than none —
/// §6.4 asks the error to *point at* the script, and pointing at the wrong place
/// is not a lesser version of that.
int? _lineOf(String message) {
  final match = RegExp(r'[Ll]ine[: ]\s*(\d+)').firstMatch(message);
  if (match == null) return null;
  return int.tryParse(match.group(1)!);
}
