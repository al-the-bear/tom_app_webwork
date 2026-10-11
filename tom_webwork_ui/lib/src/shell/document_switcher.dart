/// The phone document switcher (spec_app_shell §3.2, W9).
library;

import 'package:flutter/material.dart';

import '../controller/workspace_controller.dart';
import 'app_state.dart';

/// Opens the W9 switcher as a bottom sheet: every open document with its
/// dirty dot, a lock for an encrypted one and a warning for one with pending
/// changes or conflicts, then "open another document…".
///
/// **The shell's, not a host's.** Choosing among documents that are already
/// open needs nothing the shell does not hold, so by `WebworkShellActions`'
/// membership rule it is no host command; the one step that does need a host
/// — reaching a document that is not open — is the last row, which goes
/// through the host's own open flow and is disabled when no host is bound.
///
/// Choosing a document brings forward the tab the active pane already has on
/// it, or opens its root section when it has none.
Future<void> showWebworkDocumentSwitcher(BuildContext context) async {
  final app = WebworkAppState.of(context);
  final chosen = await showModalBottomSheet<_Choice>(
    context: context,
    isScrollControlled: true,
    builder: (sheetContext) => WebworkAppScope(
      // A separate route: the sheet reaches the app state only if handed it.
      state: app,
      child: const _SwitcherSheet(),
    ),
  );
  if (chosen == null || !context.mounted) return;
  switch (chosen) {
    case _OpenAnother():
      await app.actions?.openDocument(context);
    case _SwitchTo(:final locator):
      _bringForward(app, locator);
  }
}

void _bringForward(WebworkAppState app, String locator) {
  final ws = app.workspace;
  final document = ws.documents[locator];
  if (document == null) return;
  final pane = ws.activePane;
  for (var i = pane.tabs.length - 1; i >= 0; i--) {
    final tab = pane.tabs[i];
    if (tab is WebworkTab && tab.documentLocator == locator) {
      ws.setActiveTab(ws.activePaneIndex, i);
      return;
    }
  }
  ws.openSection(locator: locator, sectionId: document.rootId);
}

sealed class _Choice {
  const _Choice();
}

class _SwitchTo extends _Choice {
  final String locator;
  const _SwitchTo(this.locator);
}

class _OpenAnother extends _Choice {
  const _OpenAnother();
}

/// The last segment of [locator], the name W9 lists a document under —
/// with its container suffix, because that suffix is what tells a user the
/// two `notes` they have open apart.
String _fileName(String locator) {
  final trimmed = locator.endsWith('/')
      ? locator.substring(0, locator.length - 1)
      : locator;
  final cut = trimmed.lastIndexOf(RegExp(r'[/\\:#]'));
  final name = cut < 0 ? trimmed : trimmed.substring(cut + 1);
  return locator.endsWith('/') ? '$name/' : name;
}

class _SwitcherSheet extends StatelessWidget {
  const _SwitcherSheet();

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    final ws = app.workspace;
    final active = ws.activeTab?.documentLocator;
    final locators = ws.openDocuments.keys.toList();
    final theme = Theme.of(context);

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.8,
        ),
        child: ListView(
          key: const Key('webwork-switcher'),
          shrinkWrap: true,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: Text('Open documents', style: theme.textTheme.titleSmall),
            ),
            if (locators.isEmpty)
              const ListTile(
                key: Key('webwork-switcher-empty'),
                title: Text('No document is open.'),
              ),
            for (final locator in locators)
              _DocumentRow(locator: locator, active: locator == active),
            const Divider(height: 1),
            ListTile(
              key: const Key('webwork-switcher-open'),
              leading: const Icon(Icons.add_circle_outline),
              title: const Text('Open another document…'),
              enabled: app.actions != null,
              onTap: () => Navigator.pop(context, const _OpenAnother()),
            ),
          ],
        ),
      ),
    );
  }
}

class _DocumentRow extends StatelessWidget {
  final String locator;
  final bool active;

  const _DocumentRow({required this.locator, required this.active});

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    final ws = app.workspace;
    final open = ws.handleFor(locator);
    final dirty = ws.isDirty(locator);
    final encrypted = open?.format.isEncrypted ?? false;
    final status = app.sync.statusFor(locator);
    final pending = status?.pendingCount ?? 0;
    final conflicts = status?.conflicts.length ?? 0;
    final warning = [
      if (pending > 0) '$pending pending change${pending == 1 ? '' : 's'}',
      if (conflicts > 0) '$conflicts conflict${conflicts == 1 ? '' : 's'}',
    ].join(', ');

    return ListTile(
      key: Key('webwork-switcher-row-$locator'),
      selected: active,
      leading: SizedBox(
        width: 12,
        child: dirty
            ? Icon(
                Icons.circle,
                key: Key('webwork-switcher-dirty-$locator'),
                size: 8,
              )
            : null,
      ),
      minLeadingWidth: 12,
      title: Text(
        _fileName(locator),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(locator, maxLines: 1, overflow: TextOverflow.ellipsis),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (encrypted)
            Tooltip(
              message: 'Encrypted',
              child: Icon(
                Icons.lock_outline,
                key: Key('webwork-switcher-locked-$locator'),
                size: 18,
              ),
            ),
          if (warning.isNotEmpty)
            Tooltip(
              message: warning,
              child: Icon(
                Icons.warning_amber_outlined,
                key: Key('webwork-switcher-pending-$locator'),
                size: 18,
                color: Theme.of(context).colorScheme.error,
              ),
            ),
        ],
      ),
      onTap: () => Navigator.pop(context, _SwitchTo(locator)),
    );
  }
}
