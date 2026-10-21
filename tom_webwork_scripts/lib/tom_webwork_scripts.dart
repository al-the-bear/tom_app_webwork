/// The D32 §4.1 `ScriptHost`, implemented over the D4rt interpreter.
///
/// This package is **the one place in the product that may name an
/// interpreter** (arc §5 rule 4). `tom_webwork_core` declares the port and
/// depends on neither `tom_d4rt` nor `dcli`; `tool/package_seams.dart` fails the
/// build, at source level rather than at the pubspec, if that ever stops being
/// true.
///
/// What a run gets is a [ScriptPermissions] resolved once per run from three
/// layers (built-in defaults ∧ D3 §1.2 settings ∧ D1 §5.7 document
/// preferences), and **it is not a sandbox** (D-D32-5): the resolved set is a
/// bridge-registration set plus two behavioural flags and a deadline. A script
/// under any set still reaches `dart:io`, which the host grants to every
/// interpreter (`webworkGrantScriptPermissions`). Withholding `dcliBridges` removes an
/// ergonomic path, not a capability — nothing here, and no message derived from
/// it, may describe a preference as containing a script.
///
/// License: GPL-3.0-or-later.
library;

export 'src/d4rt_formula_backend.dart';
export 'src/d4rt_script_host.dart';
export 'src/script_bridges.dart'
    show
        WebworkScriptAgentToolbox,
        WebworkScriptRunScope,
        registerWebworkScriptBridges,
        webworkAgentBridges,
        webworkAgentsLibrary,
        webworkDcliLibrary,
        webworkDomBridges,
        webworkScriptLibrary;
export 'src/script_worker.dart'
    show
        WebworkScriptChannel,
        WebworkScriptPayload,
        WebworkScriptWorkerDelegate,
        webworkScriptWorkerDelegate;
