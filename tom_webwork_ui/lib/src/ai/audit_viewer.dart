/// The D35 §6.3 audit viewer: every agent tool call this device has recorded,
/// filtered by invocation, document and outcome.
///
/// It is the affordance that makes §5.3(c) real — accountability is only a
/// leg of the argument if somebody can read the record — so it shows what the
/// trail holds and nothing it does not: operations, ids, reasons and sizes.
/// There is no content to show, because the trail has none (§6.2).
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

/// Opens the viewer over [audit].
Future<void> showWebworkAuditViewer(
  BuildContext context,
  WebworkAuditLog audit,
) => showDialog<void>(
  context: context,
  builder: (context) => Dialog(
    child: SizedBox(
      width: 760,
      height: 560,
      child: WebworkAuditViewer(audit: audit),
    ),
  ),
);

class WebworkAuditViewer extends StatefulWidget {
  const WebworkAuditViewer({super.key, required this.audit});

  final WebworkAuditLog audit;

  @override
  State<WebworkAuditViewer> createState() => _WebworkAuditViewerState();
}

class _WebworkAuditViewerState extends State<WebworkAuditViewer> {
  StreamSubscription<List<WebworkAuditEntry>>? _appended;
  String? _scopeId;
  String? _document;
  WebworkAuditOutcome? _outcome;

  @override
  void initState() {
    super.initState();
    // Live: a call made while the viewer is open appears in it.
    _appended = widget.audit.appended.listen((_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    // Not awaited: a cancel takes effect when called.
    unawaited(_appended?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final all = widget.audit.entries;
    final scopes = <String>{for (final e in all) e.scopeId};
    final documents = <String>{
      for (final e in all)
        if (e.documentLocator != null) e.documentLocator!,
    };
    final shown = webworkFilterAudit(
      all,
      scopeId: _scopeId,
      documentLocator: _document,
      outcome: _outcome,
    ).reversed.toList();
    final theme = Theme.of(context);

    // The filters and the note scroll with the entries, under a pinned title
    // row: on a phone in landscape, and at double text scale, the three
    // filters alone are taller than the dialog, and a column that pinned them
    // above the list overflowed by exactly that (woneqrc7).
    final header = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 8,
          children: [
            _Filter<String>(
              key: const Key('webwork-audit-filter-invocation'),
              label: 'Invocation',
              value: _scopeId,
              // Whole: two invocations whose ids share a prefix must not share
              // a label, or the filter could pick the wrong one.
              options: {for (final s in scopes) s: s},
              onChanged: (v) => setState(() => _scopeId = v),
            ),
            _Filter<String>(
              key: const Key('webwork-audit-filter-document'),
              label: 'Document',
              value: _document,
              options: {for (final d in documents) d: d},
              onChanged: (v) => setState(() => _document = v),
            ),
            _Filter<WebworkAuditOutcome>(
              key: const Key('webwork-audit-filter-outcome'),
              label: 'Outcome',
              value: _outcome,
              options: {for (final o in WebworkAuditOutcome.values) o: o.wire},
              onChanged: (v) => setState(() => _outcome = v),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          '${shown.length} of ${all.length} entries, newest first. '
          'The trail records operations, section ids, reasons and sizes — '
          'never what a section says.',
          style: theme.textTheme.bodySmall,
        ),
        const Divider(),
      ],
    );

    return Padding(
      key: const Key('webwork-audit-viewer'),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Agent audit trail',
                  style: theme.textTheme.titleMedium,
                ),
              ),
              IconButton(
                tooltip: 'Close',
                icon: const Icon(Icons.close),
                onPressed: () => Navigator.of(context).maybePop(),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Expanded(
            child: ListView.builder(
              // The header, then the entries — or the one line that says
              // there are none.
              itemCount: 1 + (shown.isEmpty ? 1 : shown.length),
              itemBuilder: (context, i) => i == 0
                  ? header
                  : shown.isEmpty
                  ? const Padding(
                      key: Key('webwork-audit-empty'),
                      padding: EdgeInsets.symmetric(vertical: 24),
                      child: Center(child: Text('Nothing recorded matches.')),
                    )
                  : _Row(entry: shown[i - 1]),
            ),
          ),
        ],
      ),
    );
  }
}

String _short(String id) => id.length <= 8 ? id : id.substring(0, 8);

class _Filter<T> extends StatelessWidget {
  const _Filter({
    super.key,
    required this.label,
    required this.value,
    required this.options,
    required this.onChanged,
  });

  final String label;
  final T? value;
  final Map<T, String> options;
  final ValueChanged<T?> onChanged;

  /// The most a filter is wide. An option is a scope id or a document
  /// locator, which is as long as the user's repository paths are; a button
  /// sized to its widest option ran 3800 px past a phone (woneqrc7). Bounded,
  /// the selected option ellipsizes, and the open menu still shows it whole.
  static const double maxWidth = 280;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: maxWidth),
    child: DropdownButton<T?>(
      isExpanded: true,
      value: value,
      hint: Text('$label: all', overflow: TextOverflow.ellipsis),
      items: [
        DropdownMenuItem<T?>(
          value: null,
          child: Text('$label: all', overflow: TextOverflow.ellipsis),
        ),
        for (final entry in options.entries)
          DropdownMenuItem<T?>(
            value: entry.key,
            child: Text(
              '$label: ${entry.value}',
              overflow: TextOverflow.ellipsis,
            ),
          ),
      ],
      onChanged: onChanged,
    ),
  );
}

class _Row extends StatelessWidget {
  const _Row({required this.entry});

  final WebworkAuditEntry entry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final at = entry.appliedAt.toLocal();
    final time =
        '${at.year}-${_two(at.month)}-${_two(at.day)} '
        '${_two(at.hour)}:${_two(at.minute)}:${_two(at.second)}';
    final detail = [
      if (entry.op != entry.toolName) entry.toolName,
      if (entry.targetId != null) 'target ${_short(entry.targetId!)}',
      if (entry.denyReason != null) entry.denyReason!,
      if (entry.gate != null) 'gate ${entry.gate}',
      if (entry.undoRef >= 0) 'undo #${entry.undoRef}',
      if (entry.scriptSourceSha256 != null)
        'source ${_short(entry.scriptSourceSha256!)}',
      if (entry.mutationCount != null) '${entry.mutationCount} changes',
      if (entry.logBytes != null) '${entry.logBytes} bytes of output',
      'invocation ${_short(entry.scopeId)}',
    ].join(' · ');
    return ListTile(
      key: Key('webwork-audit-entry-${entry.opId}'),
      dense: true,
      leading: Icon(
        switch (entry.outcome) {
          WebworkAuditOutcome.applied => Icons.check,
          WebworkAuditOutcome.denied => Icons.block,
          WebworkAuditOutcome.rolledBack => Icons.undo,
          WebworkAuditOutcome.failed => Icons.error_outline,
        },
        color: entry.outcome == WebworkAuditOutcome.applied
            ? null
            : theme.colorScheme.error,
      ),
      title: Text('#${entry.opId} ${entry.op} — ${entry.outcome.wire}'),
      subtitle: Text('$time · $detail'),
    );
  }
}

String _two(int n) => n.toString().padLeft(2, '0');
