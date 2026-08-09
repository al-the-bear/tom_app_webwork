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
///
/// The panel deliberately owns no migration state of its own: the pending
/// migration lives on the controller ([WebworkAnnotationController.pendingMigration]),
/// so a rebuild — a rotation, a pane move, the dialog closing — cannot lose the
/// report and strand a source nobody can retire any more.
library;

import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import 'annotation_controller.dart';

/// A human name for a D11 §5 backend.
///
/// The wire names (`sidecar`, `github-issues`) are settings vocabulary and
/// stay that way; this is the only place they are turned into prose, so the
/// panel and any future settings surface cannot disagree about what to call
/// them.
String webworkBackendLabel(WebworkAnnotationBackend backend) =>
    switch (backend) {
      WebworkAnnotationBackend.sidecar => 'Collaboration file',
      WebworkAnnotationBackend.githubIssues => 'GitHub Issues',
    };

/// Switch one folder's annotation backend (D11 §5).
class WebworkBackendMigrationPanel extends StatefulWidget {
  final WebworkAnnotationController controller;
  final WebworkAnnotationScope scope;

  const WebworkBackendMigrationPanel({
    super.key,
    required this.controller,
    required this.scope,
  });

  @override
  State<WebworkBackendMigrationPanel> createState() =>
      _WebworkBackendMigrationPanelState();
}

class _WebworkBackendMigrationPanelState
    extends State<WebworkBackendMigrationPanel> {
  WebworkAnnotationBackend? _target;
  bool _running = false;
  Object? _failure;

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
          if (_failure != null) ...[
            const SizedBox(height: 12),
            Text('$_failure', style: TextStyle(color: _errorColor(context))),
          ],
        ],
      ),
    );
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
    return [
      Text(
        'Copied to ${webworkBackendLabel(pending.to)}: '
        '${_count(report.comments, 'comment')}, '
        '${_count(report.todos, 'todo')}, '
        '${_count(report.appointments, 'appointment')} '
        'across ${_count(report.sections, 'section')}.',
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
            onPressed: _running ? null : () => _retire(pending),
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

  Future<void> _run(WebworkAnnotationBackend target) async {
    setState(() {
      _running = true;
      _failure = null;
    });
    try {
      await widget.controller
          .beginMigration(scope: widget.scope, to: target);
    } catch (error) {
      _failure = error;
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
        content: Text(
          'The annotations stay in ${webworkBackendLabel(pending.to)}. The '
          '${webworkBackendLabel(pending.from)} copy is archived and stops '
          'being this folder’s annotation source.',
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
    if (confirmed != true) return;
    setState(() => _running = true);
    try {
      await pending.retireSource();
    } catch (error) {
      _failure = error;
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  Future<void> _abandon(WebworkBackendMigration pending) async {
    setState(() => _running = true);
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
