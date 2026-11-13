/// Webwork's Tom Forge adapter (D12).
///
/// The adapter lives here, on the Webwork side, because it depends on
/// `tom_forge_ui` *and* `tom_webwork_ui`: the arrow runs `Webwork -> Forge` and
/// never back — Forge is the platform and Webwork an application composed into
/// it (D12 §8).
library;

export 'src/forge_context_target.dart';
export 'src/forge_diagnostics.dart';
export 'src/forge_shell_actions.dart';
export 'src/forge_webwork_editor.dart';
export 'src/webwork_application.dart';
export 'src/webwork_forge_module.dart';
