# Changelog

## 0.1.0

- Licensed under the BSD 3-Clause License, like the rest of the Tom
  workspace (kpass3). Webwork was GPL-3.0-or-later only because it used
  `tom_kdbx_store`, which used AuthPass's `kdbx`; the store is BSD-3 over
  `tom_kpasslib` (MIT) now.
- swb1 validation experiment (SP-FMT): core document model with dual
  serialization — plaintext YAML bundle (directory/ZIP, per-section
  `.history/`, per-UUID merge) and KDBX container (entry-per-section,
  native history, password sections, per-file keys).
