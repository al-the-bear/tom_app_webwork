# Changelog

## 0.1.0

- The Contacts area's texts are mounted (webwork 07_woneb10, D41 §7): `tom_contacts_ui`.
- The Configuration and Account areas' texts and grades are mounted (webwork 06_woneb10, D4 §2.1).
- Reminders and appointments ring as the operating system's notifications under Webforge's own name (webwork 06_woneb6, D4 §2.10).
- The right panel's Activity tab and the notification texts of `tom_webwork_ui` are mounted (webwork 06_woneb5, D4 §2.10).
- The analyzer pin moves from 14.7.0 to 14.8.0 with `tom_webwork_views`, and the script-editor summary bundles (`assets/summaries/sdk_summary.sum`, `webwork-script/packages.sum`) are rebuilt with it on Flutter 3.47.9: the bundler refused an app on another analyzer, and WONEPRPD143-B1 found the committed bundles stale (webwork wwbundles1).
- Webwork's Forge module is constructed under `tom_webwork_forge` and mounted there, with `tom_forge_agentic` and `tom_forge_platform_secrets` (webwork 05d_woneb7). RA-3 holds the mounts and the not-yet-mounted list level with the graph.
- Loads Forge's shell texts (webwork 05d_woneb5): Tom Forge's mount list in `tom-resources:` — the suite under `tom_forge_suite`, the panel shell under `shell`, its views, editors, terminal, desktop host, quests, PDF and office adapters and the website editor — and the TomSpecs document editor with the MD Browser component it renders with. The authorization file is installed at start beside the texts, and the tests read Webforge's own assembled file instead of Tom Forge's.
- `tom_forge_quest_view` mounted (`tom-resources:`) in place of `tom_forge_quests`: the Workspace tab's quest view comes from its own package (tom_forge forgemods8).
- Takes dropped files: `tom_webwork_file_drop`'s target is handed to the Webwork module, so a file dragged onto a section becomes an item (webwork 05a_woneb16).

- The `tom_webwork_ui` texts are mounted (webwork 05a_woneb14).
- `tom_storage_ui` mounted (`tom-resources:`): the location picker, the
  GitHub and git dialogs, the storage step's report and save as read their
  texts there.
- `tom_sheet_ui` and `tom_webwork_spreadsheets` mounted (`tom-resources:`):
  the spreadsheet grid and the section binding read their texts there.
- `tom_rich_text_editor` and `tom_webwork_documents` mounted (`tom-resources:`): the rich-text editor, the formatting group's tool bar, the Markdown file editor and the embed entry read their texts there.
- `tom_calendar_ui` mounted beside `tom_board_ui` and `tom_todo_ui`
  (`tom-resources:`): the calendar view reads its texts there.
- `tom_todo_ui` mounted beside `tom_board_ui` (`tom-resources:`): the
  checklist and the todo transfer bar read their texts there (webwork
  04e_woneb3).
- The root mounts the texts of the packages it shows (`tom-resources:` in
  `buildkit.yaml`, today `tom_board_ui`), commits the assembled
  `assets/resources/tom_webwork_webforge_en.json` and `_auth.json`, and installs the texts
  before the first widget (webwork 04e_woneb2).
- Licensed under the BSD 3-Clause License, like the rest of the Tom
  workspace (kpass3). Webwork was GPL-3.0-or-later only because it used
  `tom_kdbx_store`, which used AuthPass's `kdbx`; the store is BSD-3 over
  `tom_kpasslib` (MIT) now.
