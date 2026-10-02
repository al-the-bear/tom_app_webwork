/// D3 §6 "Forget this repo/location" — the confirmed action.
///
/// Raised from the `locations` picker and, once it exists, from the settings
/// Locations section. The work is `WebworkLocationForgetting` in core; this is
/// the question in front of it. It asks **every** time, because forgetting
/// also removes the document keys this device remembered for the location and
/// those are not recoverable from anywhere but the user — and it asks louder
/// while the offline journal holds changes for the location that never reached
/// the remote, because forgetting discards them.
library;

import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

/// Surveys [location], asks, and forgets it when the user agrees.
///
/// True when the location was forgotten, false when the user kept it — the
/// picker removes a row only on true.
Future<bool> runWebworkForgetLocation(
  BuildContext context, {
  required WebworkLocationForgetting forgetting,
  required String location,
  String? displayName,
}) async {
  final traces = await forgetting.survey(location);
  if (!context.mounted) return false;
  final confirmed = await showWebworkForgetLocationDialog(
    context,
    traces: traces,
    displayName: displayName,
  );
  if (!confirmed) return false;
  await forgetting.forget(location);
  return true;
}

/// The confirmation. True to forget, false (or dismissal) to keep.
///
/// Cancel is the default action: Enter or a stray tap keeps the location.
Future<bool> showWebworkForgetLocationDialog(
  BuildContext context, {
  required WebworkLocationTraces traces,
  String? displayName,
}) async {
  final name = (displayName == null || displayName.isEmpty)
      ? traces.location
      : displayName;
  final pending = traces.unpushed.length;
  final answer = await showDialog<bool>(
    context: context,
    builder: (context) {
      final theme = Theme.of(context);
      return AlertDialog(
        key: const Key('webwork-forget-location-dialog'),
        scrollable: true,
        title: Text('Forget $name?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'This device stops offering the location and removes what it '
              'kept for it: cached copies of its files and the document keys '
              'remembered for files in it. Nothing stored at the location is '
              'deleted.',
              key: Key('webwork-forget-location-what'),
            ),
            if (traces.keyOverrides.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                '${traces.keyOverrides.length} remembered document '
                '${traces.keyOverrides.length == 1 ? 'key' : 'keys'} will be '
                'removed; opening those files will ask for the key again.',
                key: const Key('webwork-forget-location-keys'),
              ),
            ],
            if (pending > 0) ...[
              const SizedBox(height: 12),
              Text(
                '$pending unpushed ${pending == 1 ? 'change' : 'changes'} '
                'to documents here never reached the remote and will be '
                'lost:',
                key: const Key('webwork-forget-location-unpushed'),
                style: TextStyle(color: theme.colorScheme.error),
              ),
              for (final locator in traces.unpushedLocators)
                Text('• $locator', overflow: TextOverflow.ellipsis),
            ],
          ],
        ),
        actions: [
          TextButton(
            key: const Key('webwork-forget-location-cancel'),
            autofocus: true,
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep'),
          ),
          TextButton(
            key: const Key('webwork-forget-location-confirm'),
            style: TextButton.styleFrom(
              foregroundColor: theme.colorScheme.error,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: Text(pending > 0
                ? 'Forget and discard $pending '
                    '${pending == 1 ? 'change' : 'changes'}'
                : 'Forget'),
          ),
        ],
      );
    },
  );
  return answer ?? false;
}
