import '../agents/agent_audit.dart';
import 'dart:async';

import '../model/document.dart';
import '../ops/sheet_structure.dart';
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

  /// A **tool-driven** run's own budgets (D35 §3.5, §10): at most this many
  /// document mutations, and at most this long. Null leaves the host's own.
  /// A host applies the tighter of its own and these, and a run that exceeds
  /// either is aborted and rolled back like any failed run.
  final int? stepBudget;
  final Duration? timeBudget;

  WebworkScriptRun({
    required this.document,
    required this.source,
    this.documentLocator,
    this.profile = ScriptProfile.full,
    this.settings = ScriptingPermissionSet.empty,
    this.arguments = const [],
    this.onOutput,
    this.stepBudget,
    this.timeBudget,
    WebworkCancellationToken? cancellation,
  }) : cancellation = cancellation ?? WebworkCancellationToken.none;
}

/// One position in a script's **own** source (D33 §5.4).
///
/// A position, not a Dart stack frame: the interpreter's Dart frames are the
/// interpreter's, and showing them to somebody debugging their script would be
/// pointing at the wrong program.
class WebworkScriptFrame {
  /// 1-based line in the script's source.
  final int line;

  /// 1-based column, when the producer knew one.
  final int? column;

  /// The enclosing function, when the producer knew it.
  ///
  /// **Never logged** (D3 §7.1): a function name is a fragment of the program,
  /// where a line number is only a coordinate into it.
  final String? member;

  /// The section whose source [line] counts into, when that is **not** the
  /// section that was run — a frame inside a section spliced into it (D33
  /// §6.3). Null for the script's own lines.
  final String? sectionId;

  const WebworkScriptFrame({
    required this.line,
    this.column,
    this.member,
    this.sectionId,
  });

  Map<String, Object?> toMap() => {
        if (sectionId != null) 'sectionId': sectionId,
        'line': line,
        if (column != null) 'column': column,
        if (member != null) 'member': member,
      };

  /// The log form — positions only. See [member].
  Map<String, Object?> toDiagnostics() => {
        'line': line,
        if (column != null) 'column': column,
      };

  static WebworkScriptFrame fromMap(Map<Object?, Object?> map) =>
      WebworkScriptFrame(
        line: map['line']! as int,
        column: map['column'] as int?,
        member: map['member'] as String?,
        sectionId: map['sectionId'] as String?,
      );

  @override
  String toString() {
    final position = column == null ? 'line $line' : 'line $line:$column';
    final at = sectionId == null
        ? position
        : '$position of an embedded section';
    return member == null ? at : '$member ($at)';
  }
}

/// Where a run went wrong (D32 §6.4).
class WebworkScriptError {
  final String message;

  /// Where in the script it happened, innermost first — **empty when nothing
  /// stated a position**, which is the ordinary case for a runtime failure.
  ///
  /// `tom_d4rt` tracks no interpreted call stack and attaches no offset to a
  /// runtime error: a script `throw` reaches the host as the thrown value
  /// itself, with the *interpreter's* Dart trace. So the only producer that can
  /// fill this is the one that owns a parser — the syntactic analyzer in front
  /// of a run, which reports every parse error with an exact offset. An empty
  /// list is therefore an honest "nobody knows", and §5.4's "degrade to the
  /// message alone" is what happens by construction rather than by luck.
  final List<WebworkScriptFrame> frames;

  /// The interpreter's exception type name, for a diagnostic that wants to
  /// distinguish a syntax error from a runtime one without parsing prose.
  final String? kind;

  const WebworkScriptError(
    this.message, {
    this.frames = const [],
    this.kind,
  });

  /// The innermost line, or null.
  ///
  /// **Derived**, never a second field: a `line` beside a frame list is two
  /// answers to one question, and the day they disagree the panel shows one and
  /// jumps to the other.
  int? get line => frames.isEmpty ? null : frames.first.line;

  /// The message as the **D3 §7 log** may carry it: the first line only.
  ///
  /// Measured, not defensive. `tom_d4rt`'s parse failure embeds the **entire
  /// source** in its message — `Problematic code: [ …the whole script… ]` —
  /// and that message reached the log through both `failureReason` and
  /// `toDiagnostics`, so a script that would not parse logged itself. §7.1 logs
  /// locators and never contents, and this is the shortest possible route to
  /// breaking that.
  ///
  /// The first line is the redaction because it is the **bounded** part of a
  /// message from a producer this package does not control: a dump needs room,
  /// and room means newlines. It keeps what a log reader can act on — the
  /// diagnostic's own opening — beside [kind] and [frames], which carry the
  /// classification and the positions. The panel shows the whole message,
  /// because a user's own screen showing a user's own source is not a leak.
  String get logMessage {
    final end = message.indexOf('\n');
    return end == -1 ? message : message.substring(0, end);
  }

  Map<String, Object?> toDiagnostics() => {
        'message': logMessage,
        if (frames.isNotEmpty)
          'frames': [for (final frame in frames) frame.toDiagnostics()],
        if (kind != null) 'kind': kind,
      };

  @override
  String toString() =>
      frames.isEmpty ? message : '$message (${frames.first})';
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

  /// The D7 §6 row/column operations the run applied and **kept** — empty for
  /// a run that rolled back, whose shifts no longer exist.
  ///
  /// The run rewrote its own document; this is what lets its owner rewrite the
  /// rest — sheets in other open documents and the folder's annotation anchors
  /// — which a script cannot reach and D7 §6 still requires to move.
  final List<WebworkSheetShiftRecord> sheetShifts;

  /// The D35 §6 entries of the agent tool calls the script made through the
  /// agents corpus, numbered within the run — for the caller to [append] to
  /// its audit log, which renumbers them. A run that did not survive reports
  /// its applied mutations as rolled back, since the owner reversed them.
  ///
  /// [append]: WebworkAuditLog.append
  final List<WebworkAuditEntry> agentAudit;

  const WebworkScriptResult({
    required this.record,
    this.value,
    this.error,
    this.output = WebworkScriptTranscript.empty,
    this.sheetShifts = const [],
    this.agentAudit = const [],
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
