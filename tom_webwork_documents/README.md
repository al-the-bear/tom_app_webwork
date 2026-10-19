# tom_webwork_documents

Webwork's **document (rich text) content type** — `appflowy_editor` driven
from Webwork's own persistence (strategy §2.3 C1):

- **`WebworkBlocksCodec`** — the editor's block JSON is stored as **YAML** in
  a text section's `content.blocks` (`format: appflowy-doc/1`, §5.3),
  converted JSON↔YAML losslessly on load/save, so the plaintext bundle stays
  genuinely YAML. What it writes is **normalized** through core's one merge
  (D6 §2.3, seam S20): adjacent identically-attributed runs merge, and a
  `webwork_embed` block is stored without children (§3.1), and a valid D29
  `web_embed` block's `html` is stored sanitized (D29 §9.3). An unknown block
  and an unknown inline attribute are written back as they were read.
  `storeDocumentInSection` writes through core's `webworkWriteTextBody`, so an
  embed block the edit deleted takes its child slot with it, in the same undo
  group (§3.3). It is the **editor's** bridge and not a reader: to get a
  section's *text* — for a search index, a print, an export or a script — use
  `WebworkRichTextCodec` in `tom_webwork_core`, which walks a body once and
  emits either the reader's flavor (`plainTextLines`, with its `#` and `**`)
  or the words' (`textLines`). Flattening block maps by hand is how the
  product came to have three flatteners that disagreed.
- **`WebworkDocumentEditor`** — the D6 editor a composition root registers for
  `text` **at depth 0** (a tab, a D5 §5 merge pane). Every transaction is
  written through the D2 §2.3 mutation API rather than debounced, and it
  reconciles when the section changes underneath it, so a shell undo, a merge
  or a script is visible in the editor. It ships **no formatting UI**: D6 §4
  makes the shell icon bar's formatting group the single rich-text toolbar.
  It **requires a bounded height**, and is the one registered body exempt
  from D6 §1's unbounded-layout obligation, by upstream fact: `AppFlowyEditor`
  stands up an `Overlay` of its own, which asserts on infinite constraints
  whatever `shrinkWrap` says. It is built only at depth 0 — a tab and a D5 §5
  merge pane, both bounded — and the §3.7 frame draws the text body instead.
  Its **page margin follows the pane's width** (`webworkEditorMargin`): the
  editor package's 100 px a side from 840 px up, 16 px at 672 px and below,
  and the line between — on a 360 px phone the default left a 160 px body,
  and every embed in it narrower still (woneqrc7). The page-break rule
  (`WebworkPageBreakRule`, drawn by the editor block and the read-only body
  alike) bounds its label by the row's width, so a narrow embed ellipsizes
  the words rather than overflowing. An **embed block takes the column's full
  width** whatever its section's body measures, so every embedded frame starts
  at the text column; the editor package centres a block narrower than its
  column, which put a narrow body (a password's projection, an empty
  container) mid-pane.
  It keeps **one history, the document's** (D2 §7, D6 §4): its state is
  `WebworkEditorState`, which records nothing on the editor package's own
  `UndoManager`, and the package's undo and redo shortcuts are replaced by
  two (`WebworkDocumentEditor.commandShortcutsFor`; Ctrl-Z/Cmd-Z and
  Ctrl-Shift-Z/Cmd-Shift-Z/Ctrl-Y, both spellings on every platform as the
  shell binds them) that hand the key to the `WebworkHistoryCommandSink` the
  shell binds on the tab's `WebworkContentViewContext.history` — the same call
  the icon bar's pair, the shell's own Ctrl-Z and Forge's `forge.edit.undo`
  make. A second history inside the editor rewound its derived copy out of
  step with the model and brought a deleted embed block back without its
  child slot, which only the shell's group holds. The reversal is then a
  write the editor did not make, and the reconcile shows it; the caret is put
  back where it can be (`webworkSelectionAfterReload`: a block still there
  keeps the caret, clamped to its text; a block that is gone sends it to the
  end of the nearest text block before it; a block without text is selected
  whole) and the editor keeps the focus, so typing goes on after an undo. With
  no sink bound — a merge pane — the keys are left unhandled and pass to the
  shell's binding. No fork change was needed: the state is a subclass, and
  `appflowy_editor_fork.yaml` is unchanged
  (`test/woneqrb12_one_undo_history_test.dart`).

- **The editor draws in the app's theme** (D6 §4, wonetesta2) — body text in
  the theme's body font and `onSurface`, links, inline code, caret and selection
  from the colour scheme, through `webworkEditorStyle`. appflowy_editor's own
  default is black text, which on the dark theme made a body with content look
  empty and untypeable.
  The editor replaces the two standard blocks that paint a
  colour of their own: a todo item's checkbox and a quote's bar are the
  scheme's `primary`, and a checked item's text is struck through in
  `onSurfaceVariant` — the read-only body draws them the same way.
- **`WebworkTextSectionBody`** — the same blocks drawn as widgets, which is
  what a section embedded **inside a host** gets. It draws what core's one
  walk of the body hands over, so it covers every block of the D6 §2.2 set
  and cannot fall behind it. It rebases stored heading
  levels by the §3.7 depth, which an `AppFlowyEditor` cannot do, and draws an
  embed at the list depth it sits at, so the embedded section's own lists are
  indented from there (D5 §6: host indent + local indent).
  It is not an HTML target: a D29 `web_embed` is drawn in its degrade form —
  caption, link, "[interactive embed — view online]" — and an invalid one as
  its marker, never as its stored html
  (`test/woneqr57_web_embed_body_test.dart`).
  It never calls `onBlockSelected`: its blocks would resolve, and a report
  would anchor on a section that is not the tab's subject, since this body is
  only ever built inside a host (D2 §4.1). It renders where nothing bounds its
  height, and that is the `text` type's unbounded rendering
  (`test/woneprpd82_editor_renders_unbounded_test.dart`).
- **`webwork-embed` custom block** — a `BlockComponentBuilder` +
  `SelectionMenuItem` whose payload is a unified
  `[<document-locator>]#<section-uuid>` reference; the referenced section —
  of any type (text, todo, …) — renders inline through Webwork's own frame,
  and nested embeds compose through the referenced sections' own content: the
  node carries no children. The builder is handed the host's real depth, path
  and categories (`WebworkContentViewContext.depth`, `.ancestors`,
  `.categories`), as the read-only text body is, so an embed in a tab draws at
  level 1 and a section embedding itself is a cycle at the first hop. Every
  `webwork_embed` node is the builder's, whatever its `ref` holds: a missing
  or malformed one draws the placeholder instead of throwing during build. The menu item, "Embed section…", is in the
  editor of a tab. It inserts nothing: it hands
  `WebworkContentViewContext.onEmbedSection` the id of the outermost block
  the caret is in, and the shell's picker and core's one write do the rest.
- **`code` and `webwork_page_break` block components** — the two D6 §2.2
  blocks the editor package does not draw (its `code` support is a markdown
  parser, nothing that renders), so without them a stored one was the
  package's generic placeholder and the formatting group could not make one.
  The code block is monospaced, literal and **never executed**: no
  highlighting, no Run affordance, no document-object-model access (D6 §2.2:
  sections execute, blocks never do). Its `language` is chosen **on the
  block**, from the fixed list `webworkCodeBlockLanguages` its label opens,
  not by a toolbar command — it is an attribute of one block, and a toolbar
  command acts on a selection; the list is fixed rather than a text field
  because a field inside the editor competes with the editor's keyboard
  service for focus, and a value that only ever labels gains nothing from an
  open one. A stored value outside the list is shown as it is and kept. The
  choice is one transaction, so one undo entry. Enter inside a code block
  puts a newline in the block (`webworkInsertNewLineInCodeBlock`, listed
  ahead of the package's Enter); Shift+Enter is the package's own newline.
  The page break is a divider labelled `webworkPageBreakLabel`, selected as a
  whole like the package's divider; the D5 §8 print rendering writes it as a
  `break-before: page` element. The formatting group makes both:
  `WebworkSetBlock(WebworkRichTextBlock.code)` and `WebworkInsertPageBreak`
  (`test/woneqr24_code_and_page_break_test.dart`).
- **Markdown through the block model (D36 §8.2)** —
  `webworkMarkdownRoundTrip` runs a Markdown file through the editor's
  document and the D6 block body and back, and reports whether the result is
  the file byte for byte; when it is not, `webworkFirstMarkdownChange` names
  the first construct that would change and its line. The codec cuts a file
  into top-level blocks — front matter, an HTML comment, a fenced code block,
  a table, a run of prose — and keeps each block's source on its first node
  (`markdown_source`): an unedited block is written back as it was, an edited
  one in its source's style (fence and language, table alignment and padding,
  emphasis marker). Front matter, comments and Markdown the editor cannot
  draw become **verbatim** `code` nodes (`webworkMarkdownVerbatimKey`), shown
  "kept as written" and never edited in place. Layout attributes the editor
  writes for itself (a table's sizes) do not count as an edit, so opening a
  file writes nothing. Only CRLF line endings are still refused; measured over
  the workspace's 693 quest documents, every one round-trips (3.2 % did
  before). `WebworkMarkdownWysiwyg` is the editor the D36 Markdown tab mounts
  for such a file: the same `appflowy_editor` with the D6 section editor's
  themed style and blocks, over the file's Markdown, reporting every edit as
  the file's new text. It keeps the caret out of verbatim blocks, and follows
  a link with Cmd/Ctrl-click through `onOpenLink`. `test/
  wonetestb17_markdown_census_test.dart` measures a folder's share when
  `WEBWORK_MARKDOWN_CENSUS` names it.
- **The selection menu** — `WebworkDocumentEditor.menuItemsFor` is the list
  the editor shows when `/` is typed. It makes blocks of the D6 §2.2 set and
  no other: the editor package's image entry is left out, because the block
  it makes is not in the set.

**Formatting** is not drawn here. D6 §4 makes the shell icon bar's formatting
group the single rich-text toolbar, so `WebworkDocumentEditor` builds none of
the editor package's toolbars. It hands the shell a
`WebworkEditorRichTextSink` once it has a selection, and the group commands
the editor through it: each command is an editor transaction, and every
transaction is written through the D2 §2.3 mutation API. The sink remembers
the editor's last selection, because the editor drops it when the toolbar is
pointed at.

The **scope-aware frame** the embed block draws through — `WebworkSectionView`
/ `WebworkHeadline`, which rebase headline levels and indentation to the host
context (§3.7) without touching the stored section — is **not this package's**.
Since woneprpc55 it is a frame rather than a renderer: a headline, an indent,
and a lookup in the **one** `WebworkContentViewRegistry`, which is the same
table that draws a section in a tab of its own. A frame that draws *any* type
belongs to no single member of that type set, so it lives in `tom_webwork_ui`
beside the registry it shares a job with, and this package depends on the shell
to reach it. That direction is deliberate: the shell owns the section frame
(D4 §1.2) and content packages are plug-ins that may reuse it. The alternative —
keeping the frame here — made the calendar, spreadsheet and todo packages link
`appflowy_editor` to draw an embed.

The **names** those pieces agree on — the `appflowy-doc/1` format tag and the
`webwork-embed` block type / `$ref` attribute key — are declared once, in
`tom_webwork_core`, and imported here. They are not this package's to own: the
D5 §7 serialize visitor has to recognise an embed block to expand it in place,
and it runs headless, with no `appflowy_editor` in reach. Two declarations of
one constant is the shape in which a rename lands in the editor and not in the
exporter.

The same split puts the **projection** of a text section — what §7 emits for
print, PDF, HTML and the clipboard — in core beside the model, while this
package keeps the on-screen editor. There is one rendering of a paragraph, not
a visible one and a printed one.

The `appflowy_editor` dependency is the published 6.2.0 plus a one-line
Flutter ≥ 3.44 compatibility fix and a widened `device_info_plus` constraint,
consumed from the `al-the-bear/tom_appflowy_editor` fork
(branch `tom/6.2.0-flutter-3.44`) until upstream ships a compatible release.
D6 §8 allows no Webwork behavior in the fork, and `appflowy_editor_fork.yaml`
records everything it carries: `test/woneqr44_fork_conformance_test.dart`
checks that the commits between the recorded upstream base and the pinned
commit are exactly the recorded ones. It reads a local repository — the
`TOM_APPFLOWY_EDITOR_FORK` path, a checkout at `opensource/tom_appflowy_editor`
beside any ancestor of the package, or the pub cache's git mirror — and is
skipped, saying why, when there is none; it never touches the network.

## Entry point

`package:tom_webwork_documents/tom_webwork_documents.dart` — the only one. It
pulls in `appflowy_editor` and Flutter.

## Example

```dart
import 'package:tom_webwork_documents/tom_webwork_documents.dart';

void main() {
  const codec = WebworkBlocksCodec();

  // A text section's `content` map — YAML on disk, the editor's block JSON in
  // memory, converted losslessly in both directions.
  final document = codec.documentFromContent({
    'format': 'appflowy-doc/1',
    'blocks': [
      {
        'type': 'paragraph',
        'data': {
          'delta': [
            {'insert': 'Hello '},
            {
              'insert': 'Webwork',
              'attributes': {'bold': true},
            },
          ],
        },
      },
    ],
  });

  print(document.root.children.first.type); // paragraph
  print(codec.contentFromDocument(document)['format']); // appflowy-doc/1
}
```

The compiled form of this section is
[`example/readme_example.dart`](example/readme_example.dart): every fence above
appears there verbatim, so a snippet that drifts from the API fails a test
rather than a reader.

License: GPL-3.0-or-later (all `tom_webwork_*` packages adopt the
`kdbx` / `appflowy_editor` license as the product license).

Quest context: `_ai/quests/webwork/` (D6; strategy §2.3 C1, §3.7, §5.3).

Status: 0.1.0 — green under `flutter test`, with no network, credential or
device needed.
