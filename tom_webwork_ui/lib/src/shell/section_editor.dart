import 'package:flutter/scheduler.dart';
import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import '../ai/ai_actions.dart';
import '../collaboration/annotation_editors.dart';
import '../content/content_view_registry.dart';
import '../content/section_renderer.dart';
import '../controller/workspace_controller.dart';
import '../navigation/tree.dart';
import '../scripting/script_actions.dart';
import '../structure/structure_flow.dart';
import 'app_state.dart';

/// The common section-editor frame (spec_app_shell §1.2, Option C): breadcrumb
/// + view-mode toggle chrome around a pluggable per-type body from the
/// [WebworkContentViewRegistry]. Password sections never expose a source view
/// (§1.3), so the toggle is hidden for them.
class WebworkSectionEditor extends StatelessWidget {
  final WebworkTab tab;

  const WebworkSectionEditor({super.key, required this.tab});

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    final doc = app.workspace.documentFor(tab);
    final section = app.workspace.sectionFor(tab);
    if (doc == null || section == null) {
      return const Center(child: Text('This section is no longer available.'));
    }
    final isPassword = section.type == WebworkSectionType.password;
    final mode = isPassword ? WebworkViewMode.rendered : tab.viewMode;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _FrameBar(
          tab: tab,
          doc: doc,
          section: section,
          showToggle: !isPassword,
        ),
        const Divider(height: 1),
        Expanded(
          // The registered body, and the embedded slots it does not place
          // itself (D5 §1.1): a promoted item stays visible in its list.
          child: WebworkSectionBody(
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
              mode: mode,
              annotations: app.annotationsFor(tab.documentLocator),
              author:
                  app.annotations?.author ?? WebworkIdentity.unknownAuthorId,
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
              onRichTextBody: (body) => _deferred(() {
                if (body == null) {
                  final held = app.richText.sinkFor(
                      tab.documentLocator, section.id);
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
          ),
        ),
      ],
    );
  }
}

class _FrameBar extends StatelessWidget {
  final WebworkTab tab;
  final WebworkDocument doc;
  final WebworkSection section;
  final bool showToggle;

  const _FrameBar({
    required this.tab,
    required this.doc,
    required this.section,
    required this.showToggle,
  });

  /// Below this the labelled two-segment toggle cannot be drawn without eating
  /// the whole bar, so the icon form takes over. Measured against the widest
  /// segment pair ("Rendered"/"Source") plus a breadcrumb rung worth seeing —
  /// a toggle that leaves no room for the path it belongs to is chrome about
  /// chrome.
  static const double _labelledToggleFloor = 320;

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    final trail = app.treeBuilder.pathTo(
      doc,
      section.id,
      resolver: app.workspace.resolver,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      // The bar has to survive a pane one quarter of a 660 px window wide, so
      // neither half may be load-bearing on its natural width. The breadcrumb
      // scrolls instead of wrapping — a `Wrap` here is unbounded *vertically*,
      // which is the same bug turned ninety degrees: it grows a second line
      // rather than overflow, starving the editor body below it. The toggle
      // drops its labels rather than push the row past its constraint.
      child: LayoutBuilder(
        builder: (context, constraints) => Row(
          children: [
            Expanded(
              child: _Breadcrumb(tab: tab, trail: trail),
            ),
            if (showToggle)
              constraints.maxWidth < _labelledToggleFloor
                  ? _CompactViewModeToggle(tab: tab)
                  : SegmentedButton<WebworkViewMode>(
                      key: const Key('webwork-view-mode'),
                      showSelectedIcon: false,
                      style: const ButtonStyle(
                        visualDensity: VisualDensity.compact,
                      ),
                      segments: const [
                        ButtonSegment(
                          value: WebworkViewMode.rendered,
                          label: Text('Rendered'),
                        ),
                        ButtonSegment(
                          value: WebworkViewMode.source,
                          label: Text('Source'),
                        ),
                      ],
                      selected: {tab.viewMode},
                      onSelectionChanged: (s) =>
                          app.workspace.setViewMode(tab, s.first),
                    ),
            // The D13 §5 points, section-scoped because that is what they act
            // on. Hides itself where AI can never apply (§4 password sections),
            // disables itself where it merely cannot right now (§8).
            WebworkAiActionButton(tab: tab),
            // D33 §5.1 — Run lives in the section frame, never on the icon
            // bar (D4 §2.4 keeps that fixed). Absent unless this build links a
            // script host and this section is a `script` section.
            WebworkScriptActionButton(tab: tab),
          ],
        ),
      ),
    );
  }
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
        ],
      ),
    );
  }
}

/// The view-mode toggle for panes too narrow for labels: one icon that flips
/// the mode, carrying the same key so the toggle is one contract at every
/// width rather than two widgets a caller has to know about.
class _CompactViewModeToggle extends StatelessWidget {
  final WebworkTab tab;

  const _CompactViewModeToggle({required this.tab});

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    final source = tab.viewMode == WebworkViewMode.source;
    return IconButton(
      key: const Key('webwork-view-mode'),
      visualDensity: VisualDensity.compact,
      isSelected: source,
      tooltip: source ? 'Show rendered view' : 'Show source view',
      icon: Icon(source ? Icons.code : Icons.article_outlined, size: 18),
      onPressed: () => app.workspace.setViewMode(
        tab,
        source ? WebworkViewMode.rendered : WebworkViewMode.source,
      ),
    );
  }
}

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
