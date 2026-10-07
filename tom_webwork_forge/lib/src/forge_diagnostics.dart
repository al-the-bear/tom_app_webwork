import 'package:tom_forge_core/tom_forge_core.dart'
    show
        DiagnosticCategory,
        ForgeDiagnostic,
        ForgeDiagnosticCollection,
        ForgeSeverity,
        ForgeTextRange;
import 'package:flutter/foundation.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

/// D12 §6: Webwork's D3 §7 diagnostics, surfaced in Forge's Problems panel.
///
/// A binding of the existing port, not a mechanism: the module hands this to
/// every document state it creates, exactly as a standalone root hands its
/// rolling file. Errors and warnings reach the panel; info and debug are the
/// log's business and would drown it.
///
/// The Problems panel groups by file, so a finding is filed under the document
/// its fields name (`locator`) and otherwise under one `webwork:` entry. What is
/// shown is the operation and the event's fields — the same redacted map a
/// file sink writes, so the panel shows nothing the log would not.
class WebworkForgeDiagnostics implements WebworkDiagnostics {
  WebworkForgeDiagnostics(this.collection, {this.perDocument = 50});

  final ForgeDiagnosticCollection collection;

  /// The newest findings kept per document; the panel is a view of what is
  /// wrong now, not a history.
  final int perDocument;

  /// Where a finding with no document goes.
  @visibleForTesting
  static final Uri workspaceUri = Uri.parse('webwork:workspace');

  final Map<Uri, List<ForgeDiagnostic>> _byUri = {};

  @override
  void log(WebworkDiagnosticEvent event) {
    final severity = switch (event.level) {
      WebworkDiagnosticLevel.error => ForgeSeverity.error,
      WebworkDiagnosticLevel.warn => ForgeSeverity.warning,
      WebworkDiagnosticLevel.info || WebworkDiagnosticLevel.debug => null,
    };
    if (severity == null) return;
    final uri = _uriOf(event.fields['locator']);
    final list = _byUri.putIfAbsent(uri, () => []);
    list.add(ForgeDiagnostic(
      uri: uri,
      range: const ForgeTextRange.empty(),
      message: _message(event),
      severity: severity,
      source: 'webwork',
      code: event.operation,
      category: DiagnosticCategory.system,
    ));
    if (list.length > perDocument) list.removeAt(0);
    collection.set(uri, List.unmodifiable(list));
  }

  static Uri _uriOf(Object? locator) {
    if (locator is! String || locator.isEmpty) return workspaceUri;
    return locator.contains('://') || locator.startsWith('mem:')
        ? Uri.parse(locator)
        : Uri.file(locator);
  }

  static String _message(WebworkDiagnosticEvent event) {
    final details = [
      for (final entry in event.fields.entries)
        if (entry.key != 'locator') '${entry.key}: ${entry.value}',
    ];
    return details.isEmpty
        ? event.operation
        : '${event.operation} (${details.join(', ')})';
  }
}
