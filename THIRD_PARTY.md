# Third-party software

Webwork is licensed under the BSD 3-Clause License; the text is in
[`LICENSE`](LICENSE). That licence covers Webwork's own code. This file lists
the work of others that Webwork is built on, and the terms each of them set.

It lists the **direct** dependencies of every `tom_webwork_*` package — the
union of what the three shipped roots (`tom_webwork_app`, `tom_webwork_web`,
`tom_webwork_forge`) link. Development-only dependencies are not conveyed with
the product and are not listed. Transitive packages are not listed here: a
Flutter build collects the licence text of every package it links, transitive
ones included, into the application it produces.

The list is maintained by hand and checked by
`tom_webwork_core/test/wonecodeprpd10_third_party_test.dart`, which fails when a
package declares a dependency that has no row here, or a row names a dependency
nothing declares.

## Modified third-party work

Webwork consumes six packages in a form that differs from what their
original authors published.

### `kpasslib` — MIT

- **Upstream:** <https://github.com/korovan-software/kpasslib>, by Vladimir
  Skorokhodov. Version 1.1.2.
- **Modified.** `tom_kdbx_store` uses the fork, published on pub.dev as
  [`tom_kpasslib`](https://pub.dev/packages/tom_kpasslib) `1.1.2+tom.4` from
  <https://github.com/al-the-bear/tom_kpasslib>, branch `tom/1.1.2-patches`.
  The branch is upstream 1.1.2 plus these changes:
  - 2026-11-12 — runs on the web (no `dart:io` in the library), the KDF
    parameters of a new database can be set, and `xml` 7 is allowed; published
    as `tom_kpasslib`.
  - 2026-11-12 — a KDBX 4 binary's protected flag is read the right way round
    (upstream read it inverted, so every save flipped it).
  - 2026-11-12 — KDBX 3: the XML is built in document order, so a protected
    binary keeps the protected values readable.
  - 2026-11-19 — the auto-type types are exported.
- **Where the changes are:** the commits on that branch after upstream's
  1.1.2. Each is a single-purpose commit.
- **Used by:** no `tom_webwork_*` package directly. `tom_kdbx_store` (in the
  Tom workspace at `tom_ai/core_extension/tom_kdbx_store`) is the one package that declares
  `tom_kpasslib`, under KDBX types of its own, and Webwork reaches KDBX only
  through that package — `tom_webwork_core` behind its `tom_webwork_kdbx.dart`
  entry point, and the desktop roots.

### `appflowy_editor` — used under MPL-2.0

- **Upstream:** <https://github.com/AppFlowy-IO/appflowy-editor>, by AppFlowy
  and its contributors. Version 6.2.0. Upstream releases all of its code under
  both the GNU Affero General Public License version 3 and the Mozilla Public
  License 2.0.
- **Used under MPL-2.0.** Of the two licences upstream offers, Webwork takes
  the editor under the Mozilla Public License 2.0, in Webwork and in
  Webforge. Webwork's own licence is BSD-3-Clause, and the AGPL would
  extend its copyleft — network-use clause (AGPL §13) included — over the
  whole application. The MPL is file-level: the editor's files, those the
  fork modified included, stay under MPL-2.0 and their source must stay
  available, while the application they are built into, a Larger Work (MPL
  §3.3), is conveyed under BSD-3-Clause.
- **With every release:** the fork's `LICENSE`, which carries the MPL-2.0 text
  beside the AGPL's and which a Flutter build collects into the application's
  licence page; and the Source Code Form of the editor as built (MPL §3.2) —
  the fork's branch below at the commit the release's lockfiles resolve (the
  `resolved-ref` of `appflowy_editor`), which is public on GitHub.
- **Modified.** Webwork uses the fork
  <https://github.com/al-the-bear/tom_appflowy_editor>, branch
  `tom/6.2.0-flutter-3.44`. The branch is the published 6.2.0 plus three
  changes:
  - 2026-07-20 — `TextInputClient.onFocusReceived` implemented, which
    Flutter 3.44 and later require.
  - 2026-10-02 — the `device_info_plus` constraint widened to `<14`.
  - 2026-10-05 — `file_picker` raised to `^12`, and the editor's internal
    picker service adapted to its API.
- **Where the changes are:** the commits on that branch after the 6.2.0
  import. The modified source files remain under MPL-2.0; its text is at
  <https://mozilla.org/MPL/2.0/> and in the fork's `LICENSE`.
- **Used by:** `tom_webwork_documents`.

### `pluto_grid` — MIT

- **Upstream:** <https://github.com/bosskmk/pluto_grid>, by PlutoGrid
  (bosskmk). Version 8.1.0. Copyright (c) 2020 PlutoGrid.
- **Modified.** Webwork uses the fork
  <https://github.com/al-the-bear/tom_pluto_grid>, branch
  `tom/8.1.0-row-heights`. The branch is upstream's `8.1.0` tag plus one
  change:
  - 2026-10-05 — per-row heights: a `PlutoRow.height`, the body and
    frozen-column lists laid out by each row's own extent, and scrolling,
    paging and pointer selection following those extents. A generic grid
    feature, offered upstream as a pull request; nothing in it is specific
    to Webwork.
- **Where the changes are:** the commits on that branch after the `8.1.0`
  tag, recorded in `tom_webwork_spreadsheets/pluto_grid_fork.yaml` and held
  by `tom_webwork_spreadsheets/test/woneqrb11_fork_conformance_test.dart`.
  The modified files remain under upstream's MIT terms.
- **Used by:** `tom_webwork_spreadsheets`.

### `tom_d4rt` — MIT

- **Upstream:** d4rt, by Moustapha Kodjo Amadou, first published in 2025.
  Copyright (c) 2025 Moustapha Kodjo Amadou.
- **Modified.** `tom_d4rt` is an extended clone of d4rt, published on pub.dev
  and developed at <https://github.com/al-the-bear/tom_d4rt>, whose history
  holds the changes.
- **Used by:** `tom_webwork_scripts`.

### `dcli` — MIT

- **Upstream:** <https://github.com/onepub-dev/dcli>, by S. Brett Sutton and
  contributors. Version 10.4.7.
- **Modified.** Published on pub.dev as
  [`tom_dcli`](https://pub.dev/packages/tom_dcli) `10.4.7+tom.1` from
  <https://github.com/al-the-bear/tom_dcli>, branch `tom/10.4.7-no-ini`:
  upstream 10.4.7 plus two commits — `Parser.iniDecode()` reads INI files with
  dcli's own `IniConfig` instead of the `ini` package, which is LGPL-3.0
  (offered upstream from the branch `pr/drop-ini`), and the package renamed to
  `tom_dcli`, its libraries `package:tom_dcli/...`.
- **Used by:** no `tom_webwork_*` package directly. `tom_d4rt_dcli` 2.0.0, the
  bridge corpus `tom_webwork_scripts` grants a `full`-profile script, is built
  on it; a script imports it as `package:tom_dcli/dcli.dart`.

### `flutter_inappwebview` — Apache-2.0

- **Upstream:** <https://github.com/pichillilorenzo/flutter_inappwebview>, by
  Lorenzo Pichilli. Version 6.2.0-beta.3. Copyright 2023 Lorenzo Pichilli.
  The package is federated: `flutter_inappwebview` and its seven companions
  `flutter_inappwebview_platform_interface`, `flutter_inappwebview_android`,
  `flutter_inappwebview_ios`, `flutter_inappwebview_macos`,
  `flutter_inappwebview_linux`, `flutter_inappwebview_windows` and
  `flutter_inappwebview_web`, each under Apache-2.0.
- **Modified.** Webwork's path to it is the fork
  <https://github.com/al-the-bear/flutter_inappwebview>, branch `main`, checked
  out in the Tom workspace at `tom_ai/xternal/tom_flutter_inappwebview`. The
  branch is upstream 6.2.0-beta.3 plus these changes:
  - 2026-03-28 — the federated packages depend on each other by path rather
    than by published version;
  - 2026-04-12 — the Linux implementation's texture and software-rendering
    path (`flutter_inappwebview_linux/linux/`);
  - 2026-06-30 — a build-tool marker file; no change to the library;
  - 2026-11-17 — the Linux implementation bundles the WPE libraries under
    their SONAMEs (`flutter_inappwebview_linux/linux/CMakeLists.txt`), with
    the notes in `flutter_inappwebview_linux/WPE_BACKEND.md`.
  The other commits after upstream's only re-resolve the example
  applications' lockfiles.
- **Where the changes are:** the commits on that branch by `al-the-bear` after
  upstream's 2026-02-10 commit. The modified files remain under Apache-2.0.
- **Used by:** no `tom_webwork_*` package directly. The Tom UI module
  `tom_mermaid_view` (`tom_ai/modules`) depends on it: the Markdown editor's Mermaid diagrams
  (`tom_md_editor`, linked through `tom_webwork_workspace` by `tom_webwork_app`
  and `tom_webwork_webforge`, and through Forge's shell by
  `tom_webwork_forge`). The D33 script editor (`tom_dart_editor`, `tom_dart_analysis`) does not
  reach it, and neither does the browser root (`tom_webwork_web`; seam
  BROWSER-REACH).

## Dart and Flutter packages

| Package | Upstream | Licence | Used by |
| --- | --- | --- | --- |
| `flutter` | The Flutter SDK — <https://github.com/flutter/flutter>, the Flutter Authors | BSD-3-Clause | every Flutter package |
| `appflowy_editor` | see *Modified third-party work* | MPL-2.0 (used under; offered as AGPL-3.0 or MPL-2.0) | `tom_webwork_documents` |
| `tom_d4rt` | see *Modified third-party work* | MIT | `tom_webwork_scripts` |
| `analyzer` | <https://pub.dev/packages/analyzer>, the Dart project authors | BSD-3-Clause | `tom_webwork_scripts`, `tom_webwork_views`, `tom_webwork_app`, `tom_webwork_web`, `tom_webwork_webforge` |
| `archive` | <https://pub.dev/packages/archive>, Brendan Duncan | MIT | `tom_webwork_core` |
| `collection` | <https://pub.dev/packages/collection>, the Dart project authors | BSD-3-Clause | `tom_webwork_documents` |
| `cupertino_icons` | <https://pub.dev/packages/cupertino_icons>, Vladimir Kharlampidi and the Flutter Authors | MIT | `tom_webwork_app`, `tom_webwork_web` |
| `file_picker` | <https://pub.dev/packages/file_picker>, Miguel Ruivo | MIT | `tom_webwork_forge` |
| `file_selector` | <https://pub.dev/packages/file_selector>, the Flutter Authors | BSD-3-Clause | `tom_webwork_app` |
| `http` | <https://pub.dev/packages/http>, the Dart project authors | BSD-3-Clause | `tom_webwork_desktop`, `_app` — the client the git tier reaches servers through |
| `meta` | <https://pub.dev/packages/meta>, the Dart project authors | BSD-3-Clause | `tom_webwork_core` |
| `path` | <https://pub.dev/packages/path>, the Dart project authors | BSD-3-Clause | `tom_webwork_core`, `tom_webwork_workspace`, `tom_webwork_desktop`, `tom_webwork_testkit`; `tom_webwork_build`, which is CI tooling and is not shipped |
| `path_provider` | <https://pub.dev/packages/path_provider>, the Flutter Authors | BSD-3-Clause | `tom_webwork_app`, `tom_webwork_webforge` |
| `provider` | <https://pub.dev/packages/provider>, Remi Rousselet | MIT | `tom_webwork_documents` — how the editor package's own block components reach the `EditorState`; the two components written here (`code`, `webwork_page_break`) do the same |
| `pluto_grid` | see *Modified third-party work* | MIT | `tom_webwork_spreadsheets` |
| `table_calendar` | <https://pub.dev/packages/table_calendar>, Aleksander Woźniak | Apache-2.0 | `tom_webwork_calendars` |
| `url_launcher` | <https://pub.dev/packages/url_launcher>, the Flutter Authors | BSD-3-Clause | `tom_webwork_passwords` — the D10 §5 open-in-browser affordance on a password section's URL field |
| `uuid` | <https://pub.dev/packages/uuid>, Yulian Kuncheff | MIT | `tom_webwork_core`, `_ui`, `_app`, `_todos`, `_calendars`, `_scripts` |
| `web` | <https://pub.dev/packages/web>, the Dart project authors | BSD-3-Clause | `tom_webwork_web`; `tom_host_ui` — the browser print dialog and clipboard |
| `yaml` | <https://pub.dev/packages/yaml>, the Dart project authors and Kirill Simonov | MIT | `tom_webwork_core`, `_documents`, `_spreadsheets`; `tom_webwork_build`, which is CI tooling and is not shipped |
| `tom_build_base` | <https://pub.dev/packages/tom_build_base>, Peter Nicolai Alexis Kyaw | BSD-3-Clause | `tom_webwork_build`, which is CI tooling and is not shipped — the workspace's command-line framework and the CI run, lock, logs and summary line (`ci.dart`) |
| `tom_d4rt_dcli` | <https://github.com/al-the-bear/tom_d4rt>, Peter Nicolai Alexis Kyaw | BSD-3-Clause | `tom_webwork_scripts` |
| `tom_d4rt_host` | Tom workspace, `tom_ai/d4rt/tom_d4rt_host`, Peter Nicolai Alexis Kyaw | BSD-3-Clause | `tom_webwork_scripts` — the resident worker isolate a script runs in, one interpreter per bridge set, the parsed-program cache and the capture of what a run prints |
| `tom_basics` | <https://pub.dev/packages/tom_basics>, Peter Nicolai Alexis Kyaw | BSD-3-Clause | `tom_webwork_core`, `_ai`, `_app`, `_calendars`, `_desktop`, `_documents`, `_forge`, `_passwords`, `_scripts`, `_spreadsheets`, `_ui`, `_web`, `_webforge`, `_workspace`; `tom_host_ui`, `tom_file_editors`, `tom_todo_ui` — the structured diagnostics port and its file sink, and the small utilities (cancellation, hashing, YAML, globs, the protected clipboard, the output transcript a script run is shown with) |
| `tom_ui_support` | Tom workspace, `tom_ai/modules/tom_ui_support`, Peter Nicolai Alexis Kyaw | BSD-3-Clause | `tom_webwork_documents`, `_forge`, `_passwords`, `_spreadsheets`, `_todos`, `_ui`, `_workspace` — readable colours (WCAG AA), the editing-surface marker, the notice queue |
| `tom_host_ui` | Tom workspace, `tom_ai/modules/tom_host_ui`, Peter Nicolai Alexis Kyaw | BSD-3-Clause | `tom_webwork_app`, `_desktop`, `_forge`, `_ui`, `_web` — the two-flavour clipboard, the protected-clipboard bindings and the print path, on the desktop and (over `web`) in the browser |
| `tom_credentials_ui` | Tom workspace, `tom_ai/modules/tom_credentials_ui`, Peter Nicolai Alexis Kyaw | BSD-3-Clause | `tom_webwork_app`, `_desktop`, `_forge`, `_ui`, `_web` — the key and token prompts, the sign-in item and the platform keychain (over `flutter_secure_storage`) |
| `tom_sync_ui` | Tom workspace, `tom_ai/modules/tom_sync_ui`, Peter Nicolai Alexis Kyaw | BSD-3-Clause | `tom_webwork_ui` — the sync status and its indicator, the three-way merge view |
| `tom_calendar_ui` | Tom workspace, `tom_ai/modules/tom_calendar_ui`, Peter Nicolai Alexis Kyaw | BSD-3-Clause | `tom_webwork_calendars`, `_views` — the date, time and repeat fields and the appointment editor |
| `tom_file_editors` | Tom workspace, `tom_ai/modules/tom_file_editors`, Peter Nicolai Alexis Kyaw | BSD-3-Clause | `tom_webwork_ui`, `_workspace` — the text and `.env` editors, the source editor, YAML and Markdown highlighting, the schema cache and the Markdown renderer (over `markdown`, MIT `highlight` and BSL-1.0 `json_schema`) |
| `tom_todo_ui` | Tom workspace, `tom_ai/modules/tom_todo_ui`, Peter Nicolai Alexis Kyaw | BSD-3-Clause | `tom_webwork_todos`, `_workspace`; `_app` and `_views` in tests — the todo row, badges and details editor, and the todo-file editor |
| `tom_ai_trail_ui` | Tom workspace, `tom_ai/modules/tom_ai_trail_ui`, Peter Nicolai Alexis Kyaw | BSD-3-Clause | `tom_webwork_app`, `_desktop`, `_forge`, `_ui` — the AI trail view: a tab per session, answers through `tom_file_editors`' Markdown renderer |
| `tom_llm` | Tom workspace, `tom_ai/basics/tom_llm`, Peter Nicolai Alexis Kyaw | BSD-3-Clause | `tom_webwork_core`, `_ai`, `_app`, `_ui`; `tom_ai_trail_ui` — the provider contract, the run-event union with its run account, the AI sessions and trails, the live-trail and summary-trail formats with their file writer, and the Node search |
| `tom_core_agentic` | Tom workspace, `tom_ai/core_extension/tom_core_agentic`, Peter Nicolai Alexis Kyaw | BSD-3-Clause | `tom_webwork_core`, `_ai`, `_app`, `_desktop`, `_scripts`, `_ui`, `_web`, `_webforge` — in `agent_tools.dart`, the agent tool framework: declared tools and their registry, the permission scope and its gate order, the invocation record with execution consent, the audit trail, the native and in-process MCP presentations, and preview-then-apply runs; in `agent_sdk.dart`, used by `_ai` and `_app` alone, the Agent SDK transports (the VS Code CLI server, through `tom_vscode_scripting_api`, and the standalone Node child), the session isolates, the availability gate, and the AI server with its install |
| `tom_formula` | Tom workspace, `tom_ai/modules/tom_formula`, Peter Nicolai Alexis Kyaw | BSD-3-Clause | `tom_webwork_core`, `_app`, `_desktop`, `_scripts`, `_spreadsheets`, `_ui`; `_forge` and `_views` in tests — the formula engine: the grammar and printer, the function library, dependency-tracked recalculation across sheets, lowering to Dart, the evaluation-backend port, and the conformance corpus |
| `tom_calendar_model` | Tom workspace, `tom_ai/modules/tom_calendar_model`, Peter Nicolai Alexis Kyaw | BSD-3-Clause | `tom_webwork_core`, `_calendars`, `_scripts`, `_ui`; `_app`, `_forge` and `_views` in tests; `tom_calendar_ui` — the calendar model: appointments, the recurrence subset and its editing, time frames, times in words, tasks, and the RFC 5545 codec |
| `tom_todo_model` | <https://pub.dev/packages/tom_todo_model>, Peter Nicolai Alexis Kyaw | BSD-3-Clause | `tom_webwork_core`, `_scripts`, `_todos`, `_ui`, `_workspace`; `_app`, `_forge` and `_views` in tests; `tom_todo_ui` — the shared todo model and the `*.todo.yaml` file codec: the schema's field set, the splice edits, the date-code ids, the decisions journal, the relocation plan |
| `tom_query` | Tom workspace, `tom_ai/basics/tom_query`, Peter Nicolai Alexis Kyaw | BSD-3-Clause | `tom_webwork_core`, `_calendars`, `_ui` — querying indexed records: the condition evaluator the D8 §5.2 grammar lowers to, the property sorter, the index contract, and the backlink index |
| `tom_core_storage` | Tom workspace, `tom_ai/core/tom_core_storage`, Peter Nicolai Alexis Kyaw | BSD-3-Clause | `tom_webwork_core`, `_app`, `_calendars`, `_desktop`, `_documents`, `_forge`, `_todos`, `_ui`, `_views`, `_web`, `_webforge`, `_workspace`; `tom_credentials_ui`, `tom_sync_ui` — the storage port, media, on-disk cache and offline commit journal, the local filesystem, the GitHub backend, the IndexedDB medium and the cache cipher; and, in `settings.dart`, the key port, the secret-store port, the device settings file and the settings-key bootstrap, identity and storage locations |
| `tom_core_sync` | Tom workspace, `tom_ai/core_extension/tom_core_sync`, Peter Nicolai Alexis Kyaw | BSD-3-Clause | `tom_webwork_core`, `_app`, `_forge`, `_ui`, `_web` — the keyed three-way merge, conflict records, the history port and its file-medium store, and the sync engine and scheduler |
| `tom_kdbx_store` | Tom workspace, `tom_ai/core_extension/tom_kdbx_store`, Peter Nicolai Alexis Kyaw | BSD-3-Clause | `tom_webwork_core`, `_app`, `_desktop`, `_forge` — the KDBX record store, entry history behind the sync history port, the assets entry, the encrypted settings container with its key, token, location and identity groups, and the KDBX key binding |
| `tom_crypto` | <https://pub.dev/packages/tom_crypto>, Peter Nicolai Alexis Kyaw | BSD-3-Clause | `tom_webwork_core`, `_passwords` — the protected value a password is held in |
| `tom_github_api` | Tom workspace, Peter Nicolai Alexis Kyaw | BSD-3-Clause | `tom_webwork_core`, `_app`, `_web` |
| `tom_test_support` | Tom workspace, `tom_ai/basics/tom_test_support`, Peter Nicolai Alexis Kyaw | BSD-3-Clause | `tom_webwork_testkit`, which is test support and is not shipped; `tom_ui_testing` (test support, not shipped) — the network wait it binds to a `WidgetTester` |
| `tom_forge_core` | Tom Forge, Peter Nicolai Alexis Kyaw | BSD-3-Clause | `tom_webwork_core`, `_forge` — Forge's undo contract, and the Forge shell the adapter plugs into |
| `tom_file_system` | Tom workspace, `tom_ai/basics/tom_file_system`, Peter Nicolai Alexis Kyaw | BSD-3-Clause | `tom_webwork_forge`, `_ui`, `_workspace` — the file system every workspace read and write goes through |
| `tom_file_session` | Tom workspace, `tom_ai/modules/tom_file_session`, Peter Nicolai Alexis Kyaw | BSD-3-Clause | `tom_webwork_workspace`, `_app`; `tom_file_editors`, `tom_todo_ui` — the per-file editing session the file editors edit through, the tree filter with its presets, and the `.env` codec |
| `tom_forge_ui` | Tom Forge, Peter Nicolai Alexis Kyaw | BSD-3-Clause | `tom_webwork_forge`; `_webforge` in tests |
| `tom_forge_app` | Tom Forge, Peter Nicolai Alexis Kyaw | BSD-3-Clause | `tom_webwork_webforge` — Tom Forge as a library: its modules, the tom_forge application, the launcher an app built on Forge starts from, and the Dart editor's summaries it carries |
| `tom_specs_editor` | Tom Forge, Peter Nicolai Alexis Kyaw | BSD-3-Clause | `tom_webwork_webforge` — the TomSpecs document editor, offered for a `*.docspecs.yaml` / `*.tomspecs.yaml` beside the YAML editor |
| `tom_editors_shared` | Tom Forge, Peter Nicolai Alexis Kyaw | BSD-3-Clause | `tom_webwork_forge` |
| `tom_dart_editor` | Tom Forge, Peter Nicolai Alexis Kyaw | BSD-3-Clause | `tom_webwork_views`, `tom_webwork_app`, `tom_webwork_web`, `tom_webwork_webforge` |
| `tom_dart_analysis` | Tom Forge, Peter Nicolai Alexis Kyaw | BSD-3-Clause | `tom_webwork_views`, `tom_webwork_app`, `tom_webwork_web`, `tom_webwork_webforge` — the script editor's analysis: the summary scopes, the summary-backed analyzer and the editor with it built in |
| `tom_md_editor` | Tom Forge, Peter Nicolai Alexis Kyaw | BSD-3-Clause | `tom_webwork_workspace` — the Markdown editor a `*.md` file's second view is; `_app` in tests |
| `tom_yaml_editor` | Tom Forge, Peter Nicolai Alexis Kyaw | BSD-3-Clause | `tom_webwork_workspace` — the YAML editor a `*.yaml` file opens in; `_app` in tests |

The rows from `tom_build_base` on are by Webwork's own author. They are listed because they
are separate works with their own terms: Webwork depends on them and they
never depend on Webwork, so Webwork's licence does not extend to them.
Every package of the Tom Forge repository is BSD-3-Clause, so the whole Forge
path that `tom_webwork_forge` and the D33 script editor link is under the same
terms as Webwork.

## Copyleft beyond the direct set

`tom_webwork_core/test/kpass3_copyleft_locks_test.dart` reads every package in
every lock of this repository and every package each `tom_webwork_*` package
links: a GPL, AGPL or LGPL package fails it, and an MPL-2.0 one must be named
here. One transitive package is copyleft today:

- **`dbus` — MPL-2.0.** <https://github.com/canonical/dbus.dart>, by
  Canonical, unmodified from pub.dev; the Linux half of `file_picker`
  (`file_picker_linux`) talks to the desktop portal through it. Its files stay
  under MPL-2.0 and their source is the published package on pub.dev
  (MPL §3.2).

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

## On the script editor's path

The table above is the direct set. The packages below it are listed as well,
because Webwork reaches them by path rather than from pub.dev on the D33
script editor's path: its undo stack, the editor kit's controls and its
highlighter interface. Their
terms are
what D33 §3.6 relies on when it says the editor's whole dependency path is under
licences compatible with Webwork's.
`tom_webwork_app/test/woneqr49_editor_licence_path_test.dart` reads the
`LICENSE` of every package on that path, transitively, and fails on a missing
or non-permissive one.

| Package | Upstream | Licence | Reached through |
| --- | --- | --- | --- |
| `tom_text_highlight` | Tom workspace, `tom_ai/modules/tom_text_highlight`, Peter Nicolai Alexis Kyaw | BSD-3-Clause | `tom_dart_editor` → `tom_editors_shared` |
| `tom_ui_controls` | Tom workspace, `tom_ai/modules/tom_ui_controls`, Peter Nicolai Alexis Kyaw | BSD-3-Clause | `tom_dart_editor` → `tom_editors_shared` |
| `tom_undo` | Tom workspace, `tom_ai/basics/tom_undo`, Peter Nicolai Alexis Kyaw | BSD-3-Clause | `tom_dart_editor` → `tom_editors_shared` |

The core test that checks this file holds the table to the pubspecs in both
directions: every package that the editor reaches **by path** and that no
`tom_webwork_*` package declares is named here, and nothing is named here that
the editor does not reach. Packages the editor reaches from pub.dev are not
listed: their notices travel in the built application.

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
