# Changelog

## 0.1.0

- Office and PDF files (webwork 07_woneb11; WF-1, WF-2): `main` adds Forge's LibreOfficeKit, PDFium and pdf.js modules to the root's kit (`webworkDesktopKitModules`, under their package names; a widget test builds the app without them), with the storage hook `webworkKitStorageOf` (the mount holding a file); a document's office or PDF file section opens there and saves back into its section. The kit keeps its settings of this device (the LibreOffice path) in a `ForgeFileStateStore` under the data folder. The adapters' and their components' texts are mounted. `test/woneb11_vendored_components_test.dart` checks every vendored component of the linked Tom packages and the binaries layer against `THIRD_PARTY.md`, after Forge's `qim_none1_vendored_components_test.dart`.
- The Contacts area (webwork 07_woneb10, D41 §7): the root mounts `tom_contacts_ui`'s texts, and its file actions read a `.vcf` the user picks (`WebworkFilePickActions.pickFile`, the native open panel).
- The typed settings groups (webwork 06_woneb17, D4 §5): the Configuration goldens show Sync, AI, Scripting, Agents, Cache, Layout, AI trail and Log as typed tiles with their state lines.
- The settings are the Configuration and Account areas (webwork 06_woneb10, D4 §2.1): the root mounts `tom_configuration_ui`'s texts, binds `persistNotificationSettings`; the shell goldens show the two areas' tiles.
- Today's AI runs from the bottom panel's AI tab (webwork 06_woneb9, D4 §2.11); the trail goldens and the trail flow show it there, resized by the bottom panel's separator.
- The session log (webwork 06_woneb8, D4 §2.11): `main` binds `WebworkSessionLog` over the rolling file, so the bottom panel's Output shows the session's events beside the file.
- Reminders and appointments ring as the operating system's notifications (webwork 06_woneb6, D4 §2.10): `main` binds `WebworkLocalSystemNotifier` (`WebworkApp.systemNotifier`).
- Notifications (webwork 06_woneb5, D4 §2.10): the root hands the user settings' `notifications` group to the app state and keeps the notification history on the device medium (`notifications.webwork.json`); the right panel's Activity tab and its texts are mounted.
- Unsaved work is kept on the device (webwork 06_woneb3, D4 §4.3): the lifecycle's local copies in `<dataDirectory>/local-copies/`, the autosave interval from the device file.
- The root builds the kit API the Documents area's editors are drawn with (`webworkKitApi`; webwork 06_woneb13), the tabs being kit editors in the area layout's panes.

- WONEPRPC108-E5: a refused DOM call shows in the script result panel in the root's words (webwork scriptmarkers1).
- The analyzer pin moves from 14.7.0 to 14.8.0 with `tom_webwork_views`, and the script-editor summary bundles (`assets/summaries/sdk_summary.sum`, `webwork-script/packages.sum`) are rebuilt with it on Flutter 3.47.9: the bundler refused an app on another analyzer, and WONEPRPD143-B1 found the committed bundles stale (webwork wwbundles1).
- Takes `tom_todo_model ^8.0.0`, so the Webwork applications resolve on todo model 8 again (webwork todomodel8). No code named the retired `TomTodoScope.project`.
- Attachments open through the platform's handler and save through the native save panel; a file dropped on a tab becomes a section (`tom_webwork_file_drop`); the `tom_webwork_ui` texts are mounted (webwork 05a_woneb14).
- `tom_annotations_ui` mounted (`tom-resources:`): the annotation panel,
  the migration panel and the indicator read their texts there; the
  controller is built with `scopeFor: webworkAnnotationScopeFor`
  (webwork 04e_woneb10).
- `tom_forge_quest_view` mounted (`tom-resources:`): the quest view of the Workspace tab is Forge's `ForgeQuestView`, from its own package, so the desktop root reaches no panel-shell package (webwork 04e_woneb9, tom_forge forgemods8).
- The annotation store factory builds `tom_annotations`' stores under
  Webwork's names (webwork 04e_woneb8).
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
  `assets/resources/tom_webwork_app_en.json` and `_auth.json`, and installs the texts
  before the first widget (webwork 04e_woneb2).
- Licensed under the BSD 3-Clause License, like the rest of the Tom
  workspace (kpass3). Webwork was GPL-3.0-or-later only because it used
  `tom_kdbx_store`, which used AuthPass's `kdbx`; the store is BSD-3 over
  `tom_kpasslib` (MIT) now.
