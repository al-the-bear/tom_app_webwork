# Changelog

## 0.1.0

- Licensed under the BSD 3-Clause License, like the rest of the Tom
  workspace (kpass3). Webwork was GPL-3.0-or-later only because it used
  `tom_kdbx_store`, which used AuthPass's `kdbx`; the store is BSD-3 over
  `tom_kpasslib` (MIT) now.
- swb2 validation experiment (SP-DOC): `appflowy_editor` over Webwork's own
  persistence — lossless JSON↔YAML blocks codec (`content.blocks`), the
  `webwork-embed` custom block (builder + selection menu item) rendering
  referenced sections of any type inline, scope-aware headline/indent
  rebasing (§3.7), nested embed composition, and a no-Rust/cloud-coupling
  dependency check.
