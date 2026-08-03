# tom_webwork_documents

Webwork's **document (rich text) content type** — `appflowy_editor` driven
from Webwork's own persistence (strategy §2.3 C1):

- **`WebworkBlocksCodec`** — the editor's block JSON is stored as **YAML** in
  a text section's `content.blocks` (`format: appflowy-doc/1`, §5.3),
  converted JSON↔YAML losslessly on load/save, so the plaintext bundle stays
  genuinely YAML.
- **`webwork-embed` custom block** — a `BlockComponentBuilder` +
  `SelectionMenuItem` whose payload is a unified
  `[<document-locator>]#<section-uuid>` reference; the referenced section —
  of any type (text, todo, …) — renders inline through Webwork's own
  renderer, and nested embeds compose.
- **Scope-aware rendering (§3.7)** — `WebworkSectionView` / `WebworkHeadline`
  rebase headline levels and indentation to the host context; the stored
  section is unchanged.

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
Flutter ≥ 3.44 compatibility fix, consumed from the
`al-the-bear/tom_appflowy_editor` fork
(branch `tom/6.2.0-flutter-3.44`) until upstream ships a compatible release.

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

License: GPL-3.0-or-later (all `tom_webwork_*` packages adopt the
`kdbx` / `appflowy_editor` license as the product license).

Quest context: `_ai/quests/webwork/` (D6; strategy §2.3 C1, §3.7, §5.3).

Status: 0.1.0 — green under `flutter test`, with no network, credential or
device needed.
