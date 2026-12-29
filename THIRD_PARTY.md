# Third-party software — Webwork's applications

Webwork is licensed under the BSD 3-Clause License; the text is in
[`LICENSE`](LICENSE). That licence covers Webwork's own code. This file lists
the work of others that **Webwork's applications and their tooling** — the
`tom_webwork_*` packages of this repository: the standalone application
`tom_webwork_app`, the browser root `tom_webwork_web`, Webforge
`tom_webwork_webforge` and the CI `tom_webwork_build` — add to what Webwork's libraries are built on, and the
terms each of them set. The libraries are in `tom_forge_modules`
(`tom_ai/modules_forge`); their third-party code, the modified works among it
(`kpasslib`, `appflowy_editor`, `pluto_grid`, `tom_d4rt`, `dcli`,
`flutter_inappwebview`), is listed in that repository's `THIRD_PARTY.md`, and
every application here links it.

It lists the **direct** dependencies of every `tom_webwork_*` package of this
repository. Development-only dependencies are not conveyed with the product
and are not listed. Transitive packages are not listed here: a Flutter build
collects the licence text of every package it links, transitive ones
included, into the application it produces.

The list is maintained by hand and checked by
`tom_webwork_build/test/third_party_test.dart`, which fails when a package
declares a dependency that has no row here, or a row names a dependency
nothing declares, and when the AI server payload names a package with no row.

## Dart and Flutter packages

| Package | Upstream | Licence | Used by |
| --- | --- | --- | --- |
| `flutter` | The Flutter SDK — <https://github.com/flutter/flutter>, the Flutter Authors | BSD-3-Clause | `tom_webwork_app`, `tom_webwork_web`, `tom_webwork_webforge` |
| `material_ui` | <https://pub.dev/packages/material_ui> (<https://github.com/flutter/packages/tree/main/packages/material_ui>), the Flutter Authors | BSD-3-Clause | `tom_webwork_app`, `tom_webwork_web`, `tom_webwork_webforge` — Flutter's Material library, a package of its own since Flutter 3.50 |
| `analyzer` | <https://pub.dev/packages/analyzer>, the Dart project authors | BSD-3-Clause | `tom_webwork_app`, `tom_webwork_web`, `tom_webwork_webforge` |
| `cupertino_icons` | <https://pub.dev/packages/cupertino_icons>, Vladimir Kharlampidi and the Flutter Authors | MIT | `tom_webwork_app`, `tom_webwork_web` |
| `file_selector` | <https://pub.dev/packages/file_selector>, the Flutter Authors | BSD-3-Clause | `tom_webwork_app` |
| `http` | <https://pub.dev/packages/http>, the Dart project authors | BSD-3-Clause | `tom_webwork_app`, `tom_webwork_web` — the client the git tier reaches servers through |
| `path` | <https://pub.dev/packages/path>, the Dart project authors | BSD-3-Clause | `tom_webwork_build` |
| `path_provider` | <https://pub.dev/packages/path_provider>, the Flutter Authors | BSD-3-Clause | `tom_webwork_app`, `tom_webwork_webforge` |
| `uuid` | <https://pub.dev/packages/uuid>, Yulian Kuncheff | MIT | `tom_webwork_app`, `tom_webwork_mobile` — the hand-over copies' folders on a phone |
| `web` | <https://pub.dev/packages/web>, the Dart project authors | BSD-3-Clause | `tom_webwork_web` — the browser print dialog and clipboard |
| `yaml` | <https://pub.dev/packages/yaml>, the Dart project authors and Kirill Simonov | MIT | `tom_webwork_build` |
| `tom_build_base` | <https://pub.dev/packages/tom_build_base>, Peter Nicolai Alexis Kyaw | BSD-3-Clause | `tom_webwork_build` — the workspace's command-line framework and the CI run, lock, logs and summary line (`ci.dart`) |
| `tom_basics` | <https://pub.dev/packages/tom_basics>, Peter Nicolai Alexis Kyaw | BSD-3-Clause | `tom_webwork_app`, `tom_webwork_web`, `tom_webwork_webforge` — the structured diagnostics port and its file sink, and the small utilities (cancellation, hashing, YAML, globs, the protected clipboard, the output transcript a script run is shown with) |
| `tom_board_ui` | Tom workspace, `tom_ai/modules/tom_board_ui`, Peter Nicolai Alexis Kyaw | BSD-3-Clause | `tom_webwork_app`, `tom_webwork_web`, `tom_webwork_webforge` — the board widget, whose texts each root mounts and installs |
| `tom_todo_ui` | Tom workspace, `tom_ai/modules/tom_todo_ui`, Peter Nicolai Alexis Kyaw | BSD-3-Clause | `tom_webwork_app`, `tom_webwork_web`, `tom_webwork_webforge` — the checklist editor and the todo widgets, whose texts each root mounts and installs |
| `tom_calendar_ui` | Tom workspace, `tom_ai/modules/tom_calendar_ui`, Peter Nicolai Alexis Kyaw | BSD-3-Clause | `tom_webwork_app`, `tom_webwork_web`, `tom_webwork_webforge` — the calendar view and fields, whose texts each root mounts and installs |
| `tom_contacts_ui` | Tom workspace, `tom_ai/modules/tom_contacts_ui`, Peter Nicolai Alexis Kyaw | BSD-3-Clause | `tom_webwork_app`, `tom_webwork_web`, `tom_webwork_webforge` — the contact widgets, whose texts each root mounts and installs |
| `tom_rich_text_editor` | Tom workspace, `tom_ai/modules/tom_rich_text_editor`, Peter Nicolai Alexis Kyaw | BSD-3-Clause (the `appflowy_editor` fork it declares is used under MPL-2.0, as the libraries' `THIRD_PARTY.md` states) | `tom_webwork_app`, `tom_webwork_web`, `tom_webwork_webforge` — the rich-text editor, its tool bar and the Markdown file editor, whose texts each root mounts and installs |
| `tom_sheet_ui` | Tom workspace, `tom_ai/modules/tom_sheet_ui`, Peter Nicolai Alexis Kyaw | BSD-3-Clause (the `pluto_grid` fork it declares is MIT, as the libraries' `THIRD_PARTY.md` states) | `tom_webwork_app`, `tom_webwork_web`, `tom_webwork_webforge` — the spreadsheet grid, whose texts each root mounts and installs |
| `tom_forge_quest_view` | Tom Forge, `tom_ai/modules_forge/tom_forge_quest_view`, Peter Nicolai Alexis Kyaw | BSD-3-Clause | `tom_webwork_app`, `tom_webwork_webforge` — the quest view (its own package, without the panel shell), whose texts and declarations each root mounts under its package name |
| `tom_forge_office_lok` | Tom Forge, `tom_ai/modules_forge/tom_forge_office_lok`, Peter Nicolai Alexis Kyaw | BSD-3-Clause | `tom_webwork_app` — the LibreOfficeKit office editor a document's office file sections open in (07_woneb11, WF-1), over `tom_office_editor`; its texts and declarations mounted under its package name |
| `tom_office_secrets` | Tom Modules, `tom_ai/modules/tom_office_secrets`, Peter Nicolai Alexis Kyaw | BSD-3-Clause | `tom_webwork_app` — the office editor's last password host, the Tom Secrets Manager through `tsm`'s helper `office-credential-tsm` (webwork wwtsm3), over `tom_office_passwords` and `tom_secrets_client` |
| `tom_forge_pdf_pdfium` | Tom Forge, `tom_ai/modules_forge/tom_forge_pdf_pdfium`, Peter Nicolai Alexis Kyaw | BSD-3-Clause | `tom_webwork_app`, `tom_webwork_mobile` — the PDFium PDF editor, the default for a PDF file section, over `tom_pdf_editor` and `tom_pdf_pdfium` |
| `tom_forge_pdf_pdfjs` | Tom Forge, `tom_ai/modules_forge/tom_forge_pdf_pdfjs`, Peter Nicolai Alexis Kyaw | BSD-3-Clause | `tom_webwork_app` — the pdf.js view under *Open with*, over `tom_pdf_pdfjs`; `tom_webwork_web` — the PDF editor a document's PDF file sections open in (07_woneb16, OR-13 (c)), pdf.js from the application's own assets |
| `tom_forge_office_zetaoffice` | Tom Forge, `tom_ai/modules_forge/tom_forge_office_zetaoffice`, Peter Nicolai Alexis Kyaw | BSD-3-Clause | `tom_webwork_web` — the office editor a document's office file sections open in (07_woneb16, FQ-4 (b)): ZetaOffice in an iframe, over `tom_office_zetaoffice`; offered only in a build with `WEBWORK_ZETAOFFICE` until the CDN use is agreed with allotropia (legal L-2) |
| `tom_file_system` | Tom workspace, `tom_ai/basics/tom_file_system`, Peter Nicolai Alexis Kyaw | BSD-3-Clause | `tom_webwork_app`, `tom_webwork_web` — the file system the office and PDF editors' storage hook takes |
| `tom_file_session` | Tom workspace, `tom_ai/modules/tom_file_session`, Peter Nicolai Alexis Kyaw | BSD-3-Clause | `tom_webwork_app`, `tom_webwork_mobile`, `tom_webwork_web` — the document storage (`TomDocumentStorage`) the office and PDF editors' storage hook takes |
| `tom_core_kernel_base` | Tom workspace, `tom_ai/core/tom_core_kernel_base`, Peter Nicolai Alexis Kyaw | BSD-3-Clause | `tom_webwork_app`, `tom_webwork_web` — Tom Core's texts and authorization: the root's own texts (`TomTexts`) and the catalogue adapter each root installs before its first widget |
| `tom_flutter_ui` | Tom workspace, `tom_ai/core/tom_flutter_ui`, Peter Nicolai Alexis Kyaw | BSD-3-Clause | `tom_webwork_web` — the Tom widgets the root's own iCalendar paste dialog is drawn with, their texts and grades read by id |
| `tom_annotations_ui` | Tom workspace, `tom_ai/modules/tom_annotations_ui`, Peter Nicolai Alexis Kyaw | BSD-3-Clause | `tom_webwork_app`, `tom_webwork_web`, `tom_webwork_webforge` — the annotation panel's texts and declarations, mounted under its package name |
| `tom_storage_ui` | Tom workspace, `tom_ai/modules/tom_storage_ui`, Peter Nicolai Alexis Kyaw | BSD-3-Clause | `tom_webwork_app`, `tom_webwork_web`, `tom_webwork_webforge` — the storage dialogs, whose texts each root mounts and installs |
| `tom_host_ui` | Tom workspace, `tom_ai/modules/tom_host_ui`, Peter Nicolai Alexis Kyaw | BSD-3-Clause | `tom_webwork_app`, `tom_webwork_web` — the two-flavour clipboard, the protected-clipboard bindings and the print path, on the desktop and (over `web`) in the browser |
| `tom_credentials_ui` | Tom workspace, `tom_ai/modules/tom_credentials_ui`, Peter Nicolai Alexis Kyaw | BSD-3-Clause | `tom_webwork_app`, `tom_webwork_web` — the key and token prompts, the sign-in item and the platform keychain (over `flutter_secure_storage`) |
| `tom_ui_support` | Tom workspace, `tom_ai/modules/tom_ui_support`, Peter Nicolai Alexis Kyaw | BSD-3-Clause | `tom_webwork_app`, `tom_webwork_web` — the host for widgets still built on the in-SDK Material library, set as the application's builder so their overlays find a Material and its localizations |
| `tom_ai_trail_ui` | Tom workspace, `tom_ai/modules/tom_ai_trail_ui`, Peter Nicolai Alexis Kyaw | BSD-3-Clause | `tom_webwork_app` — the AI trail view: a tab per session, answers through `tom_file_editors`' Markdown renderer |
| `tom_llm` | Tom workspace, `tom_ai/basics/tom_llm`, Peter Nicolai Alexis Kyaw | BSD-3-Clause | `tom_webwork_app` — the provider contract, the run-event union with its run account, the AI sessions and trails, the live-trail and summary-trail formats with their file writer, and the Node search |
| `tom_core_agentic` | Tom workspace, `tom_ai/core_extension/tom_core_agentic`, Peter Nicolai Alexis Kyaw | BSD-3-Clause | `tom_webwork_app`, `tom_webwork_web`, `tom_webwork_webforge` — in `agent_tools.dart`, the agent tool framework: declared tools and their registry, the permission scope and its gate order, the invocation record with execution consent, the audit trail, the native and in-process MCP presentations, and preview-then-apply runs; in `agent_sdk.dart`, used by `_ai` and `_app` alone, the Agent SDK transports (the VS Code CLI server, through `tom_vscode_scripting_api`, and the standalone Node child), the session isolates, the availability gate, and the AI server with its install |
| `tom_core_storage` | Tom workspace, `tom_ai/core/tom_core_storage`, Peter Nicolai Alexis Kyaw | BSD-3-Clause | `tom_webwork_app`, `tom_webwork_web`, `tom_webwork_webforge` — the storage port, media, on-disk cache and offline commit journal, the local filesystem, the GitHub backend, the IndexedDB medium and the cache cipher; and, in `settings.dart`, the key port, the secret-store port, the device settings file and the settings-key bootstrap, identity and storage locations |
| `tom_core_sync` | Tom workspace, `tom_ai/core_extension/tom_core_sync`, Peter Nicolai Alexis Kyaw | BSD-3-Clause | `tom_webwork_app`, `tom_webwork_web` — the keyed three-way merge, conflict records, the history port and its file-medium store, and the sync engine and scheduler |
| `tom_kdbx_store` | Tom workspace, `tom_ai/core_extension/tom_kdbx_store`, Peter Nicolai Alexis Kyaw | BSD-3-Clause | `tom_webwork_app`, `tom_webwork_web` — the KDBX record store, entry history behind the sync history port, the assets entry, the encrypted settings container with its key, token, location and identity groups, and the KDBX key binding |
| `tom_github_api` | Tom workspace, Peter Nicolai Alexis Kyaw | BSD-3-Clause | `tom_webwork_web` |
| `tom_forge_kit` | Tom Forge, Peter Nicolai Alexis Kyaw | BSD-3-Clause | `tom_webwork_app`, `tom_webwork_web`, `tom_webwork_webforge` — Forge's kit (the browser root registers the PDF and office editors with it): Webwork's Forge module is constructed in its package's scope (`forgeInScope`), where the root mounts its texts; the desktop root keeps the kit's settings of the device in its `ForgeFileStateStore` |
| `tom_forge_suite` | Tom Forge, Peter Nicolai Alexis Kyaw | BSD-3-Clause | `tom_webwork_webforge` — Tom Forge as a library: its modules, the tom_forge application, the launcher an app built on Forge starts from, and the Dart editor's summaries it carries |
| `tom_specs_editor` | Tom Forge, Peter Nicolai Alexis Kyaw | BSD-3-Clause | `tom_webwork_webforge` — the TomSpecs document editor, offered for a `*.docspecs.yaml` / `*.tomspecs.yaml` beside the YAML editor |
| `tom_dart_editor` | Tom Forge, Peter Nicolai Alexis Kyaw | BSD-3-Clause | `tom_webwork_app`, `tom_webwork_web`, `tom_webwork_webforge` |
| `tom_dart_analysis` | Tom Forge, Peter Nicolai Alexis Kyaw | BSD-3-Clause | `tom_webwork_app`, `tom_webwork_web`, `tom_webwork_webforge` — the script editor's analysis: the summary scopes, the summary-backed analyzer and the editor with it built in |

The rows from `tom_build_base` on are by Webwork's own author. They are listed because they
are separate works with their own terms: Webwork depends on them and they
never depend on Webwork, so Webwork's licence does not extend to them.
Every Forge package (`tom_forge_modules`, `tom_forge`) is BSD-3-Clause, so the
whole Forge path that Webforge and the D33 script editor link is under the
same terms as Webwork.

## Shipped assets

- **mermaid.js 11.13.0 — MIT.** <https://github.com/mermaid-js/mermaid>, by
  Knut Sveidqvist and the Mermaid contributors, unmodified: the distribution
  build `dist/mermaid.min.js` (2,894 KB). The Tom UI module
  `tom_mermaid_view` ships it as a Flutter asset (`assets/js/mermaid.min.js`,
  its licence text beside it in `assets/js/LICENSE`) and renders the Markdown editor's ```` ```mermaid ````
  blocks with it in a webview, so every root that links `tom_md_editor` carries
  it: `tom_webwork_app`, `tom_webwork_webforge`, `tom_webwork_forge`. The
  browser root (`tom_webwork_web`) does not. The build bundles Mermaid's own dependencies under MIT,
  ISC (`d3`), BSD-3-Clause (`d3-sankey`) and, for DOMPurify, MPL-2.0 or
  Apache-2.0 at the user's choice (used under Apache-2.0); the full list is in
  `tom_ai/modules/tom_mermaid_view/THIRD_PARTY.md`.

- **`notifications_service_worker.js` — BSD-3-Clause.** From
  `flutter_local_notifications_web` (<https://pub.dev/packages/flutter_local_notifications_web>,
  Michael Bui), unmodified, a Flutter asset of that package
  (`web/notifications_service_worker.js`). The browser root registers it as
  its notifications' service worker, so a system notification's action
  buttons reach the page (D4 §2.10). It comes with
  `flutter_local_notifications`, which `tom_webwork_desktop` declares (listed
  in the libraries' `THIRD_PARTY.md`), so every root's bundle carries the
  file; only the browser root runs it. The Linux half of the same plugin talks
  to the notification server through `dbus`, MPL-2.0, which the libraries'
  file states.

## Fonts in test support

`tom_ui_testing` (`tom_ai/modules/tom_ui_testing`, a dev dependency) carries one
font file, **not shipped**: Google's
monochrome Noto Emoji (`fonts/NotoEmoji.ttf`, from
<https://github.com/google/fonts/tree/main/ofl/notoemoji>, © 2013 Google LLC),
under the **SIL Open Font License 1.1**, whose text is beside it in
`fonts/OFL.txt`. Its golden harness draws emoji with it, and
so do `tom_webwork_app`'s goldens. The file sits outside `lib/` and is declared
as no Flutter asset, so it travels with the package's source and never into an
application's bundle.

## Vendored and shipped components

Native and web components that reach a user of the desktop or the browser
application without being a Dart package: vendored in a Tom package (its `third_party/`
folders and the licence files of its assets) or loaded from the binaries
layer. The Dart audit above does not see them;
`tom_webwork_app/test/woneb11_vendored_components_test.dart` lists every
vendored component of the Tom packages the desktop and the browser
application link and
fails when one has no row here (its folder, `<package>/<folder>` in
backticks, in the *Where* column; a component outside the Tom packages is
named without backticks), when a row names a folder that holds none, or when
a licence file in it is outside the admitted families: the permissive ones
above, for fonts and data the SIL Open Font License 1.1 and CC0-1.0, and
MPL-2.0 (file-level copyleft) when the component says where its source is (a
`SOURCE.md` beside it or a URL in its row). The licence texts are beside
each component; each Tom package's own `THIRD_PARTY.md` describes what it
vendors.

Programs the application starts as processes from the binaries layer (the
office editor's LibreOfficeKit helper `tom_office_host`) are no packages the
application links. The same test checks them from `tom_binaries/LICENSE`:
every binary names its package, and every component that package vendors has
a row in the package's own `THIRD_PARTY.md` and an admitted licence, MPL-2.0
with its source included.

| Component | Where | Licence | How it reaches a user |
| --- | --- | --- | --- |
| PDFium — its public headers (pdfium-binaries `chromium/8152`) | `tom_pdf_pdfium/third_party/pdfium` | BSD-3-Clause | read at build time into the FFI bindings; not shipped as files |
| PDFium — the library `libpdfium` per platform (`.dylib` on macOS, `.so` on Linux, `.dll` on Windows) | the binaries layer (the tom_binaries repository, pdfium/*platform*/) | BSD-3-Clause, with permissive third-party code built in (FreeType, HarfBuzz, ICU, libjpeg-turbo, OpenJPEG, libpng, zlib, lcms2, abseil), one text each in its `licenses/` folder | loaded at run time by the PDF editor; not shipped inside a desktop app. The phone and tablet app (`tom_webwork_mobile`) carries it: `tom_pdf_pdfium`'s build hook bundles the Android (`libpdfium.so`, arm64 and x64) and iOS (`pdfium.framework`, iOS 17) builds of the same release into it |
| pdf.js 6.5.438 (Mozilla), the legacy viewer build and its viewer components | `tom_pdf_pdfjs/third_party/pdfjs` | Apache-2.0; its data: OpenJPEG BSD-2-Clause, the JBIG2 decoder BSD-3-Clause, qcms and QuickJS MIT, the CMaps BSD-3-Clause (Adobe), the ICC profiles CC0-1.0, the Foxit fonts BSD-3-Clause, Liberation Sans 2.1.5 OFL-1.1 | shipped as Flutter assets, served to the pdf.js view's webview (`tom_forge_pdf_pdfjs` → `tom_pdf_pdfjs`); in the browser application loaded from its own assets into the view's iframe |
| zetajs (allotropia), the UNO bridge of the ZetaOffice page | `tom_office_zetaoffice/assets/zetaoffice` | MIT | shipped as a Flutter asset of the browser application (`tom_forge_office_zetaoffice` → `tom_office_zetaoffice`), loaded into the ZetaOffice iframe |
| ZetaOffice (`soffice.js`, `soffice.wasm`, `soffice.data`) | the user's browser's download from allotropia's CDN (`cdn.zetaoffice.net`), after the user confirms | MPL-2.0 (LibreOffice) | never shipped, hosted or mirrored by Webwork; offered only in a build with `WEBWORK_ZETAOFFICE` until the CDN use is agreed with allotropia (legal L-2) |
| The LibreOfficeKit helper `tom_office_host` — BSD-3-Clause, built with LibreOffice's MPL-2.0 LibreOfficeKit headers (LibreOffice `libreoffice-26.8.3.1`, unmodified) and the FFIgen bindings of them, their Source Code Form named in `tom_office_host/third_party/libreofficekit/SOURCE.md` and the files themselves (`tom_office_host/THIRD_PARTY.md`) | the binaries layer (the tom_binaries repository, tom/*platform*/) | BSD-3-Clause; the LibreOfficeKit headers MPL-2.0 | started as a process by the office editor; not shipped inside the app |
| LibreOffice | the user's own installation (detected; installed by the user through the install help, never by Webwork) | MPL-2.0 (LibreOffice) | used by the helper as installed; never shipped, never bundled |

## The AI server payload

The desktop application carries a Node.js program beside its executable,
under `ai/`: `agent_sdk_server.js`, its `package.json` and its
`package-lock.json`, from `tom_core_agentic/node`. These three files are the
Tom workspace's own, **BSD-3-Clause**, and they are all the application ships
of the AI server. It runs as a separate
process and is absent from the browser build.

**The packages below are not shipped.** They are what the server loads, and
the user installs them — on request, from the app's AI notice, with `npm ci`
from the shipped lockfile into the app's data folder — obtaining them from the
npm registry under their publishers' terms. The Claude Agent SDK and the Claude
Code CLI in particular are installed by the user **under Anthropic's terms**;
Webwork neither distributes them nor relicenses them. See
`tom_core_agentic/README.md`, "Installing the server".

| Package | Upstream | Licence |
| --- | --- | --- |
| `@anthropic-ai/claude-agent-sdk` | Anthropic PBC — <https://www.npmjs.com/package/@anthropic-ai/claude-agent-sdk>, version 0.3.286 | **Not open source.** © Anthropic PBC, all rights reserved; use is subject to Anthropic's legal agreements, <https://code.claude.com/docs/en/legal-and-compliance> |
| `@anthropic-ai/claude-agent-sdk-<platform>` | Anthropic PBC — the native Claude Code CLI the SDK spawns; npm installs the one for the user's Node platform | **Not open source**, on the same terms as the SDK |
| `@anthropic-ai/sdk` | <https://github.com/anthropics/anthropic-sdk-typescript>, Anthropic PBC | MIT — a peer of the SDK |
| `@modelcontextprotocol/sdk` | <https://github.com/modelcontextprotocol/typescript-sdk>, Anthropic PBC | MIT — a peer of the SDK |
| `zod` | <https://github.com/colinhacks/zod>, Colin McDonnell | MIT — a peer of the SDK |

The rest of the installed tree is what those packages depend on, under MIT,
ISC, BSD-2-Clause, BSD-3-Clause or Unlicense terms, each installed with the
licence files its publisher shipped. The Claude Agent SDK is neither covered by the server's BSD-3-Clause
licence nor by Webwork's BSD-3-Clause licence, nor relicensed by either.
