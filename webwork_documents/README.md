# webwork_documents

Webwork's **document (rich text) content type** — `appflowy_editor` driven
from Webwork's own persistence (strategy §2.3 C1, validated by the swb2
experiment):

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

The `appflowy_editor` dependency is the published 6.2.0 plus a one-line
Flutter ≥ 3.44 compatibility fix, consumed from the
`al-the-bear/tom_appflowy_editor` fork
(branch `tom/6.2.0-flutter-3.44`) until upstream ships a compatible release.

License: GPL-3.0-or-later (all `webwork_*` packages adopt the
`kdbx` / `appflowy_editor` license as the product license).

Quest context: `_ai/quests/webwork/` (strategy §2.3 C1, §3.7, §5.3;
validation experiment swb2).
