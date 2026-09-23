import 'dart:async';

import '../model/document.dart';
import 'cancellation.dart';
import 'script_output.dart';
import 'script_permissions.dart';
import 'script_run_record.dart';

/// A program, plus enough identity to cache and audit it (D32 §4.2).
///
/// [id] is the D33 `script` section's UUID when the source came from one, and
/// null for a program the host synthesized. [sourceHash] is what the §6.1 AST
/// cache and the §7.6 audit record key on — the record identifies *which*
/// program without storing the program.
class WebworkScriptSource {
  final String source;
  final String? sectionId;

  /// Content hash of [source], or **null when the caller cannot compute one**.
  ///
  /// Core is deliberately free of a crypto dependency, so the one
  /// implementation lives in the host's package — which means the shell, which
  /// may not name that package (S26), has no way to fill this in. Null is
  /// therefore a real answer rather than an omission: the host computes the
  /// hash and puts it on the record, so §7.6 identifies the program either way.
  ///
  /// A caller that already has the hash still supplies it, which is what keeps
  /// a run's record and any future §6.1 cache key the same string for the same
  /// program.
  final String? sourceHash;

  /// The top-level function to invoke. `main` unless a caller says otherwise.
  final String entryPoint;

  const WebworkScriptSource({
    required this.source,
    this.sourceHash,
    this.sectionId,
    this.entryPoint = 'main',
  });
}

/// What a run is asked to do, in one value (D32 §4.1).
///
/// Bundled rather than passed as eight parameters because the host resolves
/// permissions from three of them at once, and a signature that let a caller
/// supply the profile without the settings would make the ceiling silently
/// wider than D3 §1.2 says it is.
class WebworkScriptRun {
  /// The document the run reads and writes. The run is scoped to exactly one.
  final WebworkDocument document;

  /// How [document] names itself to the D35 agents corpus, when the caller has
  /// a locator. A `WebworkDocument` carries none — it is a model, and where it
  /// came from is the lifecycle's business — so the one caller that knows
  /// states it here rather than the model growing a field for one consumer.
  final String? documentLocator;

  final WebworkScriptSource source;

  /// Which capability profile the caller is running under. `full` for a user
  /// running a D33 section; `agent` for anything reached through D35 — the
  /// distinction that blocks agent → script → agent recursion.
  final ScriptProfile profile;

  /// The D3 §1.2 `scripting` settings group, already decoded. Together with the
  /// built-in defaults this is the **ceiling**; the document narrows it further.
  final ScriptingPermissionSet settings;

  /// Positional arguments handed to the entry point.
  final List<Object?> arguments;

  /// A cancellation the caller can trip. The host installs the resolved
  /// timeout on top of it, so a run stops at whichever comes first.
  final WebworkCancellationToken cancellation;

  /// Where a line of the run's output goes **as it happens** (D33 §5.4).
  ///
  /// A sink supplied with the run rather than a `Stream` handed back by it, for
  /// one reason that decides it: a stream obtained after `run()` returns has
  /// already missed whatever the program printed first, and the first line is
  /// the one a debugging session is usually about. It is also the shape this
  /// port already uses for the other thing a caller needs *during* a run —
  /// [cancellation] is passed in too.
  ///
  /// Null when the caller does not want the lines live; the settled transcript
  /// is on the result either way.
  final void Function(WebworkScriptOutput line)? onOutput;

  WebworkScriptRun({
    required this.document,
    required this.source,
    this.documentLocator,
    this.profile = ScriptProfile.full,
    this.settings = ScriptingPermissionSet.empty,
    this.arguments = const [],
    this.onOutput,
    WebworkCancellationToken? cancellation,
  }) : cancellation = cancellation ?? WebworkCancellationToken.none;
}

/// Where a run went wrong (D32 §6.4).
class WebworkScriptError {
  final String message;

  /// Line in the script's own source, when the interpreter reported one.
  final int? line;

  /// The interpreter's exception type name, for a diagnostic that wants to
  /// distinguish a syntax error from a runtime one without parsing prose.
  final String? kind;

  const WebworkScriptError(this.message, {this.line, this.kind});

  Map<String, Object?> toDiagnostics() => {
        'message': message,
        if (line != null) 'line': line,
        if (kind != null) 'kind': kind,
      };

  @override
  String toString() =>
      line == null ? message : '$message (line $line)';
}

/// The outcome of a run (D32 §4.5).
///
/// A failure is a **value**, not a throw: §3.3 rule 4 requires it, and the
/// reason is that a caller has to be able to report a failed run without
/// discovering that its own error handling now owns the rollback decision. The
/// rollback already happened, inside the group, before this value existed.
class WebworkScriptResult {
  final ScriptRunRecord record;

  /// What the entry point returned, when it returned normally. Primitives and
  /// collections of primitives only — anything richer would be a handle into a
  /// replica that no longer exists.
  final Object? value;

  final WebworkScriptError? error;

  /// What the run printed (D33 §5.4), bounded.
  ///
  /// On the **result** and deliberately not on the record: the record is what
  /// `webworkLogScriptRun` writes to the D3 §7 log, and §7.1 logs locators and
  /// never contents. A transcript is content — it is whatever the program chose
  /// to say — so putting it on the record would put document text in a log file
  /// by the shortest possible route.
  final WebworkScriptTranscript output;

  const WebworkScriptResult({
    required this.record,
    this.value,
    this.error,
    this.output = WebworkScriptTranscript.empty,
  });

  ScriptRunStatus get status => record.status;
  bool get ok => record.status == ScriptRunStatus.ok;

  Map<String, Object?> toDiagnostics() => {
        ...record.toDiagnostics(),
        if (error != null) 'error': error!.toDiagnostics(),
      };
}

/// A static check of a program, without running it (D32 §4.5).
class WebworkScriptAnalysis {
  final List<WebworkScriptError> errors;

  const WebworkScriptAnalysis(this.errors);

  static const clean = WebworkScriptAnalysis([]);

  bool get ok => errors.isEmpty;
}

/// The seam S30 port: something that can run a Webwork script.
///
/// Core **declares** this and never reaches an interpreter — the arc §5 rule 4
/// confinement that `tool/package_seams.dart` enforces at source level, not
/// just at the pubspec. The implementation lives in `tom_webwork_scripts`.
///
/// [isAvailable] is a plain field read, for the same reason D13's AI gate is:
/// the D32 §1.2 affordance is consulted on every rebuild, and a gate that costs
/// a probe is a gate nobody may ask.
abstract interface class WebworkScriptHost {
  /// Whether a script can run at all in this build. False means no host is
  /// linked, and §1.2 says the affordance is hidden rather than disabled.
  bool get isAvailable;

  /// Runs [run] to completion, or to its deadline.
  ///
  /// Never throws for a script's own failure — see [WebworkScriptResult].
  Future<WebworkScriptResult> run(WebworkScriptRun run);

  /// Checks [source] without running it.
  Future<WebworkScriptAnalysis> analyze(WebworkScriptSource source);
}

/// The host a build without an interpreter gets (D32 §1.2).
///
/// It exists so that "no scripting in this build" is a value a caller can hold
/// rather than a null it must test for, and so that the [ScriptRunStatus]
/// `unavailable` branch has exactly one producer. A record with that status is
/// a wiring bug — the affordance should have been hidden — so the run it
/// describes is one nobody should have been able to ask for.
class WebworkUnavailableScriptHost implements WebworkScriptHost {
  const WebworkUnavailableScriptHost();

  @override
  bool get isAvailable => false;

  @override
  Future<WebworkScriptResult> run(WebworkScriptRun run) async {
    final resolution = resolveScriptPermissions(
      profile: run.profile,
      settings: run.settings,
      document: run.document.scriptingPermissions,
    );
    return WebworkScriptResult(
      record: ScriptRunRecord.fromResolution(
        resolution,
        runId: 'unavailable',
        startedAt: DateTime.now().toUtc(),
        // Empty rather than computed: this host links no interpreter and no
        // crypto, and it ran nothing — there is no program to identify. D32
        // §1.2 calls a record with this status a wiring bug, since the
        // affordance should have been hidden.
        sourceHash: run.source.sourceHash ?? '',
        status: ScriptRunStatus.unavailable,
        elapsed: Duration.zero,
        sectionId: run.source.sectionId,
        failureReason: 'No script host is linked into this build.',
      ),
      error: const WebworkScriptError(
        'No script host is linked into this build.',
        kind: 'unavailable',
      ),
    );
  }

  @override
  Future<WebworkScriptAnalysis> analyze(WebworkScriptSource source) async =>
      const WebworkScriptAnalysis([
        WebworkScriptError(
          'No script host is linked into this build.',
          kind: 'unavailable',
        ),
      ]);
}
