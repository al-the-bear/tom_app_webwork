import 'dart:async';

/// Raised inside a run that observed its own cancellation (D32 §6.2).
///
/// It is an ordinary exception rather than an `Error` because a script run's
/// failure path is the D2 §7 group rollback, and `runGroup` rolls back on any
/// throw. Making it an `Error` would only invite a `catch (e)` somewhere to
/// treat it as a bug and swallow it.
class WebworkScriptCancelledException implements Exception {
  /// Why the run was cancelled — a timeout, a user action, a closing document.
  final String reason;

  const WebworkScriptCancelledException(this.reason);

  @override
  String toString() => 'WebworkScriptCancelledException: $reason';
}

/// The read side of a cancellation, handed to whatever is being cancelled
/// (D32 §6.2).
///
/// A token is deliberately **not** the thing that cancels: a run that could
/// cancel itself is a run whose deadline is advisory. The write side is
/// [WebworkCancellationSource], which the host keeps.
///
/// Cancellation is one-way and latching. Once cancelled, [isCancelled] stays
/// true and [reason] keeps the first reason, because the second cause of a stop
/// is not interesting and overwriting the first loses the one that mattered.
class WebworkCancellationToken {
  WebworkCancellationToken._();

  /// A token that is never cancelled — the right default for a caller that has
  /// no deadline to impose, and cheaper than making every parameter nullable.
  static final WebworkCancellationToken none = WebworkCancellationToken._();

  bool get isCancelled => _reason != null;

  /// The first reason given, or null while the token is live.
  String? get reason => _reason;
  String? _reason;

  final Completer<String> _completer = Completer<String>();

  /// Completes with the reason when cancellation happens. Never completes for
  /// [none].
  Future<String> get whenCancelled => _completer.future;

  /// Throws [WebworkScriptCancelledException] when this token has been
  /// cancelled — the cooperative check a long-running step makes.
  void throwIfCancelled() {
    final reason = _reason;
    if (reason != null) throw WebworkScriptCancelledException(reason);
  }

  void _cancel(String reason) {
    if (_reason != null) return;
    _reason = reason;
    if (!_completer.isCompleted) _completer.complete(reason);
  }
}

/// The write side of a cancellation (D32 §6.2).
///
/// The host holds the source and hands the [token] out, so the authority to
/// stop a run stays with whatever imposed the deadline.
class WebworkCancellationSource {
  final WebworkCancellationToken token = WebworkCancellationToken._();

  /// Cancels the run. Idempotent, and the first [reason] wins.
  void cancel([String reason = 'cancelled']) => token._cancel(reason);

  bool get isCancelled => token.isCancelled;
}
