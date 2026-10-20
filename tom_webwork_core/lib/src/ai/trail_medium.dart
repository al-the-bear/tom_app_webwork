/// Where Webwork's AI trail files go, and where the writer's failures are
/// reported (D13 §12.6).
///
/// `tom_core_llm`'s trail writer knows a file only as something it reads and
/// writes by name, and a failure only as an operation and its fields. Webwork
/// gives it a [TomBundleMedium] — the directory the trail directory setting
/// names, or a quest folder — and its D3 §7 diagnostics port, through these two
/// adapters.
library;

import 'package:tom_basics/diagnostics.dart';
import 'package:tom_core_llm/tom_core_llm.dart';
import 'package:tom_core_storage/tom_core_storage.dart';

/// A trail file medium over [medium].
final class WebworkBundleTrailMedium implements LlmTrailMedium {
  final TomBundleMedium medium;

  const WebworkBundleTrailMedium(this.medium);

  @override
  Future<String> readString(String name) => medium.readString(name);

  @override
  Future<void> writeString(String name, String text) =>
      medium.writeString(name, text);
}

/// The writer's failure reports, as warnings on [diagnostics].
LlmTrailLog webworkTrailLog(TomDiagnostics diagnostics) =>
    (operation, fields) => diagnostics.log(
      TomDiagnosticEvent(
        operation: operation,
        level: TomDiagnosticLevel.warn,
        fields: fields,
      ),
    );
