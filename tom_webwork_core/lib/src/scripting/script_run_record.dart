import 'script_permissions.dart';

/// How a run ended (D32 §6.2/§7.6).
enum ScriptRunStatus {
  /// Spelled `ok` because D32 §4.5 spells it `ok`. The name is part of the
  /// diagnostic wire form (`toDiagnostics` emits `status.name`), so a synonym
  /// here would be a second spelling of a value the spec already named.
  ok,
  failed,
  cancelled,
  timedOut,

  /// No `ScriptHost` is linked into this build — the affordance should have
  /// been hidden (§1.2), so a record with this status is a wiring bug, not a
  /// script error.
  unavailable,
}

/// The audit record of one script run (D32 §7.6).
///
/// It carries the **resolved** permission set plus whether the document
/// narrowed it, which is what makes a run reproducible from its record: the
/// profile alone does not determine what a run could do, because the document
/// it ran against may have withheld something.
///
/// In wave 1 this feeds diagnostics (D3 §7). The field set is the one the D31
/// §4 audit log consumes, so wiring that log later is a new consumer rather
/// than a change to the run engine (S32).
class ScriptRunRecord {
  /// Unique id of this run, minted by the host.
  final String runId;

  /// When the run started (UTC).
  final DateTime startedAt;

  final ScriptProfile profile;

  /// What the run actually got, after both narrowing steps.
  final ScriptPermissions permissions;

  /// Capability names the document withheld from the app ceiling (§4.3.2).
  /// Empty when the document stated nothing — which is not the same as the
  /// document stating the ceiling's own values, and is worth distinguishing in
  /// a diagnostic.
  final List<String> documentWithheld;

  /// The D33 `script` section that was run, when there was one. Null for a
  /// run the host synthesized (a D34 formula lowering, say).
  final String? sectionId;

  /// Hash of the source that ran — the record identifies *which* program,
  /// without storing the program.
  final String sourceHash;

  final ScriptRunStatus status;
  final Duration elapsed;

  /// Number of D2 mutations the run applied (§6.2 mutation budget).
  final int mutationCount;

  /// How many lines the run wrote, across both streams (D33 §5.4), counting
  /// the ones the transcript did not keep.
  ///
  /// A count and never a line: the transcript is content and stays off the
  /// D3 §7 log, but "printed nothing" and "printed two thousand lines" are
  /// facts about the run, like [mutationCount] — and without them a silent run
  /// and a runaway look the same in a log.
  final int outputLines;

  /// How many of [outputLines] the transcript dropped at its ceiling.
  final int droppedOutputLines;

  /// The undo group this run composed to, when it mutated anything (§3.1).
  final String? undoEntryId;

  /// Why it ended badly, when it did.
  final String? failureReason;

  const ScriptRunRecord({
    required this.runId,
    required this.startedAt,
    required this.profile,
    required this.permissions,
    required this.sourceHash,
    required this.status,
    required this.elapsed,
    this.documentWithheld = const [],
    this.sectionId,
    this.mutationCount = 0,
    this.outputLines = 0,
    this.droppedOutputLines = 0,
    this.undoEntryId,
    this.failureReason,
  });

  /// Builds a record from a resolution, so the two can never disagree about
  /// what the run was permitted.
  factory ScriptRunRecord.fromResolution(
    WebworkScriptPermissionsResolution resolution, {
    required String runId,
    required DateTime startedAt,
    required String sourceHash,
    required ScriptRunStatus status,
    required Duration elapsed,
    String? sectionId,
    int mutationCount = 0,
    int outputLines = 0,
    int droppedOutputLines = 0,
    String? undoEntryId,
    String? failureReason,
  }) =>
      ScriptRunRecord(
        runId: runId,
        startedAt: startedAt.toUtc(),
        profile: resolution.profile,
        permissions: resolution.resolved,
        documentWithheld: List.unmodifiable(resolution.documentWithheld),
        sourceHash: sourceHash,
        status: status,
        elapsed: elapsed,
        sectionId: sectionId,
        mutationCount: mutationCount,
        outputLines: outputLines,
        droppedOutputLines: droppedOutputLines,
        undoEntryId: undoEntryId,
        failureReason: failureReason,
      );

  /// Whether the document's preferences narrowed the ceiling (§4.3.2).
  bool get documentNarrowed => documentWithheld.isNotEmpty;

  /// What the document withheld, in one neutral sentence — or null when it
  /// withheld nothing.
  ///
  /// §4.3.2 requires narrowing to be *visible*, and the §5.4 panel is handed
  /// the record rather than the resolution that produced it. Delegating to the
  /// shared function instead of repeating its string is what keeps the panel's
  /// sentence and the resolver's the same sentence.
  String? get documentNarrowingSummary =>
      webworkDocumentNarrowingSummary(profile, documentWithheld);

  /// Diagnostic form (D3 §7). Booleans and names only — never the source, and
  /// never a value from the document.
  Map<String, Object?> toDiagnostics() => {
        'runId': runId,
        'startedAt': startedAt.toIso8601String(),
        'profile': profile.name,
        'permissions': {
          'agentsApi': permissions.agentsApi,
          'allowSave': permissions.allowSave,
          'dcliBridges': permissions.dcliBridges,
          'timeoutMs': permissions.timeout.inMilliseconds,
        },
        'documentNarrowed': documentNarrowed,
        'documentWithheld': documentWithheld,
        if (sectionId != null) 'sectionId': sectionId,
        'sourceHash': sourceHash,
        'status': status.name,
        'elapsedMs': elapsed.inMilliseconds,
        'mutationCount': mutationCount,
        'outputLines': outputLines,
        'droppedOutputLines': droppedOutputLines,
        if (undoEntryId != null) 'undoEntryId': undoEntryId,
        if (failureReason != null) 'failureReason': failureReason,
      };
}
