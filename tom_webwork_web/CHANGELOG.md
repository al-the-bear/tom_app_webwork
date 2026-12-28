# Changelog

## 0.1.0

- Office and PDF file sections in the browser (webwork 07_woneb16; OR-13 (c), FQ-4 (b)): `webworkWebKitModules` registers Forge's pdf.js editor and, in a build with `WEBWORK_ZETAOFFICE` (until the CDN use is agreed with allotropia, legal L-2), its ZetaOffice editor; `webworkWebKitStorageOf`; `WebworkWebApp.kitModules`; links in a PDF open in a new tab (`openUrlInTab`). `web/index.html` loads the webview's browser part. The texts of the adapters and their components are mounted. The browser test `integration_test/woneb16_file_sections_web_test.dart` (flutter drive in Chrome) and the wiring test `test/woneb16_web_kit_modules_test.dart`.
- The Contacts area (webwork 07_woneb10, D41 §7): the root mounts `tom_contacts_ui`'s texts; a `.vcf` import takes pasted text (the browser root has no file dialog), an export downloads.
- The sign-in is the Account area's, no longer the status line's (webwork 06_woneb10, D4 §2.1); the root mounts `tom_configuration_ui`'s texts and binds `persistNotificationSettings`.
- No AI tab and no AI command: the browser root has no AI transport (webwork 06_woneb9, WONEB9-W1).
- The session log (webwork 06_woneb8, D4 §2.11): `main` binds `WebworkSessionLog` (memory only) and adopts the device's `outputBounds`.
- Reminders and appointments ring through the browser's Notification API while a Webwork tab is open and the user allows it (webwork 06_woneb6, D4 §2.10): `WebworkWebApp.systemNotifier`, asked for from the Notifications section's button.
- Notifications (webwork 06_woneb5, D4 §2.10): the root hands the `notifications` group to the app state and keeps the notification history in IndexedDB beside the local copies; the right panel's Activity tab and its texts are mounted.
- The device state is kept (webwork 06_woneb4, D4 §2.7, §4.3): `device.webwork.yaml` in IndexedDB beside the settings container holds the area layout with every tab's place, the overlay cluster and the autosave interval; a second visit asks whether to continue where it left off (WONEB4-W1, in Chrome).
- Unsaved work is kept in IndexedDB (webwork 06_woneb3, D4 §4.3): the lifecycle's local copies in the store `webwork.localCopies` (`WebworkWebApp.localCopiesMedium` for tests); a copy the autosave wrote survives the tab and comes back unsaved (WONEB3-W1, in Chrome); the leave prompt no longer counts unsaved documents the browser keeps.
- The root builds the kit API the Documents area's editors are drawn with (`webworkKitApi`) and restores the area layout through `restoreWebworkWorkspace` (webwork 06_woneb13).

- The root ships the time-zone database the browser fetches at startup (`web/packages/timezone/data/latest.tzf`, the locked `timezone` version's, held equal by WEBTZDB1-1/-2); the web build checks the built page carries it, and the Chrome suite that startup sets the reader's zone (WEBTZDB1-B1/-B2) (webwork webtzdb1).
- The analyzer pin moves from 14.7.0 to 14.8.0 with `tom_webwork_views`, and the script-editor summary bundles (`assets/summaries/sdk_summary.sum`, `webwork-script/packages.sum`) are rebuilt with it on Flutter 3.47.9: the bundler refused an app on another analyzer, and WONEPRPD143-B1 found the committed bundles stale (webwork wwbundles1).
- Attachments open in a new tab and save as a download; a file dropped on a tab becomes a section (`tom_webwork_file_drop`); the `tom_webwork_ui` texts are mounted (webwork 05a_woneb14).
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
  `assets/resources/tom_webwork_web_en.json` and `_auth.json`, and installs the texts
  before the first widget (webwork 04e_woneb2).
- Licensed under the BSD 3-Clause License, like the rest of the Tom
  workspace (kpass3). Webwork was GPL-3.0-or-later only because it used
  `tom_kdbx_store`, which used AuthPass's `kdbx`; the store is BSD-3 over
  `tom_kpasslib` (MIT) now.
