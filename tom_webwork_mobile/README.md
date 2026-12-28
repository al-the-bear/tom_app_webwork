# tom_webwork_mobile

The **Webwork application for phones and tablets** — iPhone, iPad and Android
— the `tom_webwork_ui` shell (D4) as a composition root over the storage a
phone reaches (D3 §5). Like the desktop and browser roots this package picks
the concrete implementations the shell's seams ask for and almost nothing
else. The shell lays out a phone below 600 lp (D4 §3.9: full-screen editors,
the reduced status line, the overlay cluster) and the tablet shell above it,
so the same app is the phone layout on an iPhone and the tablet layout on an
iPad.

## What a phone or tablet build is

| | Desktop (`tom_webwork_app`) | Phone and tablet (this package) |
| --- | --- | --- |
| Storage backends | local filesystem + GitHub + git (server or folder) | **the app's documents folder + GitHub + git** |
| Local documents | anywhere, through the platform's file dialogs | **in the app's documents folder** (on iOS shown in the Files app), chosen in the app |
| Document formats | `.webwork`, `.webwork.zip`, `.webwork.kdbx` | the same three |
| Settings | `settings.webwork.kdbx` + the platform keychain | the same, the key in the **iOS Keychain / Android Keystore** (`flutter_secure_storage`) |
| Device state | the app-support directory | the app-support directory: the device file, the journal, the local copies of unsaved documents, the pane layout — never the documents folder |
| Cache (D3 §3) | 1 GiB by default | **256 MiB** by default |
| AI (D13) | VS Code server / Node child | **absent** (no agent process on a phone) |
| Workspace browser (D36) | yes | **absent** |
| Script editor (D33) | analyzer-backed | **D33 §3.7's plain editor** (the analyzer is not shipped) |
| Office and PDF file sections | PDFium, pdf.js, LibreOfficeKit | **none yet**: *Save as* puts the file in the documents folder |
| Clipboard | the runners' native halves (rich copy, concealed secrets) | **Flutter's clipboard**: plain text; a copied secret is cleared when the clipboard still holds it |
| Print | the platform's print pipeline | **none**: print offers the `.html` file |
| Webview | the D39 review page, later | **none** in this build |
| Notifications (D4 §2.10) | the platform's | the platform's (asked for on first use) |

What the desktop root and this one share is in `tom_webwork_desktop`: the
settings container and its keystore binding, the storage tiers and the
cache, the collaboration stores, and the file actions (`WebworkFileActions`),
which here run over `WebworkSandboxFiles`.

## The documents folder

`WebworkSandboxFiles` is this root's way of reaching files. Opening, creating
and *Save as* run the shell's location picker; for a local document it shows
`WebworkSandboxBrowser`, a list of the app's documents folder — folders first,
then the documents, a `.webwork` folder bundle as one document — with *New
folder* and, when saving, a file-name field. Nothing above the documents
folder is reached. A file from elsewhere (a key file, a `.ics` or `.vcf` to
import) comes through the platform's document picker and is read; an export
or *Save as* of an attachment is written into the documents folder. Opening a
file in another app is not offered yet.

On iOS the documents folder is the app's `Documents` (`UIFileSharingEnabled`,
`LSSupportsOpeningDocumentsInPlace`): the Files app shows it under *On My
iPhone › Webwork*, so documents can be copied in and out there. On Android
it is the app's own storage.

## Building

- **iOS** (iPhone and iPad, iOS 16 and later): signed for development with
  the Apple development team `76GL2352WM`; `flutter run -d <simulator or
  device>`.
- **Android** (phones and tablets, Android 8.0, API 26, and later): a release
  build is signed with the key in `~/.tom/android/tom_webwork_mobile.jks`,
  named by `~/.tom/android/tom_webwork_mobile.properties` (`storeFile`,
  `storePassword`, `keyAlias`, `keyPassword`) or by the file the environment
  variable `TOM_WEBWORK_ANDROID_SIGNING` names; never in the repository.
  Without it a release build is signed with the debug key.
- The manual CI builds both: `tom_webwork_build`'s `:mobile` stage.

The device tests run on a simulator, an emulator or a device:

```bash
flutter test integration_test/mobile_documents_test.dart -d <device>
```

They mint the settings key into the platform keystore and open it again, and
open, edit and save a bundle and a KDBX document in the documents folder; with
`--dart-define=GITHUB_TEST_TOKEN=... --dart-define=TOM_LIVE=1` also on GitHub.

## Entry point

`package:tom_webwork_mobile/main.dart` — the application (`WebworkMobileApp`
and `main`). It pulls in the shell, `tom_webwork_desktop`'s host capabilities,
the content views and the D4rt script host.

## Example

```dart
import 'package:material_ui/material_ui.dart';
import 'package:tom_core_agentic/agent_tools.dart';
import 'package:tom_webwork_mobile/main.dart';

/// The application over the two folders a phone gives it: its own data
/// folder (settings, journal, cache) and the user's documents folder.
Widget webworkOnAPhone({
  required String dataDirectory,
  required String documentsDirectory,
}) => WebworkMobileApp(
  dataDirectory: dataDirectory,
  documentsDirectory: documentsDirectory,
  auditLog: AgentMemoryAuditLog(),
);
```

The compiled form is `example/readme_example.dart`.

License: BSD-3-Clause (see `LICENSE`).

Status: 0.1.0+1 — builds and runs on the iPhone and iPad simulators and the
Android emulator; GitHub and real devices are checked by hand.
