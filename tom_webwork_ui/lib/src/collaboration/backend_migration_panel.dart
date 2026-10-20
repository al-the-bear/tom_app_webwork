/// The folder-level D11 §5 backend-switch action.
///
/// §5 is unusually prescriptive about the *shape* of this surface, and every
/// requirement it states is there because the alternative loses annotations:
///
/// - **One backend at a time**, so the panel names exactly one as active and
///   offers the rest as destinations — never as a set of checkboxes.
/// - **The copy is reported**, so the report is rendered before anything can be
///   retired. Including `skipped`, which is the number that tells an operator
///   the target was not as empty as they thought.
/// - **Retiring is separate**, so it is a second control that only appears once
///   a report exists, behind its own confirmation.
/// - **A copy out of GitHub Issues names its extent.** That store holds every
///   annotated section of its repository, so the report says so beside the
///   retirement, the confirmation repeats it, and the retirement is refused
///   while the copy carried sections none of the folder's open documents hold
///   (D11 §5). The open documents' sections come from the host's app state
///   through [WebworkBackendMigrationPanel.heldSections]: the controller holds
///   stores, not documents.
///
/// The panel deliberately owns no migration state of its own: the pending
/// migration lives on the controller ([WebworkAnnotationController.pendingMigration]),
/// so a rebuild — a rotation, a pane move, the dialog closing — cannot lose the
/// report and strand a source nobody can retire any more.
///
/// ## Two axes, one folder
///
/// The panel carries the D11 §4.2 **container-form** conversion as well, and
/// the two are genuinely different questions about the same folder: §5 asks
/// *which backend holds the annotations* (a collaboration file, or GitHub
/// Issues), §4.2 asks *what shape that file is* (plaintext or encrypted). They
/// share a surface because they share a unit — a folder — and because a
/// separate panel for the second would be a second place to look for "where do
/// my annotations live".
///
/// They do not share a shape, and the difference is not cosmetic. A backend
/// switch copies first and retires second, because the copy is between two
/// live stores and the operator has to be able to check it. A form conversion
/// rewrites one file into another and **removes the source in the same act**,
/// because there is nothing to compare — the content is byte-identical either
/// way, both forms serializing a bucket through the same codec. So the
/// conversion is confirmed before it runs rather than reported after, and the
/// confirmation says what will be gone.
library;

import 'package:flutter/material.dart';
import 'package:tom_basics/diagnostics.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import '../keys/key_prompt.dart';
import 'annotation_controller.dart';
import 'backend_prose.dart';

/// Switch one folder's annotation backend (D11 §5).
/// Opens [WebworkBackendMigrationPanel] for [scope] as a dialog.
///
/// A dialog rather than an inline expansion, and one that does **not** close
/// itself when the copy finishes: the report is the thing D11 §5 asks the
/// operator to read, and a surface that dismissed on success would take it away
/// at the exact moment it became worth reading. Dismissal stays the operator's
/// act — which is safe, because the pending migration lives on the controller,
/// so re-opening finds the report still waiting for a verdict.
///
/// Public, and beside the panel, because two surfaces reach for it: the
/// Collaboration area's folder header, and the settings panel's collaboration
/// section, which shows the backend read-only and sends a user here to change
/// it. A second copy of this function is how the two would come to disagree
/// about whether the dialog is dismissible.
///
/// [heldSections] answers which section ids the folder's open documents hold;
/// see [WebworkBackendMigrationPanel.heldSections].
Future<void> showWebworkBackendMigration(
  BuildContext context,
  WebworkAnnotationController controller,
  WebworkAnnotationScope scope, {
  required Set<String> Function() heldSections,
}) =>
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        contentPadding: EdgeInsets.zero,
        content: SizedBox(
          width: 420,
          child: WebworkBackendMigrationPanel(
            controller: controller,
            scope: scope,
            heldSections: heldSections,
          ),
        ),
        actions: [
          TextButton(
            key: const Key('webwork-migrate-close'),
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );

class WebworkBackendMigrationPanel extends StatefulWidget {
  final WebworkAnnotationController controller;
  final WebworkAnnotationScope scope;

  /// The section ids the folder's **open** documents hold, read when the
  /// panel builds and again when a retirement runs.
  ///
  /// A function rather than a set because the answer moves while a report
  /// waits for its verdict: the remedy for a refused retirement is to open
  /// the folder's other documents and come back. Required, because a host
  /// that forgot it would silently lose the one check that stops a migration
  /// out of GitHub Issues from retiring another folder's annotations.
  final Set<String> Function() heldSections;

  const WebworkBackendMigrationPanel({
    super.key,
    required this.controller,
    required this.scope,
    required this.heldSections,
  });

  @override
  State<WebworkBackendMigrationPanel> createState() =>
      _WebworkBackendMigrationPanelState();
}

class _WebworkBackendMigrationPanelState
    extends State<WebworkBackendMigrationPanel> {
  @override
  void initState() {
    super.initState();
    // Asked once, when the surface that offers retirement appears (woneprpc75).
    // Not on every folder open: on the Issues backend this is a paginated
    // family-label walk, and an interrupted migration is rare while opening a
    // document is not. The controller memoises the answer, so a rebuild — or a
    // second panel on the same folder — costs nothing.
    WidgetsBinding.instance.addPostFrameCallback((_) => _probe());
  }

  /// Looks for a source left behind by a migration this session did not run.
  ///
  /// Swallows nothing: the failure lands in the probe's own `unreachable` map,
  /// which the panel renders, because "could not ask" and "nothing there" are
  /// opposite answers.
  Future<void> _probe() async {
    final controller = widget.controller;
    if (controller.backendOf(widget.scope) == null) return;
    if (controller.sourceProbe(widget.scope) != null) return;
    try {
      await controller.probeSources(widget.scope);
    } on StateError {
      // The folder closed under the probe. Nothing to say and nothing owed.
    }
  }

  WebworkAnnotationBackend? _target;
  bool _running = false;

  /// The operator's sentence for the last failure, already mapped.
  ///
  /// A string and not the exception, because the three acts this panel drives
  /// leave the folder in three different states and only the catch site knows
  /// which one it is. Keeping the raw object and mapping at render time would
  /// mean the renderer guessing the step — and guessing it wrong is how an
  /// operator is told "nothing was switched" about a retirement.
  String? _failure;

  /// The last completed conversion, so the panel can say what it did.
  ///
  /// Held here and not on the controller — unlike a pending migration, which
  /// must survive a rebuild because something is still owed on it. A finished
  /// conversion owes nothing: the source is already gone, and losing the
  /// sentence costs a sentence.
  WebworkCollaborationFormChange? _converted;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) => _build(context),
    );
  }

  Widget _build(BuildContext context) {
    final controller = widget.controller;
    final scope = widget.scope;
    final active = controller.backendOf(scope);
    final text = Theme.of(context).textTheme;

    if (active == null) {
      return Padding(
        padding: const EdgeInsets.all(16),
        child: Text('No annotations are open for ${scope.folder}.'),
      );
    }

    final destinations = controller
        .backendsAvailableTo(scope)
        .where((backend) => backend != active)
        .toList();
    final pending = controller.pendingMigration(scope);

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('Annotations', style: text.titleMedium),
          const SizedBox(height: 4),
          Text(scope.folder, style: text.bodySmall),
          const SizedBox(height: 12),
          Text('Stored in: ${webworkBackendLabel(active)}'),
          const SizedBox(height: 12),
          if (destinations.isEmpty)
            Text(
              '${webworkBackendLabel(active)} is the only backend this folder '
              'can use.',
              style: text.bodySmall,
            )
          else if (pending == null)
            ..._switchControls(destinations)
          else
            ..._reportControls(pending, text),
          ..._orphanControls(controller, scope, text),
          ..._formControls(controller, scope, text),
          if (_failure != null) ...[
            const SizedBox(height: 12),
            Text(
              _failure!,
              key: const Key('webwork-migrate-failure'),
              style: TextStyle(color: _errorColor(context)),
            ),
          ],
        ],
      ),
    );
  }

  /// The D11 §4.2 container-form section.
  ///
  /// Absent entirely — not disabled — when the folder has no collaboration file
  /// (the Issues backend) or this build has no converter (the browser root).
  /// A disabled control says "not now"; these two cases are "never here", and
  /// rendering them as the former invites the user to look for the way to
  /// enable it.
  ///
  /// Present but **refusing** in the §4.1 both-present case, which is the one
  /// state where the action exists, applies, and still must not run: converting
  /// would have to pick one of the two files, and discarding the other's
  /// annotations is not a choice this code may make on the user's behalf.
  List<Widget> _formControls(
    WebworkAnnotationController controller,
    WebworkAnnotationScope scope,
    TextTheme text,
  ) {
    final current = controller.collaborationFormOf(scope);
    if (current == null || !controller.canConvertCollaborationForm) {
      return const [];
    }
    final target = WebworkCollaborationForm.values
        .firstWhere((form) => form != current);
    final bothPresent = controller.collaborationBothPresent(scope);
    final converted = _converted;

    return [
      const SizedBox(height: 20),
      const Divider(height: 1),
      const SizedBox(height: 12),
      Text('Container format', style: text.titleSmall),
      const SizedBox(height: 8),
      Text('Currently: ${webworkCollaborationFormLabel(current)}'),
      const SizedBox(height: 8),
      if (bothPresent)
        Text(
          key: const Key('webwork-convert-blocked'),
          'This folder holds both collaboration files, so converting would '
          'have to discard one of them. Remove or rename '
          '${WebworkCollaborationFiles.yaml} first.',
          style: text.bodySmall?.copyWith(color: _errorColor(context)),
        )
      else ...[
        Text(
          'Converting rewrites the annotations into '
          '${webworkCollaborationFormLabel(target)}, carries their history '
          'across, and removes ${current.fileName}.',
          style: text.bodySmall,
        ),
        const SizedBox(height: 8),
        FilledButton.tonal(
          key: const Key('webwork-convert-run'),
          onPressed: _running ? null : () => _convert(scope, current, target),
          child: Text('Convert to ${target.isEncrypted ? 'encrypted' : 'plain '
              'text'}'),
        ),
      ],
      if (converted != null && converted.scope == scope) ...[
        const SizedBox(height: 8),
        Text(
          key: const Key('webwork-convert-done'),
          'Converted from ${converted.from.fileName} to '
          '${converted.to.fileName}. The old file is gone.',
          style: text.bodySmall,
        ),
      ],
    ];
  }

  /// Confirm, then convert inside the P8 key flow.
  ///
  /// Confirmed **before** it runs rather than reported after, because unlike a
  /// §5 migration there is nothing to check afterwards: the source is removed
  /// as part of the act. The dialog therefore has to name the removal, which is
  /// the only part of this that a second run cannot undo.
  ///
  /// Wrapped in [withWebworkKeyFlow] because converting *to* the encrypted form
  /// needs a collaboration key, and a folder that has never held one has none
  /// configured — so the first attempt raises rather than fails, and the user
  /// supplies it in the same gesture instead of being told to go and find the
  /// settings.
  Future<void> _convert(
    WebworkAnnotationScope scope,
    WebworkCollaborationForm from,
    WebworkCollaborationForm target,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text('Convert to ${webworkCollaborationFormLabel(target)}?'),
        content: Text(
          'The annotations in ${scope.folder} are rewritten into '
          '${target.fileName}, with their history. ${from.fileName} is then '
          'removed.',
        ),
        actions: [
          TextButton(
            key: const Key('webwork-convert-cancel'),
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('webwork-convert-confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Convert'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() {
      _running = true;
      _failure = null;
      _converted = null;
    });
    try {
      final change = await withWebworkKeyFlow(
        context,
        target.locatorIn(scope.folder),
        () => widget.controller
            .convertCollaborationForm(scope: scope, target: target),
      );
      if (change != null) _converted = change;
    } catch (error) {
      _failure = _say(error, WebworkMigrationStep.convert);
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  /// Pick a destination and run the copy.
  List<Widget> _switchControls(List<WebworkAnnotationBackend> destinations) {
    final target = _target ?? destinations.first;
    return [
      Row(
        children: [
          const Text('Move to: '),
          // Expanded + isExpanded because the panel is hosted at whatever width
          // the surface offering it has — a dialog on the desktop, an activity
          // panel on a phone — and a backend label is prose, not a token. An
          // intrinsically-sized dropdown overflows the narrow case.
          Expanded(
            child: DropdownButton<WebworkAnnotationBackend>(
              key: const Key('webwork-migrate-target'),
              value: target,
              isExpanded: true,
              onChanged: _running
                  ? null
                  : (value) => setState(() => _target = value),
              items: [
                for (final backend in destinations)
                  DropdownMenuItem(
                    value: backend,
                    child: Text(
                      webworkBackendLabel(backend),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
      const SizedBox(height: 8),
      FilledButton(
        key: const Key('webwork-migrate-run'),
        onPressed: _running ? null : () => _run(target),
        child: const Text('Move annotations'),
      ),
    ];
  }

  /// Show what moved, then offer the separate retirement.
  List<Widget> _reportControls(
    WebworkBackendMigration pending,
    TextTheme text,
  ) {
    final report = pending.report;
    final fromIssues = pending.from == WebworkAnnotationBackend.githubIssues;
    final held = widget.heldSections();
    final unheld = webworkUnheldMigratedSections(report, held);
    return [
      Text(
        'Copied to ${webworkBackendLabel(pending.to)}: '
        '${_count(report.comments, 'comment')}, '
        '${_count(report.todos, 'todo')}, '
        '${_count(report.appointments, 'appointment')} '
        'across ${_count(report.sections, 'section')}.',
      ),
      if (report.bySection.isNotEmpty)
        // Per section and kind (D11 §5): the summary says how much moved, this
        // says where — and, for a copy out of Issues, which sections are not
        // this folder's open documents'. Collapsed, because three hundred
        // lines is the size of a real repository.
        ExpansionTile(
          key: const Key('webwork-migrate-by-section'),
          tilePadding: EdgeInsets.zero,
          title: Text(
            'By section (${report.sections})',
            style: text.bodySmall,
          ),
          children: [
            for (final section in report.bySection)
              Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  _sectionLine(section,
                      notOpen: fromIssues &&
                          !held.contains(section.sectionId)),
                  key: Key('webwork-migrate-section-${section.sectionId}'),
                  style: text.bodySmall,
                ),
              ),
          ],
        ),
      if (report.skipped.isNotEmpty) ...[
        const SizedBox(height: 4),
        // Surfaced rather than hidden as a success detail: a large number here
        // means the target already held annotations, which is either a re-run
        // of an interrupted migration (fine) or a target that was not the empty
        // one the operator had in mind (not fine). Only they can tell which.
        Text(
          '${_count(report.skipped.length, 'annotation')} already present in '
          'the target and left untouched.',
          style: text.bodySmall,
        ),
      ],
      if (!pending.pinPersisted) ...[
        const SizedBox(height: 8),
        Text(
          'This choice could not be saved and will not survive a restart — the '
          'folder will open on ${webworkBackendLabel(pending.from)} again.',
          style: text.bodySmall?.copyWith(color: _errorColor(context)),
        ),
      ],
      const SizedBox(height: 12),
      if (fromIssues) ...[
        Text(
          webworkIssuesExtentMessage(
            repository: webworkRepositoryLabel(widget.scope),
            sections: report.sections,
          ),
          key: const Key('webwork-migrate-extent'),
          style: text.bodySmall,
        ),
        const SizedBox(height: 8),
      ],
      if (unheld.isNotEmpty)
        // Refused up front rather than after the confirmation: the operator
        // reads why before reaching for the button, and the remedy — open the
        // folder's other documents, or keep the copy — is on the same line.
        // The handle refuses too, so no path around this surface retires.
        Text(
          WebworkMigrationExtentRefused(
            repository: webworkRepositoryLabel(widget.scope),
            carried: report.sections,
            unheld: unheld,
          ).message,
          key: const Key('webwork-migrate-extent-refused'),
          style: text.bodySmall?.copyWith(color: _errorColor(context)),
        )
      else
        Text(
          'The ${webworkBackendLabel(pending.from)} copy is still there. Retire '
          'it once you have checked the numbers above.',
          style: text.bodySmall,
        ),
      const SizedBox(height: 8),
      // Wrapped rather than a Row: the retire button's label names a backend, so
      // its width is prose, and the two buttons together do not fit a panel-width
      // surface. They stack instead of being clipped — and a clipped "Keep it
      // for now" is the worst possible one to lose, since it is the way out.
      Wrap(
        spacing: 8,
        runSpacing: 4,
        children: [
          FilledButton(
            key: const Key('webwork-migrate-retire'),
            onPressed:
                _running || unheld.isNotEmpty ? null : () => _retire(pending),
            child: Text('Retire the ${webworkBackendLabel(pending.from)} copy'),
          ),
          TextButton(
            key: const Key('webwork-migrate-keep'),
            onPressed: _running ? null : () => _abandon(pending),
            child: const Text('Keep it for now'),
          ),
        ],
      ),
    ];
  }

  /// One section of the report: what moved, by kind.
  static String _sectionLine(
    WebworkAnnotationMigrationSection section, {
    required bool notOpen,
  }) {
    final id = section.sectionId;
    final short = id.length > 8 ? id.substring(0, 8) : id;
    final skipped =
        section.skipped.isEmpty ? '' : ', ${section.skipped.length} already present';
    return '$short: ${_count(section.comments, 'comment')}, '
        '${_count(section.todos, 'todo')}, '
        '${_count(section.appointments, 'appointment')}$skipped'
        '${notOpen ? ' — in no open document of this folder' : ''}';
  }

  /// The D11 §5 retirement rebuilt from durable state (woneprpc75).
  ///
  /// Absent when the probe has not run or found nothing — the ordinary case,
  /// and one that must not render as an empty section, because a permanently
  /// present row saying "nothing to retire" is a row the eye learns to skip.
  /// Present and *saying so* when the probe could not ask, since that is the
  /// one state a user can act on.
  List<Widget> _orphanControls(
    WebworkAnnotationController controller,
    WebworkAnnotationScope scope,
    TextTheme text,
  ) {
    final probe = controller.sourceProbe(scope);
    if (probe == null) return const [];
    if (probe.orphans.isEmpty && probe.isConclusive) return const [];
    final held = widget.heldSections();
    return [
      const SizedBox(key: Key('webwork-orphan-section'), height: 16),
      const Divider(height: 1),
      const SizedBox(height: 12),
      for (final entry in probe.unreachable.entries) ...[
        Text(
          webworkSourceProbeFailureMessage(entry.key, entry.value),
          key: Key('webwork-orphan-unreachable-${entry.key.wire}'),
          style: text.bodySmall?.copyWith(color: _errorColor(context)),
        ),
        const SizedBox(height: 12),
      ],
      for (final orphan in probe.orphans) ...[
        Text(
          webworkOrphanedSourceMessage(
            backend: orphan.backend,
            sections: orphan.sections,
          ),
          key: Key('webwork-orphan-${orphan.backend.wire}'),
          style: text.bodySmall,
        ),
        // The same extent rule as a fresh copy's (D11 §5): an Issues source
        // left behind is still the whole repository, so the line and the
        // up-front refusal are the same ones, from the same producers.
        ..._orphanExtent(orphan, held, text),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerLeft,
          child: FilledButton.tonal(
            key: Key('webwork-orphan-retire-${orphan.backend.wire}'),
            onPressed: _running || orphan.unheldBy(held).isNotEmpty
                ? null
                : () => _retireOrphan(orphan),
            child: Text('Retire the ${webworkBackendLabel(orphan.backend)} '
                'copy'),
          ),
        ),
        const SizedBox(height: 12),
      ],
    ];
  }

  /// The extent line and, when it applies, the refusal for a source the probe
  /// found — empty for every backend but GitHub Issues.
  List<Widget> _orphanExtent(
    WebworkOrphanedSource orphan,
    Set<String> held,
    TextTheme text,
  ) {
    if (orphan.backend != WebworkAnnotationBackend.githubIssues) {
      return const [];
    }
    final repository = webworkRepositoryLabel(widget.scope);
    final unheld = orphan.unheldBy(held);
    return [
      const SizedBox(height: 8),
      Text(
        webworkIssuesExtentMessage(
          repository: repository,
          sections: orphan.sections,
          copied: false,
        ),
        key: const Key('webwork-orphan-extent'),
        style: text.bodySmall,
      ),
      if (unheld.isNotEmpty) ...[
        const SizedBox(height: 8),
        Text(
          WebworkMigrationExtentRefused(
            repository: repository,
            carried: orphan.sections,
            unheld: unheld,
          ).message,
          key: const Key('webwork-orphan-extent-refused'),
          style: text.bodySmall?.copyWith(color: _errorColor(context)),
        ),
      ],
    ];
  }

  /// The same second confirmation the fresh retirement takes.
  ///
  /// Deliberately the same gesture and the same weight: §5 makes retirement
  /// the one act that cannot be re-run, and reaching it from durable state
  /// rather than from a live report does not make it smaller. What differs is
  /// only what the dialog can honestly claim — there is no report to have read.
  Future<void> _retireOrphan(WebworkOrphanedSource orphan) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text('Retire the ${webworkBackendLabel(orphan.backend)} copy?'),
        content: Text(
          'It stops being discoverable as this folder\u2019s annotation '
          'source. Nothing is deleted, and the folder keeps reading '
          '${webworkBackendLabel(widget.controller.backendOf(widget.scope) ?? orphan.backend)}.',
        ),
        actions: [
          TextButton(
            key: const Key('webwork-orphan-cancel'),
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('webwork-orphan-confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Retire'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _running = true;
      _failure = null;
    });
    try {
      await orphan.retireSource(heldSections: widget.heldSections());
    } catch (error) {
      _failure = _say(error, WebworkMigrationStep.retireOrphan);
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  /// The operator's sentence for [error], read against the backend the folder
  /// is served by **now**.
  ///
  /// Read at catch time rather than captured when the act started: for a copy
  /// that is the whole reassurance — the swap happens only after the copy
  /// returns, so "still in X" is a fact about the live store and not a
  /// remembered hope.
  String _say(Object error, WebworkMigrationStep step) {
    // The conversion's failure is logged by the controller that ran it; the
    // other acts are this panel's, so it records them — as structure, since
    // the sentence below deliberately does not carry the failure's text.
    if (step != WebworkMigrationStep.convert) {
      widget.controller.diagnostics.log(TomDiagnosticEvent(
        operation: 'collaboration.migrate.failed',
        level: TomDiagnosticLevel.error,
        fields: {
          'folder': widget.scope.folder,
          'step': step.name,
          ...tomFailureFields(error),
        },
      ));
    }
    return webworkMigrationFailureMessage(
        error,
        step: step,
        active: widget.controller.backendOf(widget.scope) ??
            // A folder that closed under the failure has no live backend to
            // name. It cannot happen from this panel — the surface only exists
            // while `backendOf` is non-null — but the alternative is a `!` on
            // a value read after an await.
            WebworkAnnotationBackend.sidecar,
      );
  }

  Future<void> _run(WebworkAnnotationBackend target) async {
    setState(() {
      _running = true;
      _failure = null;
    });
    try {
      await widget.controller
          .beginMigration(scope: widget.scope, to: target);
    } catch (error) {
      _failure = _say(error, WebworkMigrationStep.copy);
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  /// The second confirmation. Deliberately a dialog rather than an
  /// are-you-sure checkbox beside the button: retirement is the one act here
  /// that cannot be re-run, and it should not be reachable by the same gesture
  /// that reached the report.
  Future<void> _retire(WebworkBackendMigration pending) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text('Retire the ${webworkBackendLabel(pending.from)} copy?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'The annotations stay in ${webworkBackendLabel(pending.to)}. The '
              '${webworkBackendLabel(pending.from)} copy is archived and stops '
              'being this folder’s annotation source.',
            ),
            // Repeated here because this is the moment it matters: the line
            // beside the button may have been read before the operator
            // scrolled, and the confirmation is the verdict.
            if (pending.from == WebworkAnnotationBackend.githubIssues) ...[
              const SizedBox(height: 8),
              Text(
                webworkIssuesExtentMessage(
                  repository: webworkRepositoryLabel(widget.scope),
                  sections: pending.report.sections,
                ),
                key: const Key('webwork-migrate-confirm-extent'),
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            key: const Key('webwork-migrate-cancel'),
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('webwork-migrate-confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Retire'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    // Cleared here as every other act clears it: the message names a state the
    // folder was in, and a retirement that succeeds has moved past it. Left
    // standing, a failed copy's "the copy did not finish" survives the
    // successful retirement of a copy that plainly did.
    setState(() {
      _running = true;
      _failure = null;
    });
    try {
      await pending.retireSource(heldSections: widget.heldSections());
    } catch (error) {
      _failure = _say(error, WebworkMigrationStep.retire);
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  /// No `catch`, by decision (woneprpd93): abandoning is local bookkeeping.
  /// `abandon` marks the handle settled, removes it from the controller's
  /// maps, disposes the source store (closing a stream controller, and on the
  /// Issues backend an HTTP client — neither of which raises) and notifies.
  /// Nothing awaits a transport and nothing is written, so there is no
  /// failure to turn into a sentence; a throw here would be a defect in the
  /// controller, and hiding it behind the retire prose would misname it.
  Future<void> _abandon(WebworkBackendMigration pending) async {
    setState(() {
      _running = true;
      _failure = null;
    });
    try {
      await pending.abandon();
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  static Color _errorColor(BuildContext context) =>
      Theme.of(context).colorScheme.error;

  /// "1 comment" / "0 comments" — the singular matters here because these
  /// numbers are read as evidence, and "1 comments" reads as a placeholder.
  static String _count(int n, String noun) => '$n $noun${n == 1 ? '' : 's'}';
}
