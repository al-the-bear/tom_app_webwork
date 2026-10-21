/// The body of a file tab (D36 §5.3, §6.3): the file's editor over its
/// session, or — where this build has none — the text shown read-only with
/// the sentence that says so; and, above either, what the disk did.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:tom_forge_files/tom_forge_files.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';


/// The sentence §5.3 gives a file whose kind has no editor in this build.
const String webworkNoEditorSentence =
    'No editor for this kind of file in this build — shown read-only.';

/// A [ForgeFileSession] as the [Listenable] Flutter's builders listen to.
/// Two over one session are equal, so a rebuild keeps its subscription.
class WebworkFileSessionListenable implements Listenable {
  const WebworkFileSessionListenable(this.session);

  final ForgeFileSession session;

  @override
  void addListener(VoidCallback listener) => session.addListener(listener);

  @override
  void removeListener(VoidCallback listener) =>
      session.removeListener(listener);

  @override
  bool operator ==(Object other) =>
      other is WebworkFileSessionListenable && other.session == session;

  @override
  int get hashCode => session.hashCode;
}

/// Hands a file's [ForgeFileSession] to the editor drawing it.
class WebworkFileSessionScope
    extends InheritedNotifier<WebworkFileSessionListenable> {
  WebworkFileSessionScope({
    super.key,
    required ForgeFileSession session,
    required super.child,
  }) : super(notifier: WebworkFileSessionListenable(session));

  static ForgeFileSession of(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<WebworkFileSessionScope>()!
      .notifier!
      .session;
}

/// A file tab's body over [session].
class WebworkFileTabView extends StatefulWidget {
  final WebworkFileTab tab;
  final ForgeFileSession session;

  const WebworkFileTabView({
    super.key,
    required this.tab,
    required this.session,
  });

  @override
  State<WebworkFileTabView> createState() => _FileTabViewState();
}

class _FileTabViewState extends State<WebworkFileTabView> {
  @override
  void initState() {
    super.initState();
    widget.session.addListener(_onSession);
  }

  @override
  void didUpdateWidget(WebworkFileTabView old) {
    super.didUpdateWidget(old);
    if (old.session != widget.session) {
      old.session.removeListener(_onSession);
      widget.session.addListener(_onSession);
    }
  }

  @override
  void dispose() {
    widget.session.removeListener(_onSession);
    super.dispose();
  }

  void _onSession() {
    final notice = widget.session.takeNotice();
    if (notice != null && mounted) {
      webworkShowNotice(
        ScaffoldMessenger.maybeOf(context),
        kind: 'file-session',
        message: notice,
      );
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: WebworkFileSessionListenable(widget.session),
        builder: (context, _) => _body(context),
      );

  Widget _body(BuildContext context) {
    final session = widget.session;
    final theme = Theme.of(context);
    Widget notice(String text) => Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text(text,
                key: const Key('webwork-file-notice'),
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium),
          ),
        );
    switch (session.state) {
      case ForgeFileSessionState.loading:
        return const Center(child: CircularProgressIndicator());
      case ForgeFileSessionState.missing:
        return notice('Deleted on disk: "${widget.tab.path}" is no longer in '
            '${widget.tab.root}.');
      case ForgeFileSessionState.refused:
        return notice(session.refusal!);
      case ForgeFileSessionState.ready:
        break;
    }
    final app = WebworkAppState.of(context);
    final kind = webworkFileKindOf(widget.tab.name);
    // A read-only file still opens in its editor, which shows it without
    // offering to change it (D36 §6.5): a large Markdown file is still read
    // rendered.
    final builder = kind == null ? null : app.fileEditors.builderFor(kind);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (session.deletedOnDisk)
          _Banner(
            key: const Key('webwork-file-deleted'),
            icon: Icons.delete_outline,
            text: 'Deleted on disk. Save recreates the file; Close closes it.',
          ),
        if (session.external case final change?)
          _ExternalBar(session: session, change: change, tab: widget.tab),
        Expanded(
          child: builder != null
              ? WebworkFileSessionScope(
                  session: session,
                  child: Builder(
                    builder: (context) => builder(context, widget.tab),
                  ),
                )
              : _ReadOnlyText(
                  text: session.text,
                  reason: session.readOnlyReason ?? webworkNoEditorSentence,
                ),
        ),
      ],
    );
  }
}

class _Banner extends StatelessWidget {
  const _Banner({
    super.key,
    required this.icon,
    required this.text,
    this.actions = const [],
  });

  final IconData icon;
  final String text;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.tertiaryContainer,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: Row(
          children: [
            Icon(icon, size: 18, color: scheme.onTertiaryContainer),
            const SizedBox(width: 8),
            Expanded(
              child: Text(text,
                  style: TextStyle(color: scheme.onTertiaryContainer)),
            ),
            ...actions,
          ],
        ),
      ),
    );
  }
}

/// D36 §6.3: the file changed on disk while the tab held unsaved edits.
class _ExternalBar extends StatelessWidget {
  const _ExternalBar({
    required this.session,
    required this.change,
    required this.tab,
  });

  final ForgeFileSession session;
  final ForgeFileExternalChange change;
  final WebworkFileTab tab;

  @override
  Widget build(BuildContext context) => _Banner(
        key: const Key('webwork-file-external'),
        icon: Icons.sync_problem,
        text: '"${tab.name}" changed on disk while you were editing it.',
        actions: [
          TextButton(
            key: const Key('webwork-file-keep-mine'),
            onPressed: () async {
              final ok = await _confirm(
                context,
                'Keep your version?',
                'The next save writes your version over the file on disk, and '
                    'the changes made there are lost.',
              );
              if (ok) session.keepMine();
            },
            child: const Text('Keep mine'),
          ),
          TextButton(
            key: const Key('webwork-file-take-theirs'),
            onPressed: session.takeTheirs,
            child: const Text('Take theirs'),
          ),
          TextButton(
            key: const Key('webwork-file-compare'),
            onPressed: () => unawaited(_compare(context)),
            child: const Text('Compare'),
          ),
        ],
      );

  Future<void> _compare(BuildContext context) async {
    final merged = await showDialog<String>(
      context: context,
      builder: (context) =>
          _CompareDialog(mine: session.text, theirs: change.theirs ?? ''),
    );
    if (merged != null) await session.saveMerged(merged);
  }
}

Future<bool> _confirm(BuildContext context, String title, String body) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: Text(body),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('webwork-file-confirm'),
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Continue'),
        ),
      ],
    ),
  );
  return ok ?? false;
}

/// The two-pane comparison of mine and theirs, line by line, with the text to
/// save under them — either side, or a hand merge (D36 §6.3).
class _CompareDialog extends StatefulWidget {
  const _CompareDialog({required this.mine, required this.theirs});

  final String mine;
  final String theirs;

  @override
  State<_CompareDialog> createState() => _CompareDialogState();
}

class _CompareDialogState extends State<_CompareDialog> {
  late final TextEditingController _merged =
      TextEditingController(text: widget.mine);

  @override
  void dispose() {
    _merged.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final diff = webworkLineDiff(widget.mine, widget.theirs);
    return AlertDialog(
      key: const Key('webwork-file-compare-dialog'),
      title: const Text('Compare with the file on disk'),
      content: SizedBox(
        width: 900,
        height: 560,
        child: Column(
          children: [
            Expanded(
              flex: 3,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                      child: _Pane('Mine', diff.mine, diff.mineChanged)),
                  const VerticalDivider(),
                  Expanded(
                      child:
                          _Pane('On disk', diff.theirs, diff.theirsChanged)),
                ],
              ),
            ),
            const Divider(),
            Align(
              alignment: Alignment.centerLeft,
              child: Text('Save this text',
                  style: Theme.of(context).textTheme.labelLarge),
            ),
            Expanded(
              flex: 2,
              child: TextField(
                key: const Key('webwork-file-merged'),
                controller: _merged,
                maxLines: null,
                expands: true,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () => _merged.text = widget.theirs,
          child: const Text('Use theirs'),
        ),
        TextButton(
          onPressed: () => _merged.text = widget.mine,
          child: const Text('Use mine'),
        ),
        FilledButton(
          key: const Key('webwork-file-save-merged'),
          onPressed: () => Navigator.pop(context, _merged.text),
          child: const Text('Save'),
        ),
      ],
    );
  }
}

class _Pane extends StatelessWidget {
  const _Pane(this.title, this.lines, this.changed);

  final String title;
  final List<String> lines;
  final Set<int> changed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(title, style: Theme.of(context).textTheme.labelLarge),
        Expanded(
          child: ListView.builder(
            itemCount: lines.length,
            itemBuilder: (context, i) => Container(
              color: changed.contains(i) ? scheme.errorContainer : null,
              child: Text(
                lines[i],
                style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// The lines of [mine] and [theirs] and which of each the other lacks — a
/// longest-common-subsequence line diff, enough to mark what differs.
({
  List<String> mine,
  List<String> theirs,
  Set<int> mineChanged,
  Set<int> theirsChanged,
}) webworkLineDiff(String mine, String theirs) {
  final a = mine.split('\n');
  final b = theirs.split('\n');
  final n = a.length;
  final m = b.length;
  // Common prefix and suffix first: two versions of one file are mostly
  // equal, and the table is then built over the part that differs.
  var start = 0;
  while (start < n && start < m && a[start] == b[start]) {
    start++;
  }
  var endA = n;
  var endB = m;
  while (endA > start && endB > start && a[endA - 1] == b[endB - 1]) {
    endA--;
    endB--;
  }
  final rows = endA - start;
  final cols = endB - start;
  final mineChanged = <int>{};
  final theirsChanged = <int>{};
  if (rows * cols > 4000000) {
    for (var i = start; i < endA; i++) {
      mineChanged.add(i);
    }
    for (var j = start; j < endB; j++) {
      theirsChanged.add(j);
    }
  } else {
    final table = List.generate(rows + 1, (_) => List<int>.filled(cols + 1, 0));
    for (var i = rows - 1; i >= 0; i--) {
      for (var j = cols - 1; j >= 0; j--) {
        table[i][j] = a[start + i] == b[start + j]
            ? table[i + 1][j + 1] + 1
            : (table[i + 1][j] > table[i][j + 1]
                ? table[i + 1][j]
                : table[i][j + 1]);
      }
    }
    var i = 0;
    var j = 0;
    while (i < rows && j < cols) {
      if (a[start + i] == b[start + j]) {
        i++;
        j++;
      } else if (table[i + 1][j] >= table[i][j + 1]) {
        mineChanged.add(start + i++);
      } else {
        theirsChanged.add(start + j++);
      }
    }
    while (i < rows) {
      mineChanged.add(start + i++);
    }
    while (j < cols) {
      theirsChanged.add(start + j++);
    }
  }
  return (
    mine: a,
    theirs: b,
    mineChanged: mineChanged,
    theirsChanged: theirsChanged,
  );
}

class _ReadOnlyText extends StatelessWidget {
  const _ReadOnlyText({required this.text, required this.reason});

  final String text;
  final String reason;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      key: const Key('webwork-file-fallback'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          color: theme.colorScheme.surfaceContainerHighest,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Text(reason, style: theme.textTheme.labelMedium),
        ),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(12),
            child: SelectableText(
              text,
              key: const Key('webwork-file-text'),
              style: theme.textTheme.bodyMedium
                  ?.copyWith(fontFamily: 'monospace'),
            ),
          ),
        ),
      ],
    );
  }
}
