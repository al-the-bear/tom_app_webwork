/// D33 §3's analyzer-backed script editor, as both composition roots mount it.
///
/// The shell declares the seam (`WebworkScriptSourceEditor`) and never names
/// `tom_dart_editor`; this is where it is named, once, for both roots — which
/// is why it lives in the package they share rather than in each of them.
/// Whether the editor is supplied at all is each root's start-up decision,
/// made by [openWebworkDartScriptEditor] over that root's own summary scope:
/// Flutter asset keys are package-relative, so each root carries its bundles
/// and the generated helper that registers them. Where the editor is not
/// supplied, every `script` section keeps the §3.7 plain editor, which D33 is
/// explicit is "part of C9, not an outage".
library;

import 'package:flutter/material.dart';
import 'package:tom_dart_editor/tom_dart_editor.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

/// The D33 §3.2 scope id every root's `buildkit.yaml` declares.
const webworkScriptEditorScope = 'webwork-script';

/// The scope's implicit imports, as every root's `buildkit.yaml` declares
/// them. The session's controller needs them to map an analyzer line back to
/// the author's own line; each root's scope test holds its generated helper to
/// this value and to [webworkScriptEditorScope].
const webworkScriptEditorImplicitImports = ['package:webwork/webwork.dart'];

/// What start-up found: an editor to supply, or why there is none.
typedef WebworkScriptEditorOpening = ({
  WebworkDartScriptEditor? editor,
  String? unavailableReason,
});

/// Registers the root's summary scope (D33 §3.3 — once, at start-up) and
/// proves it analyses before any section is given the editor.
///
/// [initializeScopes] is the root's generated `SummaryScopes.initialize`.
///
/// **The proof is two-sided**, because the adapter answers an empty list when
/// it is not ready — the same answer as a clean program. So one probe must
/// report an error (a name declared nowhere) and another must report none (a
/// real call on `document`, which only the stub package declares). Together
/// they show that analysis runs, runs in memory, and sees the script surface;
/// either failing falls back to §3.7 with the reason, rather than mounting an
/// editor that underlines every correct script or none of the wrong ones.
Future<WebworkScriptEditorOpening> openWebworkDartScriptEditor({
  required Future<void> Function() initializeScopes,
}) async {
  try {
    await initializeScopes();
    final probe = SummaryBackedDartAnalysisAdapter.scope(
      webworkScriptEditorScope,
    );
    final flagged = await probe.analyzeCode('void main() { declaredNowhere; }');
    if (!flagged.any((e) => e.isError)) {
      return (
        editor: null,
        unavailableReason:
            'the analyzer reported nothing for a program with '
            'an undefined name, so it is not analysing here',
      );
    }
    final clean = await probe.analyzeCode(
      "void main() { document.require('x'); }",
    );
    if (clean.any((e) => e.isError)) {
      return (
        editor: null,
        unavailableReason:
            'the webwork-script scope does not declare the '
            'script library: ${clean.firstWhere((e) => e.isError).message}',
      );
    }
    return (editor: const WebworkDartScriptEditor(), unavailableReason: null);
  } on Object catch (error) {
    return (
      editor: null,
      unavailableReason:
          'the summary scope could not be loaded (${error.runtimeType})',
    );
  }
}

/// The editor a root supplies to the shell.
final class WebworkDartScriptEditor implements WebworkScriptSourceEditor {
  const WebworkDartScriptEditor();

  @override
  WebworkScriptEditorSession open({
    required String initialSource,
    required bool readOnly,
    required ValueChanged<String> onChanged,
    required ValueChanged<List<WebworkScriptDiagnostic>> onDiagnostics,
    required VoidCallback onUnavailable,
  }) => _Session(
    DartCodeController(
      initialCode: initialSource,
      // The scope's, so the controller's line offset matches the one the
      // analysis was run with and a diagnostic lands on its own line.
      implicitImports: webworkScriptEditorImplicitImports,
    ),
    readOnly: readOnly,
    onChanged: onChanged,
    onDiagnostics: onDiagnostics,
  );
}

final class _Session implements WebworkScriptEditorSession {
  _Session(
    this._controller, {
    required this.readOnly,
    required this.onChanged,
    required this.onDiagnostics,
  });

  final DartCodeController _controller;
  final bool readOnly;
  final ValueChanged<String> onChanged;
  final ValueChanged<List<WebworkScriptDiagnostic>> onDiagnostics;

  @override
  Widget build(BuildContext context) => SummaryBackedDartCodeEditor(
    controller: _controller,
    scope: webworkScriptEditorScope,
    readOnly: readOnly,
    // Every edit, straight through: the section body writes it into the
    // document at once (no debounce on the write), and the editor
    // debounces only its own analysis.
    onChanged: onChanged,
    onErrorsChanged: (errors) => onDiagnostics([
      for (final e in errors)
        WebworkScriptDiagnostic(
          line: e.line,
          column: e.column,
          message: e.message,
          severity: e.severity,
        ),
    ]),
    onErrorTap: (e) => _controller.revealLine(e.line),
  );

  @override
  void replaceSource(String source) {
    if (_controller.userCode != source) _controller.replaceCode(source);
  }

  @override
  void revealLine(int line, int column) => _controller.revealLine(line);

  @override
  void dispose() => _controller.dispose();
}
