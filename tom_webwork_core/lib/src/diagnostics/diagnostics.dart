/// The D3 §7.1 diagnostics surface: a structured sink, and what lands in it.
///
/// A **port**, for the reason every other one in this package is a port —
/// §7.1 puts the log at a device-local rolling file whose location comes from
/// device settings, and both of those are `dart:io` facts that the default
/// entry point may not carry (seam S26; core's default barrel must still link
/// under dart2js). So core declares the sink and ships the two implementations
/// that need no platform — a ring buffer and a discard — and a root binds the
/// file backend.
///
/// ## Structured, not formatted
///
/// An event carries an operation name and a field map, never a rendered
/// sentence. §7.1's redaction rule is that secrets are *structurally* unable to
/// reach a log, and that rule only has teeth while the payload is still data: a
/// caller that hands over a pre-formatted string has already interpolated
/// whatever it had, and the sink can no longer tell a locator from a password.
/// Rendering is the backend's job and happens after the decision about what may
/// be logged has been made.
library;

/// How much the reader is meant to care (D3 §7.1).
enum WebworkDiagnosticLevel { error, warn, info, debug }

/// One structured entry.
class WebworkDiagnosticEvent {
  /// When it happened, in UTC — the log is read across machines that do not
  /// share a timezone, and a local stamp makes two hosts' lines uncomparable.
  final DateTime at;

  final WebworkDiagnosticLevel level;

  /// What was being done, in dotted form (`script.run`, `sync.commit`).
  ///
  /// A closed vocabulary is not imposed: the field exists so a reader can
  /// filter, and a registry of operation names would have to be edited by every
  /// feature that ever logs.
  final String operation;

  /// The payload. Values must be JSON-shaped; nothing here is rendered by
  /// interpolation at the call site.
  final Map<String, Object?> fields;

  WebworkDiagnosticEvent({
    required this.operation,
    required this.fields,
    this.level = WebworkDiagnosticLevel.info,
    DateTime? at,
  }) : at = (at ?? DateTime.now()).toUtc();

  Map<String, Object?> toMap() => {
    'at': at.toIso8601String(),
    'level': level.name,
    'operation': operation,
    ...fields,
  };
}

/// A finding that has to be **both shown and logged**.
///
/// §7.1's redaction rule is that secrets are structurally unable to reach a
/// log, and that rule only has teeth while the payload is still data. But some
/// findings are also addressed to a person — the D11 §4.1 both-present case is
/// one — and a person needs a sentence. Producing the sentence and then handing
/// *it* to the sink would defeat the rule; producing the sentence somewhere
/// else and the fields here would let the two drift.
///
/// So one producer emits both halves at once. [fields] is what the log keeps;
/// [message] is what the user reads; neither is derived from the other, and a
/// caller branches on [operation] or [fields], never on the rendered text.
class WebworkDiagnosticNotice {
  final WebworkDiagnosticLevel level;

  /// Dotted operation name, as [WebworkDiagnosticEvent.operation].
  final String operation;

  /// JSON-shaped payload. Carries locators, never contents (§7.1).
  final Map<String, Object?> fields;

  /// The sentence, already phrased for a person.
  final String message;

  WebworkDiagnosticNotice({
    required this.operation,
    required this.fields,
    required this.message,
    this.level = WebworkDiagnosticLevel.warn,
  });

  /// The log form. A fresh event each call, so its `at` is the moment it was
  /// recorded rather than the moment the finding was made — the two differ
  /// whenever a finding is carried across an await, which is every time one
  /// travels out of a factory.
  WebworkDiagnosticEvent get event => WebworkDiagnosticEvent(
    operation: operation,
    level: level,
    fields: fields,
  );

  @override
  String toString() => 'WebworkDiagnosticNotice($level $operation: $message)';
}

/// Where structured events go (D3 §7.1).
abstract interface class WebworkDiagnostics {
  void log(WebworkDiagnosticEvent event);
}

/// The sink a build that logs nowhere gets.
///
/// It exists so that "diagnostics are not bound in this build" is a value a
/// caller can hold rather than a null it must test before every log — the same
/// reason [WebworkUnavailableScriptHost] exists for the script host. A
/// producer with no sink would otherwise grow a null check per call site, and
/// one of them would eventually be missing.
class WebworkNullDiagnostics implements WebworkDiagnostics {
  const WebworkNullDiagnostics();

  @override
  void log(WebworkDiagnosticEvent event) {}
}

/// A bounded in-memory sink.
///
/// The default that is actually useful: a test can assert what was logged, and
/// a diagnostics panel can show the recent past without a file backend
/// existing. Bounded because an unbounded one is a leak in a long session —
/// [capacity] events are kept and the oldest are dropped.
class WebworkInMemoryDiagnostics implements WebworkDiagnostics {
  WebworkInMemoryDiagnostics({this.capacity = 500})
    : assert(capacity > 0, 'a zero-capacity sink is a null sink');

  final int capacity;
  final List<WebworkDiagnosticEvent> _events = [];

  /// Oldest first.
  List<WebworkDiagnosticEvent> get events => List.unmodifiable(_events);

  @override
  void log(WebworkDiagnosticEvent event) {
    _events.add(event);
    if (_events.length > capacity) {
      _events.removeRange(0, _events.length - capacity);
    }
  }

  void clear() => _events.clear();
}

/// A failure that can say what it is without its text (D3 §7.1).
///
/// An exception's `toString()` is prose from whoever raised it, and the log's
/// rule is that a field map carries structure only: a sidecar parse error can
/// quote the file it failed on, which is where people's comments are, and a
/// network library's message is not something this codebase wrote. A failure
/// that knows structural facts about itself — an HTTP status, which operation,
/// which section — states them here, so a log site can record them without
/// knowing the failure's type, including types it may not name.
abstract interface class WebworkStructuredFailure {
  /// Structural facts only: identifiers, codes and kinds — never a message, a
  /// body, or text a producer outside this codebase wrote.
  Map<String, Object> get diagnosticFields;
}

/// The field map a failure is logged under: its type, and whatever it says
/// about itself structurally ([WebworkStructuredFailure]). Never its text.
Map<String, Object> webworkFailureFields(Object error) => {
  'error': error.runtimeType.toString(),
  if (error is WebworkStructuredFailure) ...error.diagnosticFields,
};
