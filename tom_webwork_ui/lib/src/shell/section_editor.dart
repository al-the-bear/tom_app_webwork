import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import '../ai/ai_actions.dart';
import '../collaboration/annotation_editors.dart';
import '../content/content_view_registry.dart';
import '../content/section_renderer.dart';
import '../controller/workspace_controller.dart';
import '../navigation/breadcrumb.dart';
import '../navigation/explorer_edits.dart';
import '../navigation/tree.dart';
import '../scripting/script_actions.dart';
import '../actions/action_focus.dart';
import '../actions/context_menu_host.dart';
import '../actions/action_table.dart';
import '../structure/structure_flow.dart';
import 'app_state.dart';
import 'section_source_view.dart';
import 'webwork_shell.dart';

/// The common section-editor frame (spec_app_shell §1.2, Option C): the frame
/// bar — breadcrumb, view-mode toggle, the section's category chips and its
/// annotation counts — around a pluggable per-type body from the
/// [WebworkContentViewRegistry].
///
/// The §1.3 source view is the **frame's**, not a body's: it is the section's
/// canonical §3.4 fragment, which is the same text for every type, so it is
/// drawn here once ([WebworkSectionSourceView]) rather than by each registered
/// body. A tab shows the rendered body, the source, or — on desktop/tablet —
/// both side by side ([webworkEffectiveViewMode]). Password sections never
/// expose a source view, so the toggle is hidden for them.
class WebworkSectionEditor extends StatefulWidget {
  final WebworkTab tab;

  const WebworkSectionEditor({super.key, required this.tab});

  @override
  State<WebworkSectionEditor> createState() => _WebworkSectionEditorState();
}

class _WebworkSectionEditorState extends State<WebworkSectionEditor> {
  /// The body's D7 §5.3 commands for the frame's overflow menu, while it
  /// offers any.
  final ValueNotifier<WebworkFrameCommandSource?> _frameCommands =
      ValueNotifier(null);

  WebworkTab get tab => widget.tab;

  @override
  void dispose() {
    _frameCommands.dispose();
    super.dispose();
  }

  /// Takes [source] as the frame's commands and answers how to withdraw it —
  /// that registration only, so a body replaced by another cannot withdraw
  /// its successor's. Deferred like every report a body makes while it builds.
  VoidCallback _registerFrameCommands(WebworkFrameCommandSource source) {
    _deferred(() {
      if (mounted) _frameCommands.value = source;
    });
    return () => _deferred(() {
          if (mounted && identical(_frameCommands.value, source)) {
            _frameCommands.value = null;
          }
        });
  }

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    final doc = app.workspace.documentFor(tab);
    final section = app.workspace.sectionFor(tab);
    if (doc == null || section == null) {
      return const Center(child: Text('This section is no longer available.'));
    }
    final layout = WebworkShell.layoutFor(MediaQuery.sizeOf(context));
    final mode = webworkEffectiveViewMode(tab.viewMode, section.type, layout);

    final source = WebworkSectionSourceView(
      // Keyed on the section so a tab that is re-pointed starts a fresh
      // editor rather than carrying another section's pending edit.
      key: ValueKey('webwork-source-${section.id}'),
      document: doc,
      section: section,
    );
    // D12 §3.3: a pointer that goes back into an editor ends the Explorer's
    // claim on the action focus, so the commands judge this section again.
    // A listener, not a gesture: it must not compete with the body's own.
    return Listener(
      onPointerDown: (_) => app.setTreeFocus(null),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _FrameBar(
            tab: tab,
            doc: doc,
            section: section,
            layout: layout,
            showToggle: section.type != WebworkSectionType.password,
            commands: _frameCommands,
          ),
          const Divider(height: 1),
          Expanded(
            child: switch (mode) {
              WebworkViewMode.rendered => _rendered(context, app, doc, section),
              WebworkViewMode.source => source,
              // Rendered where it was, the source opened beside it.
              WebworkViewMode.split => Row(
                  key: const Key('webwork-split-view'),
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(child: _rendered(context, app, doc, section)),
                    const VerticalDivider(width: 1),
                    Expanded(child: source),
                  ],
                ),
            },
          ),
        ],
      ),
    );
  }

  Widget _rendered(
    BuildContext context,
    WebworkAppState app,
    WebworkDocument doc,
    WebworkSection section,
  ) =>
      // The registered body, and the embedded slots it does not place
      // itself (D5 §1.1): a promoted item stays visible in its list.
      WebworkSectionBody(
        fillsHeight: true,
        data: WebworkContentViewContext(
          // Depth 0 — a tab draws the section *as itself*: no rebasing, no
          // indent, no headline in the body, because `_FrameBar` above
          // already names it. The §3.7 frame is for a section drawn inside
          // another's scope, which a tab is not.
          scope: app.renderScopeFor(doc),
          section: section,
          // The tab's own section seeds the D5 §6 path, so a section that
          // embeds *itself* is caught at the first hop rather than after
          // one pointless round of rendering.
          ancestors: {section.id},
          // D6 §5: the effective categories along the slot path this tab was
          // reached by — what an embed in the body renders under.
          categories: {
            for (final category in webworkFrameCategories(
              doc,
              section,
              app.treeBuilder.pathTo(doc, section.id, resolver: app.resolver),
              documentDefaults: app.categoryDefaults,
            ))
              category.name,
          },
          annotations: app.annotationsFor(tab.documentLocator),
          author: app.annotations?.author ?? WebworkIdentity.unknownAuthorId,
          // No stamp bump here any more: the body write itself went
          // through the §2.3 mutation API, which owns `modified`. Stamping
          // again from the frame would be the second write path seam S8
          // exists to prevent — and would move the stamp even for a view
          // that reported a change it did not make.
          // D2 §4.1's block anchor, and the **only** place it is wired:
          // a tab is the one rendering a user edits, so it is the one
          // whose selection an annotation may anchor against. Every other
          // context keeps the discarding default.
          onBlockSelected: (blockId) => _reportBlockSelection(
            app,
            blockId == null
                ? null
                : WebworkBlockSelection(
                    documentLocator: tab.documentLocator,
                    sectionId: section.id,
                    blockId: blockId,
                  ),
          ),
          // D6 §4, wired where block selection is and for its reason: a
          // tab is the one rendering a user edits, so its body is the one
          // the formatting group may command.
          // D6 §3.2: the body's own "Embed section…" runs the shell's
          // flow, for this tab's section and the block the body names.
          onEmbedSection: (afterBlockId) => runWebworkEmbedSection(
            context,
            locator: tab.documentLocator,
            section: section,
            afterBlockId: afterBlockId,
          ),
          // D7 §5.3: a body's own commands in the frame's overflow menu too,
          // for a tablet, which has no right-click.
          onFrameCommands: _registerFrameCommands,
          // D12 §3.3: where the user is in the body, for the action table.
          onActionFocus: (focus) => _deferred(() =>
              app.reportBodyFocus(tab.documentLocator, section.id, focus)),
          // D12 §3.3: when a host draws the context menus, a body's menu is
          // asked of it at the focus the body names — the pointer is in the
          // editor, so the Explorer row no longer stands for the focus.
          onContextMenu: switch (app.contextMenuHost) {
            final host? => (focus, at, own) {
                app.setTreeFocus(null);
                app.reportBodyFocus(tab.documentLocator, section.id, focus);
                return host(WebworkContextMenuRequest(
                  context: context,
                  focus: WebworkActionFocus.forTab(app, tab),
                  at: at,
                  own: own,
                ));
              },
            null => null,
          },
          // D2 §7, D6 §4: the body's own undo and redo keys reach the
          // document's one history — the icon bar's, the shell's Ctrl-Z's
          // and Forge's `forge.edit.undo`'s — and no history of the body's.
          history: app.historyFor(tab.documentLocator),
          onRichTextBody: (body) => _deferred(() {
            if (body == null) {
              final held =
                  app.richText.sinkFor(tab.documentLocator, section.id);
              if (held != null) app.richText.withdraw(held);
            } else {
              app.richText.register(
                body,
                locator: tab.documentLocator,
                sectionId: section.id,
              );
            }
          }),
        ),
      );
}

class _FrameBar extends StatelessWidget {
  final WebworkTab tab;
  final WebworkDocument doc;
  final WebworkSection section;
  final WebworkLayoutMode layout;
  final bool showToggle;

  /// The body's commands, drawn as the overflow menu while there are any.
  final ValueListenable<WebworkFrameCommandSource?> commands;

  const _FrameBar({
    required this.tab,
    required this.doc,
    required this.section,
    required this.layout,
    required this.showToggle,
    required this.commands,
  });

  /// Below this the labelled toggle cannot be drawn without eating the whole
  /// bar, so the menu form takes over. Measured against the widest segment
  /// set ("Rendered"/"Source"/"Split") plus a breadcrumb rung worth seeing —
  /// a toggle that leaves no room for the path it belongs to is chrome about
  /// chrome.
  static const double _labelledToggleFloor = 440;

  /// Below this the first row has room for the compact toggle, the AI
  /// button and the overflow menu only, so a chipless section's `+add` is
  /// left out of it there — the source view still edits the list in a pane
  /// that narrow.
  static const double _addInBarFloor = _overflowFloor + _overflowWidth;

  /// Below this the row has room for the compact toggle and the AI button
  /// only, so the overflow menu is drawn only when the body registered
  /// commands of its own (D7 §5.3, as before the D12 §3.3 actions joined it).
  /// The shared actions stay reachable there from the icon bar, the
  /// Explorer's row menu and — hosted — Forge's menus.
  static const double _overflowFloor = 160;

  /// What the overflow menu takes from the row. Every frame wide enough has
  /// one: the D12 §3.3 actions apply to every section.
  static const double _overflowWidth = 48;

  /// What the `+add` icon takes from the row, toggle included in the sum.
  static const double _addWidth = 48;

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    final trail = app.treeBuilder.pathTo(
      doc,
      section.id,
      resolver: app.resolver,
    );
    final modes = webworkViewModesFor(layout);
    // With no badge row to end in, `+add` sits in this one instead: a row
    // drawn only to hold one button would cost every tab a line of editor.
    final badges = _FrameBadges.hasContent(app, tab, doc, section, trail);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      // The bar has to survive a pane one quarter of a 660 px window wide, so
      // neither half may be load-bearing on its natural width. The breadcrumb
      // scrolls instead of wrapping — a `Wrap` here is unbounded *vertically*,
      // which is the same bug turned ninety degrees: it grows a second line
      // rather than overflow, starving the editor body below it. The toggle
      // drops its labels rather than push the row past its constraint.
      child: LayoutBuilder(
        builder: (context, constraints) {
          final overflowInBar = constraints.maxWidth >= _overflowFloor;
          final addInBar = !badges && constraints.maxWidth >= _addInBarFloor;
          final labelled = constraints.maxWidth >=
              _labelledToggleFloor +
                  (overflowInBar ? _overflowWidth : 0) +
                  (addInBar ? _addWidth : 0);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: _Breadcrumb(tab: tab, trail: trail),
                  ),
                  if (showToggle)
                    !labelled
                        ? _CompactViewModeToggle(
                            tab: tab,
                            modes: modes,
                            current: webworkEffectiveViewMode(
                                tab.viewMode, section.type, layout),
                          )
                        : SegmentedButton<WebworkViewMode>(
                            key: const Key('webwork-view-mode'),
                            showSelectedIcon: false,
                            style: const ButtonStyle(
                              visualDensity: VisualDensity.compact,
                            ),
                            segments: [
                              for (final mode in modes)
                                ButtonSegment(
                                  value: mode,
                                  label: Text(_segmentLabel(mode)),
                                ),
                            ],
                            selected: {
                              webworkEffectiveViewMode(
                                  tab.viewMode, section.type, layout),
                            },
                            onSelectionChanged: (s) =>
                                app.workspace.setViewMode(tab, s.first),
                          ),
                  if (addInBar)
                    _AddCategoryButton(doc: doc, section: section, compact: true),
                  // The D13 §5 points, section-scoped because that is what they
                  // act on. Hides itself where AI can never apply (§4 password
                  // sections), disables itself where it merely cannot right now
                  // (§8).
                  WebworkAiActionButton(tab: tab),
                  // D33 §5.1 — Run lives in the section frame, never on the icon
                  // bar (D4 §2.4 keeps that fixed). Absent unless this build
                  // links a script host and this section is a `script` section.
                  WebworkScriptActionButton(tab: tab),
                  ValueListenableBuilder(
                    valueListenable: commands,
                    builder: (context, source, _) =>
                        source == null && !overflowInBar
                            ? const SizedBox.shrink()
                            : WebworkFrameOverflowMenu(
                                tab: tab,
                                source: source,
                              ),
                  ),
                ],
              ),
              if (badges)
                _FrameBadges(tab: tab, doc: doc, section: section, trail: trail),
            ],
          );
        },
      ),
    );
  }

  static String _segmentLabel(WebworkViewMode mode) => switch (mode) {
        WebworkViewMode.rendered => 'Rendered',
        WebworkViewMode.source => 'Source',
        WebworkViewMode.split => 'Split',
      };
}

/// The section frame's overflow menu (D7 §5.3, D12 §3.3): the shared
/// `webwork.*` actions offered at this tab's focus — everything but the
/// Structure group, which the icon bar carries — and then the commands the
/// body offers itself that are not in the table, grouped as their ids say.
///
/// Both lists are read when the menu opens, not when it was built: what
/// applies depends on where the body's cursor is at that moment.
class WebworkFrameOverflowMenu extends StatelessWidget {
  final WebworkTab tab;

  /// The body's own commands, or null when it registered none.
  final WebworkFrameCommandSource? source;

  const WebworkFrameOverflowMenu({super.key, required this.tab, this.source});

  @override
  Widget build(BuildContext context) =>
      PopupMenuButton<Future<void> Function()>(
        key: const Key('webwork-frame-overflow'),
        tooltip: 'More commands',
        icon: const Icon(Icons.more_vert),
        itemBuilder: (menuContext) {
          final app = WebworkAppState.of(context);
          final focus = WebworkActionFocus.forTab(app, tab);
          final items = <PopupMenuEntry<Future<void> Function()>>[];
          Object? group;
          void divide(Object next) {
            if (group != null && next != group) {
              items.add(const PopupMenuDivider());
            }
            group = next;
          }

          for (final action in webworkActionsAt(focus)) {
            if (action.group == WebworkActionGroup.structure) continue;
            divide(action.group);
            final reason = action.unavailable(app, focus);
            items.add(PopupMenuItem(
              key: Key('webwork-frame-command-${action.id}'),
              value: () => action.invoke(context, app, focus),
              enabled: reason == null,
              child: reason == null
                  ? Text(webworkSheetActionLabel(action, focus.cell))
                  : Tooltip(
                      message: reason,
                      child: Text(webworkSheetActionLabel(action, focus.cell)),
                    ),
            ));
          }
          final shared = {for (final a in webworkActions) a.id};
          for (final command in source?.call() ?? const <WebworkFrameCommand>[]) {
            if (shared.contains(command.id)) continue;
            divide(command.group);
            items.add(PopupMenuItem(
              key: Key('webwork-frame-command-${command.id}'),
              value: command.run,
              enabled: command.enabled,
              child: Text(command.label),
            ));
          }
          return items;
        },
        onSelected: (run) => run(),
      );
}

/// The view modes a tab may be switched to in [layout] (§1.3): the phone has
/// no room for two editors, so it toggles rendered and source only.
List<WebworkViewMode> webworkViewModesFor(WebworkLayoutMode layout) =>
    layout == WebworkLayoutMode.phone
        ? const [WebworkViewMode.rendered, WebworkViewMode.source]
        : WebworkViewMode.values;

/// One category chip of the frame: its name, and whether it reached the
/// section by inheritance rather than from the section's own list.
typedef WebworkFrameCategory = ({String name, bool inherited});

/// The effective categories of [section] along [trail] (D2 §3.3), each marked
/// as set here or inherited (W3).
///
/// The parent context is resolved hop by hop down [trail] from
/// [documentDefaults] — the slot path the tab was reached by, which is what
/// "effective" means for a section with more than one parent. A hop outside
/// [document] (a cross-document node) is not followed: a referenced
/// section's category context belongs to its own document, as the resolver
/// says.
///
/// A name is **inherited** when it is in the parent context and the section's
/// own list did not name it: every name when the list is empty (inherit
/// mode), none when the list has no prefixed entry (replace mode cuts the
/// inheritance), and in modify mode the names that survived from above
/// without a `+name` or bare entry of their own.
List<WebworkFrameCategory> webworkFrameCategories(
  WebworkDocument document,
  WebworkSection section,
  List<WebworkTreeNode> trail, {
  Set<String> documentDefaults = const {},
}) {
  const resolver = WebworkCategoryResolver();
  var parent = <String>{...documentDefaults};
  try {
    for (final node in trail) {
      if (node.sectionId == section.id) break;
      final ancestor = document.sections[node.sectionId];
      if (ancestor == null) continue;
      parent = resolver.apply(ancestor.categories, parent);
    }
    final effective = resolver.apply(section.categories, parent);
    final own = section.categories;
    final replaces =
        own.isNotEmpty && !own.any((c) => c.startsWith('+') || c.startsWith('-'));
    final named = {
      for (final entry in own)
        if (!entry.startsWith('-'))
          entry.startsWith('+') ? entry.substring(1) : entry,
    };
    return [
      for (final name in effective)
        (
          name: name,
          inherited: !replaces && parent.contains(name) && !named.contains(name),
        ),
    ];
  } on FormatException {
    // A hand-broken name somewhere up the path: show the section's own list
    // verbatim rather than nothing, so the chip row still says something
    // true about this section.
    return [
      for (final name in section.categories) (name: name, inherited: false),
    ];
  }
}

/// The frame's second row (W3): the section's category chips, then its
/// annotation counts. Absent when there is neither — a row that is always
/// present and usually blank costs every tab a line of editor.
///
/// One horizontally scrolling line, for the reason the breadcrumb is one: a
/// pane may be a quarter of a narrow window, and a `Wrap` here would grow
/// downward into the body instead.
class _FrameBadges extends StatelessWidget {
  final WebworkTab tab;
  final WebworkDocument doc;
  final WebworkSection section;
  final List<WebworkTreeNode> trail;

  const _FrameBadges({
    required this.tab,
    required this.doc,
    required this.section,
    required this.trail,
  });

  /// Whether the row has anything to show: a category or a non-zero count.
  static bool hasContent(
    WebworkAppState app,
    WebworkTab tab,
    WebworkDocument doc,
    WebworkSection section,
    List<WebworkTreeNode> trail,
  ) =>
      webworkFrameCategories(doc, section, trail,
              documentDefaults: app.categoryDefaults)
          .isNotEmpty ||
      _counts(app, tab, section).isNotEmpty;

  static List<(IconData, int, String, String)> _counts(
    WebworkAppState app,
    WebworkTab tab,
    WebworkSection section,
  ) {
    // The folder's store when one is open; nothing to count otherwise.
    final annotations =
        app.annotationsFor(tab.documentLocator)?.annotationsFor(section.id);
    return [
      if (annotations != null) ...[
        (Icons.chat_bubble_outline, annotations.comments.length, 'comments',
            'comment'),
        (Icons.check_box_outlined, annotations.todos.length, 'todos', 'todo'),
        (Icons.event_outlined, annotations.appointments.length,
            'appointments', 'appointment'),
      ],
    ].where((c) => c.$2 > 0).toList();
  }

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    final categories = webworkFrameCategories(
      doc,
      section,
      trail,
      documentDefaults: app.categoryDefaults,
    );
    final counts = _counts(app, tab, section);
    if (categories.isEmpty && counts.isEmpty) return const SizedBox.shrink();

    final theme = Theme.of(context);
    final style = theme.textTheme.labelSmall;
    return Padding(
      key: const Key('webwork-frame-badges'),
      padding: const EdgeInsets.only(top: 2),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            if (categories.isNotEmpty) ...[
              Icon(Icons.sell_outlined, size: 14, color: theme.hintColor),
              const SizedBox(width: 4),
            ],
            for (final category in categories)
              Padding(
                padding: const EdgeInsets.only(right: 4),
                child: Tooltip(
                  message: category.inherited
                      ? 'Inherited from an enclosing section'
                      : 'Set on this section',
                  child: Container(
                    key: Key('webwork-frame-category-'
                        '${category.inherited ? 'inherited' : 'own'}-'
                        '${category.name}'),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                    decoration: BoxDecoration(
                      // Own chips are filled; inherited ones are an outline
                      // only, in the hint colour, so the eye reads them as
                      // context rather than as something set here.
                      color: category.inherited
                          ? null
                          : theme.colorScheme.secondaryContainer,
                      border: Border.all(
                        color: category.inherited
                            ? theme.hintColor
                            : theme.colorScheme.secondaryContainer,
                      ),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          category.name,
                          style: category.inherited
                              ? style?.copyWith(
                                  fontStyle: FontStyle.italic,
                                  color: theme.hintColor,
                                )
                              : style?.copyWith(
                                  color:
                                      theme.colorScheme.onSecondaryContainer,
                                ),
                        ),
                        // W3's `×`, on the section's own chips only: an
                        // inherited category is removed where it is set.
                        if (!category.inherited) ...[
                          const SizedBox(width: 2),
                          InkWell(
                            key: Key('webwork-frame-category-remove-'
                                '${category.name}'),
                            onTap: () => webworkEditSectionCategories(
                              doc,
                              {section.id},
                              remove: [category.name],
                            ),
                            child: Icon(
                              Icons.close,
                              size: 12,
                              color: theme.colorScheme.onSecondaryContainer,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            _AddCategoryButton(doc: doc, section: section, compact: false),
            for (final (icon, count, kind, one) in counts)
              Tooltip(
                message: '$count ${count == 1 ? one : kind}',
                child: Padding(
                  key: Key('webwork-frame-$kind'),
                  padding: const EdgeInsets.only(left: 8),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(icon, size: 14),
                      const SizedBox(width: 2),
                      Text('$count', style: style),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// W3's `+add`: asks for a category name and adds it to the section's
/// effective set, as one undo entry.
///
/// Through the Explorer's bulk-category edit with a one-section selection, so
/// the list keeps its D2 §3.1 mode exactly as a bulk edit keeps it — an
/// inheriting list gains `+name` rather than becoming a replace list that
/// cuts everything it inherited.
class _AddCategoryButton extends StatelessWidget {
  final WebworkDocument doc;
  final WebworkSection section;

  /// The icon-only form, for the frame's first row.
  final bool compact;

  const _AddCategoryButton({
    required this.doc,
    required this.section,
    required this.compact,
  });

  Future<void> _add(BuildContext context) async {
    final name = await showWebworkAddCategoryDialog(context);
    if (name == null) return;
    webworkEditSectionCategories(doc, {section.id}, add: [name]);
  }

  @override
  Widget build(BuildContext context) => compact
      ? IconButton(
          key: const Key('webwork-frame-category-add'),
          visualDensity: VisualDensity.compact,
          tooltip: 'Add a category',
          icon: const Icon(Icons.new_label_outlined, size: 18),
          onPressed: () => _add(context),
        )
      : InkWell(
          key: const Key('webwork-frame-category-add'),
          onTap: () => _add(context),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text(
              '+add',
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: Theme.of(context).colorScheme.primary,
              ),
            ),
          ),
        );
}

/// Asks for one category name and answers it, or null when dismissed. A name
/// D2 §3.2 refuses is refused here with the reason, before anything is
/// written.
Future<String?> showWebworkAddCategoryDialog(BuildContext context) =>
    showDialog<String>(
      context: context,
      builder: (context) => const _AddCategoryDialog(),
    );

class _AddCategoryDialog extends StatefulWidget {
  const _AddCategoryDialog();

  @override
  State<_AddCategoryDialog> createState() => _AddCategoryDialogState();
}

class _AddCategoryDialogState extends State<_AddCategoryDialog> {
  final _name = TextEditingController();
  String? _problem;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _apply() {
    final name = _name.text.trim();
    final problem = name.isEmpty
        ? 'Name the category to add.'
        : webworkCategoryProblem(name);
    if (problem != null) {
      setState(() => _problem = problem);
      return;
    }
    Navigator.pop(context, name);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    key: const Key('webwork-frame-category-add-dialog'),
    title: const Text('Add a category'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          key: const Key('webwork-frame-category-add-field'),
          controller: _name,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'docs/api'),
          onSubmitted: (_) => _apply(),
        ),
        if (_problem != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              _problem!,
              key: const Key('webwork-frame-category-add-problem'),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        key: const Key('webwork-frame-category-add-apply'),
        onPressed: _apply,
        child: const Text('Add'),
      ),
    ],
  );
}

/// The section path as one scrollable line.
///
/// Scrolled [reverse]d so the *tail* — the section actually open — stays in
/// view when the trail is longer than the pane. The rungs a reader can afford
/// to lose are the ancestors, not the place they are standing.
class _Breadcrumb extends StatelessWidget {
  final WebworkTab tab;
  final List<WebworkTreeNode> trail;

  const _Breadcrumb({required this.tab, required this.trail});

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      reverse: true,
      child: Row(
        children: [
          for (var i = 0; i < trail.length; i++) ...[
            if (i > 0) const Icon(Icons.chevron_right, size: 14),
            InkWell(
              onTap: () => app.workspace.openSection(
                locator: tab.documentLocator,
                sectionId: trail[i].sectionId,
              ),
              child: Text(
                trail[i].headline,
                maxLines: 1,
                softWrap: false,
                style: Theme.of(context).textTheme.labelMedium,
              ),
            ),
          ],
          // D4 §6.2: the last crumb drops down its siblings.
          WebworkBreadcrumbSiblings(tab: tab, trail: trail),
        ],
      ),
    );
  }
}

/// The view-mode toggle for panes too narrow for labels: one icon that opens
/// the modes as a menu, carrying the same key so the toggle is one contract
/// at every width rather than two widgets a caller has to know about.
class _CompactViewModeToggle extends StatelessWidget {
  final WebworkTab tab;
  final List<WebworkViewMode> modes;
  final WebworkViewMode current;

  const _CompactViewModeToggle({
    required this.tab,
    required this.modes,
    required this.current,
  });

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    return PopupMenuButton<WebworkViewMode>(
      key: const Key('webwork-view-mode'),
      tooltip: 'View mode: ${current.label}',
      icon: Icon(webworkViewModeIcon(current), size: 18),
      onSelected: (mode) => app.workspace.setViewMode(tab, mode),
      itemBuilder: (context) => [
        for (final mode in modes)
          CheckedPopupMenuItem(
            key: Key('webwork-view-mode-${mode.name}'),
            value: mode,
            checked: mode == current,
            child: Text(mode.label),
          ),
      ],
    );
  }
}

/// The icon a view mode is drawn with, wherever it is drawn.
IconData webworkViewModeIcon(WebworkViewMode mode) => switch (mode) {
      WebworkViewMode.rendered => Icons.article_outlined,
      WebworkViewMode.source => Icons.code,
      WebworkViewMode.split => Icons.vertical_split_outlined,
    };

/// Hands a reported block selection to the shell, deferring it out of a build.
///
/// The four reporters are driven by their editors' own notifiers — a
/// `ValueNotifier<Selection?>`, a `PlutoGridStateManager`, a `FocusNode` — and
/// those fire whenever the editor decides, including from inside a build or
/// layout pass. [WebworkAppState.setBlockSelection] notifies its listeners, so
/// a report arriving mid-build would mark the tree dirty while it is being
/// built, which Flutter treats as an error.
///
/// Deferring is done **here rather than in each reporter** because this is the
/// only consumer that cares: the default `onBlockSelected` discards, and an
/// editor has no business knowing what the shell does with its report. One
/// place also means one behaviour — four independently-written frame guards
/// would be four chances to omit one, and the omission only shows up under the
/// particular timing that triggers it.
void _reportBlockSelection(WebworkAppState app, WebworkBlockSelection? value) =>
    _deferred(() => app.setBlockSelection(value));

/// Runs [report] now, or after the frame when one is being built.
void _deferred(VoidCallback report) {
  final phase = SchedulerBinding.instance.schedulerPhase;
  if (phase == SchedulerPhase.idle ||
      phase == SchedulerPhase.postFrameCallbacks) {
    report();
    return;
  }
  SchedulerBinding.instance.addPostFrameCallback((_) => report());
}
