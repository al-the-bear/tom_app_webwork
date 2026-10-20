import 'package:tom_reusable_ui/tom_reusable_ui.dart';
import 'package:flutter/material.dart';
import 'package:tom_basics/utilities.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import '../ai/ai_indicator.dart';
import '../ai/trail/trail_view.dart';
import '../collaboration/annotation_indicator.dart';
import '../controller/workspace_controller.dart';
import '../sync/sync_controller.dart';
import '../sync/sync_status_binding.dart';
import 'app_state.dart';
import 'clipboard_clear_chip.dart';
import 'section_editor.dart';
import 'webwork_shell.dart';

/// The bottom status line (spec_app_shell §2.3, W4), left to right:
///
/// 1. **Storage state** — the D28 §8 sync indicators: the active document,
///    its storage location when that adds something, the workspace.
/// 2. **Document** — the active document's name and format mode
///    (`dir` / `zip` / `kdbx`).
/// 3. **Key state** — a lock: closed for an encrypted document, open for a
///    plaintext one; its popover says where the key comes from.
/// 4. **Section** — the active section's headline, `type` and short id.
/// 5. **Merge state** — carried by the storage indicator (see below).
/// 6. **Dirty state** — the modified indicator and the last-save time.
/// 7. **View mode** — the active tab's mode, a menu that switches it.
///
/// Every field opens a detail popover when clicked; the view-mode field's is
/// the menu that changes it. Beside them sit the woneprpd106 background
/// indicators — undelivered annotations (D11 §7.3) and AI (D13 §8) — each of
/// which renders nothing while there is nothing to report, and, on a root that
/// bound a [TomSignIn], the sign-in item (D3 §5): "Sign in", or the host
/// the session is signed into.
///
/// The storage-state and merge-state fields of §2.3 are **one** widget here,
/// not two. They report the same fact from the same status — a conflicted
/// document is neither converged nor converging — and rendering it twice would
/// make the user check two places to learn one thing, then wonder which to
/// believe when they disagree. The single indicator becomes clickable when the
/// state is `conflicted`, which is what the §2.3 merge field was for.
///
/// **No text field is load-bearing on its natural width.** The bar is a
/// single fixed-height line whose fields are all variable-width — a locator,
/// a headline, a sync label that can read "Offline — 128 pending changes" —
/// and the combination is what overflows, never the widest single field. So
/// every field is `Flexible` and ellipsizes, and the fixed parts (icons and
/// gaps) are a few dozen pixels in total. The text metrics that decide
/// "natural" are not ours to predict either: font, locale and the user's
/// text-scale setting all move them.
class WebworkStatusLine extends StatelessWidget {
  const WebworkStatusLine({super.key});

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    final ws = app.workspace;
    final tab = ws.activeTab;
    final open = tab == null ? null : ws.handleFor(tab.documentLocator);
    final section = tab == null ? null : ws.sectionFor(tab);
    final style = Theme.of(context).textTheme.labelSmall;

    // A floor, not a height. The line is one line of `labelSmall` text, and
    // how tall that is belongs to the user's text-scale setting: at 2.0 a
    // 24 px bar held 22 px glyphs on a 32 px line and painted over the editor
    // above it (woneqrc7). The fields stay single-line and ellipsize (§2.3:
    // one line, two on overflow — the second is the bar growing, never a
    // field wrapping).
    // No `alignment:` — that is an `Align`, which fills whatever height it
    // is offered, and the shell offers this bar the whole column before the
    // editor takes its share. The row centres its own children.
    return Container(
      constraints: const BoxConstraints(minHeight: 24),
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        children: [
          // 1 + 5. The active document's own state, then its location, then
          // the workspace rollup — a conflicted document that is not the
          // active one still has to be visible from here, which is the whole
          // point of the aggregate.
          if (tab != null)
            Flexible(
              flex: 3,
              child: WebworkSyncIndicator(locator: tab.documentLocator),
            ),
          // D3 §4: the active document's storage location, when it says
          // something the other two do not — more than one document is
          // stored there, and the workspace spans more than it.
          if (tab != null)
            if (_locationWorthShowing(app, tab.documentLocator)
                case final location?)
              Flexible(
                flex: 3,
                child: WebworkSyncIndicator(location: location),
              ),
          // The rollup only when it can say more than the document's own
          // indicator: with one document open the two are the same words
          // twice.
          if (tab == null || ws.documents.length > 1)
            const Flexible(flex: 3, child: WebworkSyncIndicator()),
          if (tab == null || open == null)
            Flexible(flex: 4, child: _Text('No active section', style: style))
          else ...[
            _gap,
            Flexible(
              flex: 3,
              child: _DocumentField(open: open, style: style),
            ),
            _gap,
            _KeyField(open: open),
            _gap,
            Flexible(
              flex: 4,
              child: _SectionField(
                section: section,
                sectionId: tab.sectionId,
                style: style,
              ),
            ),
            _gap,
            Flexible(
              flex: 2,
              child: _DirtyField(open: open, style: style),
            ),
            _gap,
            Flexible(
              flex: 2,
              child: _ViewModeField(tab: tab, section: section, style: style),
            ),
          ],
          // D11 §7.3: annotation writes that reached the offline journal
          // instead of the backend. Beside the sync indicator's fields rather
          // than inside them — a folder whose annotations are undelivered may
          // hold a document that is perfectly in sync, and one indicator
          // cannot state both without picking a winner.
          if (app.annotations case final annotations?)
            Flexible(
              child: WebworkAnnotationIndicator(controller: annotations),
            ),
          // D13 §8: why AI is unavailable, on screen rather than behind a
          // hover over a greyed-out button; absent while it is available.
          // Room to read: its label is the reason itself.
          Flexible(flex: 3, child: WebworkAiIndicator(controller: app.ai)),
          // D13 §12.5: the AI trail — open or close the panel, and how many
          // sessions are running. Absent on a root with no AI transport.
          WebworkAiTrailChip(controller: app.aiTrail),
          // D10 §5 / D3 §6: the pending auto-clear of a copied protected
          // value, counting down; absent while nothing is on the clipboard.
          Flexible(
            child: WebworkClipboardClearChip(clipboard: app.protectedClipboard),
          ),
          // D3 §5: the session's sign-in, on a root whose credential lives for
          // the session. An affordance, not a report — it is there whether or
          // not anything is wrong — and absent on a root that bound none.
          if (app.signIn case final signIn?)
            Flexible(child: TomSignInIndicator(controller: signIn)),
        ],
      ),
    );
  }

  static const Widget _gap = SizedBox(width: 8);

  /// The storage location of [locator] when its indicator adds information:
  /// it holds more than one tracked document (else it says what the document
  /// indicator says) and the workspace spans another location too (else it
  /// says what the workspace indicator says).
  static String? _locationWorthShowing(WebworkAppState app, String locator) {
    final locations = app.sync.locations;
    if (locations.length < 2) return null;
    final location = webworkSyncLocationOf(locator);
    for (final candidate in locations) {
      if (candidate.location == location) {
        return candidate.locators.length > 1 ? location : null;
      }
    }
    return null;
  }
}

/// The §2.3 format-mode label of [format]: the words W4 and D1 use for the
/// three containers.
String webworkFormatModeLabel(WebworkDocumentFormat format) => switch (format) {
  WebworkDocumentFormat.folderBundle => 'dir',
  WebworkDocumentFormat.zipBundle => 'zip',
  WebworkDocumentFormat.kdbx => 'kdbx',
};

/// The name a document goes by on the status line: the last segment of its
/// locator, without the container suffix.
String webworkDocumentDisplayName(String locator) {
  final trimmed = locator.endsWith('/')
      ? locator.substring(0, locator.length - 1)
      : locator;
  final cut = trimmed.lastIndexOf(RegExp(r'[/\\:#]'));
  final last = cut < 0 ? trimmed : trimmed.substring(cut + 1);
  final suffix = WebworkDocumentFormat.fromLocator(last).extension;
  return last.toLowerCase().endsWith(suffix) && last.length > suffix.length
      ? last.substring(0, last.length - suffix.length)
      : last;
}

/// `…--3f9a12bc`: the short id §2.3 shows, in the shape a part file carries
/// it ([tomShortId]).
String webworkStatusShortId(String sectionId) =>
    '…--${tomShortId(sectionId)}';

/// `HH:MM` in local time.
String webworkStatusClock(DateTime time) {
  final local = time.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(local.hour)}:${two(local.minute)}';
}

class _DocumentField extends StatelessWidget {
  final WebworkOpenDocument open;
  final TextStyle? style;

  const _DocumentField({required this.open, required this.style});

  @override
  Widget build(BuildContext context) {
    final mode = webworkFormatModeLabel(open.format);
    return _PopoverField(
      id: 'webwork-status-document',
      tooltip: 'Document',
      details: [
        _DetailRow('Document', webworkDocumentDisplayName(open.locator)),
        _DetailRow('Locator', open.locator),
        _DetailRow('Format', switch (open.format) {
          WebworkDocumentFormat.folderBundle => 'dir — a folder bundle',
          WebworkDocumentFormat.zipBundle => 'zip — a ZIP bundle',
          WebworkDocumentFormat.kdbx => 'kdbx — an encrypted KDBX container',
        }),
      ],
      child: _Text(
        '${webworkDocumentDisplayName(open.locator)} ($mode)',
        style: style,
      ),
    );
  }
}

class _KeyField extends StatelessWidget {
  final WebworkOpenDocument open;

  const _KeyField({required this.open});

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    final encrypted = open.format.isEncrypted;
    final override = app.keys.provider.hasOverrideFor(open.locator);
    return _PopoverField(
      id: 'webwork-status-key',
      tooltip: encrypted ? 'Locked — encrypted' : 'Unlocked — plaintext',
      details: encrypted
          ? [
              const _DetailRow(
                'Key state',
                'Locked: encrypted at rest, opened with a loaded key',
              ),
              _DetailRow(
                'Key source',
                override
                    ? 'A per-file key for this document'
                    : 'The default document key',
              ),
            ]
          : const [
              _DetailRow('Key state', 'Unlocked: plaintext, not encrypted'),
              _DetailRow(
                'Key source',
                'None — save as .webwork.kdbx to encrypt this document',
              ),
            ],
      child: Icon(
        encrypted ? Icons.lock_outline : Icons.lock_open_outlined,
        key: Key(
          encrypted ? 'webwork-status-locked' : 'webwork-status-unlocked',
        ),
        size: 14,
      ),
    );
  }
}

class _SectionField extends StatelessWidget {
  final WebworkSection? section;
  final String sectionId;
  final TextStyle? style;

  const _SectionField({
    required this.section,
    required this.sectionId,
    required this.style,
  });

  @override
  Widget build(BuildContext context) {
    final section = this.section;
    if (section == null) {
      return _Text('section unavailable', style: style);
    }
    final short = webworkStatusShortId(section.id);
    return _PopoverField(
      id: 'webwork-status-section',
      tooltip: 'Section',
      details: [
        _DetailRow('Section', section.headline),
        _DetailRow('Type', section.type.name),
        _DetailRow('Id', section.id),
      ],
      child: _Text(
        '${section.headline} · ${section.type.name} · $short',
        style: style,
      ),
    );
  }
}

class _DirtyField extends StatelessWidget {
  final WebworkOpenDocument open;
  final TextStyle? style;

  const _DirtyField({required this.open, required this.style});

  @override
  Widget build(BuildContext context) {
    final document = open.document;
    final dirty = document.dirty;
    final savedAt = open.savedAt;
    final label = savedAt == null
        ? (dirty ? 'modified' : 'not saved yet')
        : (dirty
              ? 'modified · saved ${webworkStatusClock(savedAt)}'
              : 'saved ${webworkStatusClock(savedAt)}');
    final unsaved = document.unsavedSectionIds.length;
    return _PopoverField(
      id: 'webwork-status-dirty',
      tooltip: dirty ? 'Unsaved changes' : 'No unsaved changes',
      details: [
        _DetailRow(
          'Changes',
          !dirty
              ? 'None unsaved'
              : unsaved == 0
              ? 'Unsaved document settings'
              : '$unsaved section${unsaved == 1 ? '' : 's'} unsaved',
        ),
        _DetailRow(
          'Last save',
          savedAt == null
              ? 'Not saved since it was opened'
              : savedAt.toLocal().toString().substring(0, 19),
        ),
      ],
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            dirty ? Icons.circle : Icons.circle_outlined,
            key: Key(
              dirty ? 'webwork-status-modified' : 'webwork-status-clean',
            ),
            size: 8,
          ),
          const SizedBox(width: 4),
          Flexible(child: _Text(label, style: style)),
        ],
      ),
    );
  }
}

/// The §2.3 view-mode field: the active tab's mode, and the menu that changes
/// it — the click W4 asks for ("toggle rendered / source").
class _ViewModeField extends StatelessWidget {
  final WebworkTab tab;
  final WebworkSection? section;
  final TextStyle? style;

  const _ViewModeField({
    required this.tab,
    required this.section,
    required this.style,
  });

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    final section = this.section;
    final layout = WebworkShell.layoutFor(MediaQuery.sizeOf(context));
    final current = section == null
        ? tab.viewMode
        : webworkEffectiveViewMode(tab.viewMode, section.type, layout);
    final label = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(child: _Text(current.label, style: style)),
        const Icon(Icons.arrow_drop_down, size: 14),
      ],
    );
    // A password section has no source view (§1.3): the field still says
    // what the tab shows, and has nothing to switch to.
    if (section == null || section.type == WebworkSectionType.password) {
      return Tooltip(
        message: 'A password section has no source view',
        child: KeyedSubtree(
          key: const Key('webwork-status-view-mode'),
          child: _Text(current.label, style: style),
        ),
      );
    }
    return MenuAnchor(
      menuChildren: [
        for (final mode in webworkViewModesFor(layout))
          MenuItemButton(
            key: Key('webwork-status-view-mode-${mode.name}'),
            leadingIcon: Icon(webworkViewModeIcon(mode), size: 16),
            trailingIcon: mode == current
                ? const Icon(Icons.check, size: 16)
                : null,
            onPressed: () => app.workspace.setViewMode(tab, mode),
            child: Text(mode.label),
          ),
      ],
      builder: (context, controller, _) => InkWell(
        key: const Key('webwork-status-view-mode'),
        onTap: () => controller.isOpen ? controller.close() : controller.open(),
        child: Tooltip(message: 'View mode', child: label),
      ),
    );
  }
}

/// One clickable status-line field whose click opens a detail popover (§2.3:
/// "Clicking a field opens its detail popover").
class _PopoverField extends StatelessWidget {
  /// The field's key; its popover is keyed `<id>-popover`.
  final String id;
  final String tooltip;
  final List<_DetailRow> details;
  final Widget child;

  const _PopoverField({
    required this.id,
    required this.tooltip,
    required this.details,
    required this.child,
  });

  @override
  Widget build(BuildContext context) => MenuAnchor(
    menuChildren: [
      ConstrainedBox(
        key: Key('$id-popover'),
        constraints: const BoxConstraints(maxWidth: 360),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: details,
          ),
        ),
      ),
    ],
    builder: (context, controller, _) => InkWell(
      key: Key(id),
      onTap: () => controller.isOpen ? controller.close() : controller.open(),
      child: Tooltip(message: tooltip, child: child),
    ),
  );
}

class _DetailRow extends StatelessWidget {
  final String label;
  final String value;

  const _DetailRow(this.label, this.value);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Text.rich(
        TextSpan(
          children: [
            TextSpan(text: '$label: ', style: theme.labelMedium),
            TextSpan(text: value, style: theme.bodySmall),
          ],
        ),
      ),
    );
  }
}

/// One status-line text: single line, ellipsized, never wrapping.
///
/// The bar is one line high — the line's own height, 24 px at least — so a
/// field that wraps to a second line makes the bar two lines tall just as
/// surely as a wide one overflows horizontally — and `overflow: ellipsis`
/// alone does not prevent wrapping. Both are pinned here so no call site can
/// forget one of them.
class _Text extends StatelessWidget {
  final String text;
  final TextStyle? style;

  const _Text(this.text, {this.style});

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: style,
    maxLines: 1,
    softWrap: false,
    overflow: TextOverflow.ellipsis,
  );
}
