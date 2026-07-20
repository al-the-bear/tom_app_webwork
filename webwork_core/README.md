# webwork_core

Core document model of **Webwork** — a universal, hierarchical, multi-type
document format ("second brain") — with **dual serialization** over one model:

- **Plaintext YAML bundle** (`package:webwork_core/webwork_core.dart`) —
  one YAML file per section (`<headline-slug>--<short-id>.webwork.yaml`), a
  `webwork.yaml` root manifest, per-section history under
  `.history/<uuid>/<timestamp>.webwork.yaml`, and per-UUID conflict-aware
  merge. Backed by a directory (`mydoc.webwork/`) or a ZIP archive
  (`mydoc.webwork.zip`). This entry point carries **no `kdbx` dependency**.
- **KDBX container** (`package:webwork_core/webwork_kdbx.dart`,
  `mydoc.webwork.kdbx`, AuthPass on-disk format) — one KDBX entry per
  section (entry UUID = section UUID), native entry history, encryption at
  rest, native password sections (KDBX-only; stripped with a listed warning
  when exporting to a plaintext bundle), and per-file keys via
  `WebworkKeyProvider`.

Section references use the unified `[<document-locator>]#<section-uuid>`
format, byte-identical across all three container formats.

License: GPL-3.0-or-later (all `tom_webwork_*` / `webwork_*` packages adopt
the `kdbx` / `appflowy_editor` license as the product license).

Quest context: `_ai/quests/webwork/` (strategy §2.1, §5.1; validation
experiment swb1).
