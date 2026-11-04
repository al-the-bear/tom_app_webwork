import 'package:flutter/material.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import '../actions/action_focus.dart';
import '../actions/context_menu_seam.dart';
import 'history_commands.dart';
import 'render_scope.dart';
import 'rich_text_commands.dart';
import '../shell/section_source_view.dart';

/// The data a content-type body editor needs to render one open tab
/// (spec_app_shell §1.2, Option C: one common section frame, pluggable bodies).
///
/// The shell owns the section-frame chrome (headline, breadcrumb, view-mode
/// toggle) and the §1.3 source view, which is the section's canonical fragment
/// for every type alike; a registered [WebworkContentViewBuilder] supplies only
/// the rendered *body* for the section's [WebworkSectionType].
class WebworkContentViewContext {
  /// Where this rendering is rooted, which registry dispatches it, and how a
  /// `$ref` resolves — see [WebworkRenderScope].
  ///
  /// On the context because a body that draws an embedded section needs all
  /// three, and a builder that had to reassemble them from the shell would be
  /// the second place the recursion's wiring is decided.
  final WebworkRenderScope scope;

  final WebworkSection section;

  /// The document this rendering is rooted in — [WebworkRenderScope.document].
  WebworkDocument get document => scope.document;

  /// The §3.7 rendered headline level of [section].
  ///
  /// **Zero means "at its own scope"**: a tab, and a D5 §5 merge pane, draw a
  /// section as itself, so a heading stored at level L renders at level L and
  /// nothing is indented. A section drawn *inside* a host — an embed, a
  /// spreadsheet cell, a board overlay — gets the host's level plus one, and a
  /// stored heading rebases by that much.
  ///
  /// Only the types that *have* headings read it. A checklist and a calendar
  /// legitimately ignore it, which is not the same as a type forgetting to:
  /// there is nothing in either body whose level could rebase.
  final int depth;

  /// The section ids on the path from the root of this rendering to [section],
  /// inclusive — D5 §6's cycle guard.
  ///
  /// A `$ref` graph may legitimately contain a cycle: `$ref`s are transclusion,
  /// not containment, and two sections referencing each other is a thing the
  /// format permits and a user may well want. What a *renderer* cannot do is
  /// follow one, and before this the recursion had no memory at all — a section
  /// embedding itself recursed until the stack ran out.
  ///
  /// Carried on the context rather than in the frame's own state because the
  /// recursion goes **through** a registered body: a text body draws the embed
  /// block, so the path has to survive the hop out of the frame and back.
  final Set<String> ancestors;

  /// The effective categories of [section] **along this rendering's path**
  /// (D2 §3.3, D6 §5).
  ///
  /// Categories are path-dependent and section-level — a body has no
  /// per-block categories — so a section embedded in a host renders under the
  /// host path's effective set, with its own list applied on top, and not
  /// under whatever path its own document happens to give it. A tab resolves
  /// it down the slot path it was reached by; the §3.7 frame resolves an
  /// embed's from its host's ([webworkEffectiveCategories]) and hands it on,
  /// so a nested embed composes the same way.
  final Set<String> categories;

  /// Called by a body editor when the user edits [section], or null when the
  /// host has nothing to do with that.
  ///
  /// **Optional, and null in every context but one.** A tab does not want it:
  /// the write went through the §2.3 mutation API, so the document's dirty
  /// flag, the D2 §5 index and the shell's repaint all follow from the §8.2
  /// stream, and a callback restating that would be the second
  /// change-propagation channel §8.2 says does not exist. The D5 §5 merge
  /// view is the exception, and it is not asking about the document at all —
  /// its result pane is hand-editable and the *resolution* has to record that
  /// the user touched it.
  final VoidCallback? onChanged;


  /// Renders the section without any editing affordance.
  ///
  /// The D5 §5 merge view shows three *versions* of one section, each in the
  /// section's own content type, and none of them is editable — base and
  /// theirs are history, ours is what the merge already rejected. Rather than
  /// grow a second, read-only renderer per content type (which would drift
  /// from the real one and be wrong exactly where it matters — in a conflict),
  /// the one registered builder takes a flag. A builder that ignores it is a
  /// bug in that builder, not a reason for a parallel hierarchy.
  ///
  /// [onChanged] is never called when this is true.
  final bool readOnly;

  /// The D11 store for the folder this document lives in, or null when the
  /// composition root wired no collaboration backend.
  ///
  /// On the context rather than fetched per content type, because two of them
  /// need it for two different reasons — the calendar for §6.1 sidecar
  /// appointments, the board for anchored todos — and a type that reached for
  /// it itself would have to know how the shell holds it. Null-tolerant by
  /// design: `WebworkEventIndex` and `WebworkTodoIndex` both take a nullable
  /// store, so a type passes this straight through.
  ///
  /// The D8 §4 checklist deliberately does **not** take it. A checklist is the
  /// editor for one section's *body* list; an anchored todo is attached to a
  /// section from outside and is not a member of that list. Rendering the two
  /// in one column would make "delete this row" mean two different writes
  /// depending on which row it was — which is exactly the distinction the board
  /// makes explicit by routing every write through `WebworkTodoIndex`.
  ///
  /// Always null when [readOnly]: the merge view shows three *historical*
  /// versions of a section, and annotations are anchored on the section's
  /// present, not on any of them.
  final WebworkAnnotationStore? annotations;

  /// Who an annotation this view writes is attributed to (D11 §1.2, D3 §1.2
  /// `identity`).
  ///
  /// Beside [annotations] rather than reached for separately, because the two
  /// are one capability: a view that can write an annotation needs both, and a
  /// view that has the store and not the author writes an unattributed one —
  /// which §7.2 merges on and a three-way merge view cannot read.
  ///
  /// Defaults to [TomIdentity.unknownAuthorId] rather than being nullable:
  /// D11 §1.2 makes `author` REQUIRED, so there is no "no author" to express,
  /// and a sentinel that travels is better than two spellings of absence for a
  /// merge to disagree about.
  final String author;

  /// Reports the block this view has selected (D2 §4.1), or clears the report
  /// with null.
  ///
  /// The block id is the **content type's own** and opaque to the shell — a D6
  /// node id, a `A1` cell reference, a checklist item's uuid, an appointment's
  /// uuid. Each type must report the id `webworkSectionPlainText` resolves for
  /// its type, or the panel's quote affordance silently yields nothing.
  ///
  /// Defaults to discarding, and the default is what every *non-tab* rendering
  /// keeps. A merge pane and an embed are read-only views of a section that is
  /// being shown rather than edited, and a selection reported from one would
  /// anchor a comment against a place the user is not annotating from.
  ///
  /// **Blur does not clear.** Writing a comment means focusing the panel's
  /// text field, which blurs the editor — so a view that cleared on losing
  /// focus would make block anchoring unreachable again, which is the defect
  /// this seam exists to remove. A view clears on `dispose`: its tab closed,
  /// or its section was replaced.
  final ValueChanged<String?> onBlockSelected;

  /// Hands the shell this view's rich-text body (D6 §4), or withdraws it with
  /// null.
  ///
  /// A view with a multi-line rich-text body calls it when the body is given a
  /// selection and again, with null, when the view goes away. The formatting
  /// group of the icon bar then commands that body. Defaults to discarding,
  /// which every rendering but a tab's keeps: an embed and a merge pane are
  /// read-only, and there is nothing in them to format.
  final ValueChanged<WebworkRichTextCommandSink?> onRichTextBody;

  /// The document's D2 §7 history, for the undo and redo keys a body answers
  /// itself — or null where the body has no history to reach.
  ///
  /// A body that comes with an editor package keeps **no history of its
  /// own**: the shell records every write on one stack per document, and a
  /// second stack inside the body is an undo of a different record (D6 §4).
  /// The body's undo and redo keys call this sink instead, and the body
  /// reconciles with what the stack wrote, as it does for any write it did
  /// not make.
  ///
  /// Bound only for a tab's body, which is the rendering a user edits. Null
  /// for an embed and a merge pane: the first is read-only, and the second
  /// edits a resolution that is not the document's history to record. A body
  /// given no sink answers its undo keys with nothing and lets them pass to
  /// the shell, whose own binding reaches the active tab's history.
  final WebworkHistoryCommandSink? history;

  /// Asks the shell to embed a section into [section] (D6 §3.2), after the
  /// block named, or at the end when it names none. Null when there is no
  /// shell to ask.
  ///
  /// The body does not insert the embed itself. An embed is a reference, and
  /// a reference is a child slot **and** its place in the body, written as one
  /// undo group by core (D5 §3.2); the section picker, the cycle check and the
  /// form of the locator are the shell's. A body that put the block in on its
  /// own would leave a place with no slot behind it.
  ///
  /// Null in every rendering but a tab's, so a body offers the command only
  /// where it is the section's own editor.
  final Future<void> Function(String? afterBlockId)? onEmbedSection;

  /// Hands the section frame this body's commands for its overflow menu, and
  /// answers how to take them back. Null where there is no frame to hold them.
  ///
  /// D7 §5.3 puts a body's own commands — a sheet's row and column commands,
  /// *Embed section in cell…*, *Clear cell* — in the frame's overflow menu as
  /// well as in the body's context menu, because a context menu is a
  /// right-click and a tablet has none. The body registers a
  /// [WebworkFrameCommandSource] rather than a list: what applies depends on
  /// where the body's cursor is when the menu opens, not when it registered.
  ///
  /// The returned callback withdraws exactly this registration, so a body that
  /// is replaced cannot withdraw the commands of the body replacing it.
  final VoidCallback Function(WebworkFrameCommandSource source)? onFrameCommands;

  /// Reports where the user is inside this body, and the `webwork.*` actions
  /// the body performs itself, for the D12 §3.3 action table — or withdraws
  /// the report with null. Discards by default: only a tab's body is a place
  /// both hosts' commands act on.
  final ValueChanged<WebworkBodyFocus?> onActionFocus;

  /// Where a body's context menu is drawn when a host draws it (D12 §3.3):
  /// the body reports the unit under the pointer, the position and its own
  /// commands there instead of opening its menu. Null — the standalone app —
  /// and the body draws its own menu as it always has.
  final WebworkBodyContextMenu? onContextMenu;

  /// The block this rendering opens **on** (D2 §4.1 block id, opaque to the
  /// shell like [onBlockSelected]'s), or null.
  ///
  /// The D8 §7.2 overlay sets it: tapping an item card opens the owning todo
  /// section "with the item focused", and the card knows the item while only
  /// the checklist knows what focusing a row means — so the id travels here
  /// and the body decides. A body without blocks ignores it; a body that has
  /// them shows that block on screen and marks it. Not carried by [embed]:
  /// the focus is the host's answer to one gesture, not a property of every
  /// section drawn inside it.
  final String? focusBlockId;

  const WebworkContentViewContext({
    required this.scope,
    required this.section,
    this.depth = 0,
    this.ancestors = const {},
    this.categories = const {},
    this.readOnly = false,
    this.onChanged,
    this.annotations,
    this.author = TomIdentity.unknownAuthorId,
    this.onBlockSelected = _discardBlockSelection,
    this.onRichTextBody = _discardRichTextBody,
    this.history,
    this.onEmbedSection,
    this.onFrameCommands,
    this.onActionFocus = _discardActionFocus,
    this.onContextMenu,
    this.focusBlockId,
  });

  /// The same rendering, for [section] one level deeper — what a host builds
  /// to draw a section embedded inside the one it is drawing.
  ///
  /// Read-only and annotation-free by construction (D6 §3.3). An embed is a
  /// *view* of a section that lives somewhere else: editing it here would write through a
  /// host that does not own it, and an annotation is anchored on the section's
  /// own frame rather than on every place it happens to appear.
  WebworkContentViewContext embed(WebworkSection section, {int? depth}) =>
      WebworkContentViewContext(
        scope: scope,
        section: section,
        depth: depth ?? this.depth + 1,
        ancestors: {...ancestors, this.section.id},
        categories: webworkEffectiveCategories(section, categories),
        readOnly: true,
      );
}

/// [section]'s effective categories under the [inherited] set of the path
/// it is drawn on (D2 §3.3 mode rules, D6 §5).
///
/// A hand-broken name in the section's list is not a reason to draw nothing:
/// the list's plain names stand in for the set, as the frame's chip row does.
Set<String> webworkEffectiveCategories(
  WebworkSection section,
  Set<String> inherited,
) {
  try {
    return const WebworkCategoryResolver().apply(section.categories, inherited);
  } on FormatException {
    return {
      for (final name in section.categories)
        if (!name.startsWith('-')) name.startsWith('+') ? name.substring(1) : name,
    };
  }
}

/// One command a body offers in the section frame's overflow menu (D7 §5.3).
class WebworkFrameCommand {
  /// Stable id, also the menu item's key (`webwork-frame-command-<id>`). The
  /// part before the first `.` names the command's group; a menu draws a
  /// divider where the group changes.
  final String id;

  final String label;

  /// Whether it applies where the body's cursor is now. A disabled command is
  /// listed, so the menu has the same shape wherever it is opened.
  final bool enabled;

  final Future<void> Function() run;

  final String? _group;

  const WebworkFrameCommand({
    required this.id,
    required this.label,
    required this.run,
    this.enabled = true,
    String? group,
  }) : _group = group;

  /// The group a menu divides by: the one given, else the part of [id]
  /// before its first `.`.
  String get group {
    final given = _group;
    if (given != null) return given;
    final dot = id.indexOf('.');
    return dot < 0 ? id : id.substring(0, dot);
  }
}

/// The commands a body offers at the moment its frame's menu opens.
typedef WebworkFrameCommandSource = List<WebworkFrameCommand> Function();

/// The default [WebworkContentViewContext.onBlockSelected] — a rendering that
/// is not the one being edited reports nothing.
void _discardBlockSelection(String? blockId) {}

void _discardRichTextBody(WebworkRichTextCommandSink? body) {}

void _discardActionFocus(WebworkBodyFocus? focus) {}

/// Builds the body widget for one section. The heavy content packages
/// (`tom_webwork_documents`, `_spreadsheets`, `_calendars`, …) register these
/// so the shell never hard-depends on `appflowy_editor` / `pluto_grid` /
/// `table_calendar` — the seam that keeps `tom_webwork_ui` on
/// `tom_webwork_core` alone.
typedef WebworkContentViewBuilder = Widget Function(
  BuildContext context,
  WebworkContentViewContext data,
);

/// A registry of per-type body editors (spec_app_shell §1.2). Types without a
/// registered builder fall back to a read-only YAML/plain view so the shell is
/// always functional, even before a content package is wired in.
class WebworkContentViewRegistry {
  final Map<WebworkSectionType, WebworkContentViewBuilder> _builders = {};
  final Set<WebworkSectionType> _placesEmbeds = {};
  WebworkContentViewBuilder? _fallback;

  /// Registers [builder] for [type], replacing any previous registration.
  ///
  /// [placesEmbeds] says the body draws the section's embedded child slots
  /// itself — a container's body, whose children are its content — so
  /// [WebworkSectionBody] draws no slot list below it. Every other body
  /// places only the references it marks in its content (D5 §1.1).
  void register(
    WebworkSectionType type,
    WebworkContentViewBuilder builder, {
    bool placesEmbeds = false,
  }) {
    _builders[type] = builder;
    if (placesEmbeds) {
      _placesEmbeds.add(type);
    } else {
      _placesEmbeds.remove(type);
    }
  }

  /// Whether the body registered for [type] draws its embedded child slots.
  bool placesEmbeds(WebworkSectionType type) => _placesEmbeds.contains(type);

  /// Overrides the built-in read-only fallback used for unregistered types.
  set fallback(WebworkContentViewBuilder builder) => _fallback = builder;

  @visibleForTesting
  bool hasBuilderFor(WebworkSectionType type) => _builders.containsKey(type);

  /// Builds the body for [data], using the registered builder for its type or
  /// the fallback.
  ///
  /// An opaque section (D6 §1) is always [WebworkUnsupportedTypeBody]: there
  /// is no content package for a type this build does not know, and the
  /// placeholder is not something a composition root may replace with an
  /// editor — an opaque section is never edited.
  Widget build(BuildContext context, WebworkContentViewContext data) {
    if (data.section.isOpaque) return WebworkUnsupportedTypeBody(data: data);
    final builder = _builders[data.section.type] ??
        _fallback ??
        _defaultFallback;
    return builder(context, data);
  }

  static Widget _defaultFallback(
    BuildContext context,
    WebworkContentViewContext data,
  ) =>
      WebworkFallbackSectionBody(data: data);
}

/// The body of an opaque section (D6 §1): the "unsupported type" placeholder.
///
/// It names the type it does not know and says the section is kept as it was
/// read. It draws nothing of the stored fragment — a later build's fields mean
/// what that build says, and a dump would invite reading them as this one's —
/// and offers no editing affordance, in a tab or in an embed alike. The source
/// view shows the fragment, read-only.
class WebworkUnsupportedTypeBody extends StatelessWidget {
  final WebworkContentViewContext data;

  const WebworkUnsupportedTypeBody({super.key, required this.data});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final section = data.section;
    return Container(
      key: const Key('webwork-unsupported-type'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        border: Border.all(color: theme.colorScheme.outlineVariant),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.extension_off_outlined,
            size: 18,
            color: theme.colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  webworkUnsupportedTypeLabel(section.typeName),
                  style: theme.textTheme.bodyMedium
                      ?.copyWith(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 4),
                Text(
                  'This section was written by a version of Webwork that '
                  'knows the type "${section.typeName}". It is kept exactly '
                  'as it was read, and saved unchanged.',
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The built-in read-only body used when no content package has registered an
/// editor for a section's type. It says so, and shows the section's YAML
/// fragment exactly as the per-tab Source view does
/// (`webworkSectionSourceText`, the codec's own text), monospaced and
/// read-only — never a Dart `Map.toString`, and never anything of a password
/// section, which gets a notice instead (S9).
///
/// **It reports no D2 §4.1 block selection**, because a fragment has no units
/// to select. In wave 1 it draws `dataset`, whose editor is D25 (wave 2), and a
/// `password` section in a build with no D10 body. A password has no
/// anchorable unit at all (D10 §7 forbids a field anchor); a `dataset` **does**
/// have one, the record id, which the projection resolves and which no wave-1
/// body offers. Until then a dataset anchors at section level from this body,
/// and that is a fact about the body and not about the type.
class WebworkFallbackSectionBody extends StatelessWidget {
  final WebworkContentViewContext data;

  const WebworkFallbackSectionBody({super.key, required this.data});

  @override
  Widget build(BuildContext context) {
    final section = data.section;
    final theme = Theme.of(context);
    final isPassword = section.type == WebworkSectionType.password;
    // Everything scrolls, including the notice — a pinned header above an
    // `Expanded` body is an irreducible ~70 px this body does not always have.
    // The D5 §5 merge view stacks three of these plus a decision bar in one
    // column, so a side pane can legitimately be 30 px tall; a body that
    // demands a floor there overflows rather than degrades. Losing the pinned
    // header is the cheaper trade: the notice is read once, the content is
    // read repeatedly.
    // A password section reaches this body only in a build that registered
    // no D10 body — and D3 §5 makes that the build that cannot open encrypted
    // documents, since passwords exist in those alone (P7). So the notice
    // says that, rather than "no editor": the reader is not missing a widget,
    // they are in a build that cannot hold the section at all.
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            isPassword
                ? 'This build cannot open encrypted documents.'
                : 'No editor registered for "${section.type.name}" sections.',
            style: theme.textTheme.bodySmall
                ?.copyWith(fontStyle: FontStyle.italic),
          ),
          const SizedBox(height: 12),
          if (isPassword)
            const Text(
              'Password sections live only in encrypted (KDBX) documents, '
              'and this build opens none — open the document in the desktop '
              'application or in Tom Forge to see its fields. No field is '
              'shown here.',
            )
          else
            // The section's fragment as the per-tab Source view shows it —
            // the same function, so the two cannot differ — never a
            // `Map.toString`. Read-only: this is not an editor.
            SelectableText(
              webworkSectionSourceText(section),
              key: const Key('webwork-fallback-source'),
              style:
                  theme.textTheme.bodyMedium?.copyWith(fontFamily: 'monospace'),
            ),
        ],
      ),
    );
  }
}
