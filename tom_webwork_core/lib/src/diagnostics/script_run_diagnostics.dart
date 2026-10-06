/// Turning a finished run into a D3 §7 diagnostic line (D32 §7.6).
library;

import '../scripting/script_host_contract.dart';
import '../scripting/script_run_record.dart';
import 'diagnostics.dart';

/// The operation name every script run logs under.
const webworkScriptRunOperation = 'script.run';

/// Records one finished run.
///
/// The payload is exactly [WebworkScriptResult.toDiagnostics] — the §7.6 audit
/// field set, which is booleans, names, a hash and a duration. **The source is
/// not in it**, and that is a property of the record's shape rather than of
/// this function's care: `sourceHash` identifies *which* program ran without
/// the log ever holding the program. A script may contain anything a person
/// pasted into a document, so a log that quoted it would be a log that could
/// not be shared.
///
/// The level follows the outcome, because that is what a reader filters on: a
/// run that did what it was asked is `info`, and every other ending is an
/// `error` someone may have to explain. A narrowed run is **not** promoted —
/// the document withholding a path is a choice its author made, not a fault,
/// and logging it as one would train the reader to ignore the level.
void webworkLogScriptRun(WebworkDiagnostics sink, WebworkScriptResult result) {
  sink.log(WebworkDiagnosticEvent(
    operation: webworkScriptRunOperation,
    level: result.ok
        ? WebworkDiagnosticLevel.info
        : WebworkDiagnosticLevel.error,
    fields: result.toDiagnostics(),
  ));
}

/// Whether [event] is a script run that a document narrowed.
///
/// Reads the field the record wrote rather than re-deriving it from
/// `documentWithheld`, so the log and the panel agree by construction about
/// what "narrowed" meant for a given run.
bool webworkDiagnosticShowsNarrowing(WebworkDiagnosticEvent event) =>
    event.operation == webworkScriptRunOperation &&
    event.fields['documentNarrowed'] == true;

/// The §7.6 record fields, for a caller holding a record but no result — the
/// unavailable path, where there is nothing to report but the wiring fault.
void webworkLogScriptRunRecord(
  WebworkDiagnostics sink,
  ScriptRunRecord record,
) {
  sink.log(WebworkDiagnosticEvent(
    operation: webworkScriptRunOperation,
    level: record.status == ScriptRunStatus.ok
        ? WebworkDiagnosticLevel.info
        : WebworkDiagnosticLevel.error,
    fields: record.toDiagnostics(),
  ));
}
