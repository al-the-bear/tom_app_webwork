# tom_webwork_web

The **Webwork browser application** — the `tom_webwork_ui` shell (D4) hosted
over the GitHub and git-server storage backends (D3 §5). Like `tom_webwork_app` this
package is a composition root and almost nothing else: it picks the concrete
implementations the shell's seams ask for, and everything it picks differs from
the desktop root's choices.

It is a **separate root rather than a flag** on `tom_webwork_app` because the
backend set is a composition-root decision and web's has no local tier.
Everything distinctive about the desktop root is the local filesystem and the
platform keychain — `WebworkFileActions` picks filesystem paths with a
native picker, `WebworkAppSettings.local` sits in the platform app-support
directory under a key minted into the keychain — and neither has a web
meaning. The shell is shared; the root is not.

## What a browser build is

| | Desktop (`tom_webwork_app`) | Browser (this package) |
| --- | --- | --- |
| Storage backends | local filesystem + GitHub + git (server or folder) | **GitHub + git on a server** (not `github.com` through git: no CORS) |
| Document formats | `.webwork`, `.webwork.zip`, `.webwork.kdbx` | the same three |
| Password sections (P7) | yes, in KDBX | yes, in KDBX (read-only in wave 1, as on the desktop) |
| Settings | `settings.webwork.kdbx` + platform keychain | **`settings.webwork.kdbx` in IndexedDB + a passphrase per session** |
| Unsaved work (D4 §4.3) | local copies in `<data>/local-copies/` | **local copies in IndexedDB (`webwork.localCopies`)**; the leave prompt only for undelivered work |
| Device state (D4 §2.7) | `device.webwork.yaml` in the data directory | **`device.webwork.yaml` in IndexedDB beside the settings container**: the area layout with every tab's place, the overlay cluster, the autosave interval |
| GitHub credential | settings container | the tab; the settings container once unlocked |
| P8 document keys | persisted `keys` group | the tab; the `keys` group once unlocked |
| Annotations (D11) | issues, YAML sidecar, KDBX sidecar | **issues, KDBX sidecar** |
| AI (D13) | VS Code server / Node child | **absent** |
| Content views | text, todo, kanban, spreadsheet, calendar | **the same five** |
| Office and PDF file sections (D1 §7.13) | PDFium (default) and pdf.js; LibreOfficeKit | **pdf.js; ZetaOffice in an iframe, only in a build with `WEBWORK_ZETAOFFICE` until allotropia agreed to the CDN use (legal L-2); otherwise *Save as*, the download** |

## KDBX in the browser

This root registers the KDBX codec: `.webwork.kdbx` documents open,
are edited and saved here, their password sections read (D10 is read-only in
wave 1 on every root), and a folder's annotations may live in its encrypted
collaboration sidecar. The KDBX library Webwork once sat on (`kdbx`,
AuthPass's) threw under dart2js on the KDBX4 header's 64-bit fields;
`tom_kdbx_store`'s own KDBX types over `tom_kpasslib` run in a browser, and
`test/browser/kpass2_kdbx_test.dart` creates, opens, edits and saves a
`.webwork.kdbx` over real IndexedDB in Chrome, reads its password back and
refuses a wrong key.

**The settings container is in IndexedDB, under a passphrase (D3 §1.3,
§1.4).** `settings.webwork.kdbx` sits in the `webwork.settings` database,
reached through `tom_core_storage`'s `TomMediumFileStorage` — single-file
containers on a keyed medium, with a compare-and-swap on the content's hash, so
a second tab that wrote first is detected rather than overwritten. A browser
has no platform secret store to mint the container's key into, so the key is a
**passphrase typed once per session**, held in memory and never written
anywhere. Until it is typed the session runs on the defaults, a token or key
entered is kept for the tab only, and the Settings area leads with "Settings
are locked for this session" and an **Unlock…** button; a returning visit is
told once, at start, that its settings are locked. The first unlock chooses
the passphrase (typed twice) and writes the container at once, so the next
visit asks for it. A wrong passphrase is refused and changes nothing. A
forgotten one has one way out, **Forgotten it? Start fresh…** in the same
dialog: confirmed, it replaces the container with an empty one under a new
passphrase, keeping the old file beside it (`settings.webwork.kdbx.locked-…`)
unless the box is unticked. Once unlocked, every group is read from the
container and written back to it — the theme, identity, sync, collaboration,
locations, the `tokens` group and the `keys` group — and what the tab held
until then (a token, a remembered key, a registered place) is carried in. The
binding is the desktop roots' `WebworkAppSettings`, reached through
`tom_webwork_desktop`'s `portable.dart`, which exports nothing that needs
`dart:io`.

**The D3 §3 cache is held in memory, for the session.** D3 §3.2 wants a web
cache sealed under a key in the platform secret store, and a browser has none;
a key kept in the same browser storage as the cache seals nothing. So this root
gives the GitHub backend a `TomStorageCache` over a `TomMemoryBundleMedium`
with a 64 MiB quota: a section read once in a session is not fetched again in
it, nothing that was read is written to browser storage, and a document cannot
be opened offline after a reload. The Settings panel has no cache section here.

**Settings (D4 §5).** A tab has no device settings file, so the "This device"
tab says at its top that nothing on it is kept, and offers no device theme; the
layout reset still resets the live arrangement, and "Kept for each location"
forgets what this tab holds for a repository. On "My settings", tokens come
through the root's token source — listed, replaced and revoked for this tab
until the settings are unlocked, and kept in the `tokens` group after — and the
Keys section holds the default document and collaboration keys and the
per-file ones, kept in the `keys` group once unlocked.

**Sign-in is a pasted token (D3 §5).** The status line carries
**Sign in**, which raises the shell's token dialog — the same one a `github:`
open raises when no token is held — and afterwards the host and account the
session is signed into; while the settings are locked it adds that the token is
kept for this tab only and a reload signs it out. Its popover offers *Replace
the token…* and *Sign out*. The root binds one `TomSignIn` over its token
source as both `WebworkAppState.signIn` and the token keeper, so the status
line, the storage prompt and the Settings area's Tokens section write to the
one source the GitHub backend reads — and the backend re-reads it on every
request, so a sign-out stops the next request rather than waiting for a 401.
A token reaches browser storage only inside the encrypted settings container,
never in `localStorage`, `sessionStorage` or a plaintext IndexedDB record; the
browser suite's `test/browser/sign_in_test.dart` signs in on
Chrome, opens a document from the in-memory GitHub of
`package:tom_github_api/testing.dart` through the
root's `gitHubClient` factory, and checks every store the browser has. An
OAuth device flow needs a client id and a server, and is wave 3 (D15 §2).

**The journals and the settings container are what a browser build persists,
and they are tested in a browser.** D3 §4's commit queue and the D11 §7.3 annotation
queues ride `TomIndexedDbBundleMedium`, and so does the D35 §6 agent audit
trail, in a database of its own (`webwork/webwork.audit`) that `main()` opens
before the first frame. IndexedDB rather than `localStorage`: the latter held
only strings (so the bytes were base64-encoded) within a few megabytes per
origin, and one queued asset could fill it — losing the commit the journal
exists to keep. Each write is one `put` in its own `durability: 'strict'`
transaction, completed on the transaction's `complete`, so a record is never
torn. IndexedDB's quota is a share of the disk, which removes the ceiling for
practical purposes and not in principle: a write it still refuses surfaces as a
`TomBrowserStorageException` (`QuotaExceededError` reads "the browser's storage
for this site is full"), and the sync engine keeps the work in the open
document and says it is not queued, rather than dropping it. Each namespace is
one IndexedDB database of the same name; nothing stored under `localStorage`
or under the earlier `webwork/<namespace>` database names is carried over.

The medium is `tom_core_storage`'s (`web.dart`, `tomOpenBrowserMedium`), and
its own suite runs its byte and reload tests on real Chrome against real
IndexedDB. What stays here is what is this root's: `test/browser/` runs the
sync engine's handling of a refused write, and the download and sign-in
halves, on Chrome, and `test/browser_suite_test.dart` drives it from the
ordinary `flutter test`, because a browser test nobody runs is the same defect
as no browser test. The discriminator is real: run those files on the VM and the
queued commit does not survive its reload, because the stub mints a fresh empty
medium per call.

`test/browser/medium_bytes_test.dart` hands the medium **bytes**. The journal
gives it YAML text, which is UTF-8 by the time it arrives, so the journal's
cases cannot see an encoding fault. This one writes every byte value, a
64 KiB block that is not UTF-8, and 8 MiB — more than `localStorage` could
ever hold — and reads them back through a second medium. It also holds the
namespace: a database whose name only starts like this one's is another
database. `full_store_test.dart` shows a refused write reaching the sync
engine as "not queued", in the browser's own words.

The D3 §1.2 `locations` group is held for the tab until the settings are
unlocked and kept in the container after; what the tab registered before is
carried in at unlock. `github:<owner>/<repo>` is the least memorable address in
wave 1, so it is the group that matters most on this root.

While the settings are locked every write the panel makes is refused — which
the sections report as "applied, but not saved". That sentence has two halves,
and the second is this root's to keep: the value is in effect *now*. So the
roaming `preferences` group's theme is read from `WebworkAppState.preferences`
rather than hardcoded, and a theme chosen before unlocking changes the screen
for the session.

## The files

- **`main.dart`** — assembles `WebworkAppState`: a `WebworkDocumentStore` over
  the two remote backends with the bundle and KDBX codecs, two
  `TomKdbxKeyProvider`s (documents and collaboration sidecars) under the key
  controller, the settings container in IndexedDB with its passphrase unlock,
  the D28 sync scheduler, the D3 §4 commit journal over browser storage, and
  the D11 annotation controller with the desktop roots' collaboration sync-unit
  factory. `ai` is omitted, so the controller's default provider
  reports unavailable — truthful, since both D13 §2.3 transports are local
  processes a tab cannot start. The annotation controller is given a bounded
  in-memory `TomDiagnostics`, and unlike the desktop root that is where it
  **stays**: D3 §7.1's device-local rolling file wants a filesystem, which a tab
  does not have, so this is the browser's answer rather than a placeholder. It
  is given **no** `convertContainer`: the D11 §4.2 conversion moves a folder
  between its plaintext and its encrypted form, and a browser folder can hold
  only the encrypted one. The control is therefore absent here rather than
  present and failing.
- **`src/repository_actions.dart`** — `WebworkRepositoryActions`, the
  `WebworkShellActions` where every locator names a repository: a GitHub one
  (`github:owner/repo[@branch]/path`, through GitHub's API) or a git
  repository on a server (`git:<url>[#<branch>]::<path>`, D3 §2.5). Both are
  named through the location picker and `TomLocationSteps` (`tom_storage_ui`) — the
  same dialogs the desktop roots use, validated by the backends' own locator
  parsers. `webworkBrowserGitProblem` refuses `github.com` in the git dialog,
  whose git endpoints send no CORS headers, naming the GitHub row that
  reaches the same repository, and a `file:` repository, which a page cannot
  open. Git clones are held in memory for the tab. A token the shell's
  storage step asks for is kept for the tab. Save as (D4 §4.4) uses the
  same location picker a new document does; its W14 dialog offers the formats
  the store writes, `.webwork.kdbx` included. An `.ics` import is a paste box,
  which is the browser's stand-in for a file picker; the export needs no
  stand-in at all, because a download **is** the browser's destination picker —
  the user chooses where it lands afterwards, in their own chrome.
- **`src/annotation_stores.dart`** — the D11 factory with two backends: GitHub
  Issues, and the encrypted sidecar `collaboration.webwork.kdbx` in the
  folder's repository, through the backend that reaches the folder. The
  plaintext sidecar needs a `TomBundleMedium` over a folder, which off a
  filesystem there is nothing to make; it is **refused** with the reason rather
  than silently substituted, the rule D11 §5 sets, and a folder that states no
  form gets the encrypted one.
- **Printing and the clipboard** — the D5 §7/§8 host hooks are
  `tom_host_ui`'s browser halves (`package:tom_host_ui/web.dart`), and
  both are *better* in a browser than on the desktop. `tomPrintHtmlInBrowser`
  renders the self-contained HTML in a **hidden iframe** and calls `print()` on
  it — an iframe rather than a new tab, because the print dialog opens after an
  `await` (the user picked a scope first) and `window.open` outside a user
  gesture is what popup blockers exist to stop. `tomPlaceOnBrowserClipboard`
  writes one `ClipboardItem` carrying `text/html` and `text/plain` together,
  so §7's "both flavors always" is the only thing the API can express.
- **`src/download*.dart`** — the D9 §6.2 export's host hook: an anchor with a
  `download` attribute over a blob URL. Conditionally imported for the reason
  below, and off-web it returns null — "this process could not offer the file",
  which is the same value a refused download returns, so the shell has one case
  to handle rather than two. It is **executed**, not only
  compiled: `test/browser/download_test.dart` runs on Chrome with the
  anchor's `click` replaced by one that reads the URL at that instant, so it
  shows the URL was alive when the click needed it, that it yielded the
  exported text under the stated type, and that it is revoked afterwards. What
  a page cannot see is a file arriving on disk, and whether an engine starts a
  download from a detached anchor; neither is claimed.
- **The journal's medium** — `tom_core_storage`'s `tomOpenBrowserMedium`,
  over IndexedDB (see above for why, and for what a refused write does), one
  database per namespace (`webwork.journal`, `webwork.audit`). Its conditional
  import is what lets this package be tested at all, since a library importing
  `package:web` does not compile on the VM.
- **The content editors** are not a file here: both roots call
  `registerWebworkContentViews` from `tom_webwork_views`, so this build
  registers exactly what the desktop one does. An editor that stops building
  for the browser fails this root's `flutter build web`, which is the finding
  the root exists to produce.

## The script editor

The browser root links D33 §3's analyzer-backed script editor too. No script
*runs* in a browser — this root links no host — but a script is still written
here, and analysis runs in memory, which is the only way a browser can. It has
its own summary scope (`buildkit.yaml`, `assets/summaries/`, the generated
helper — asset keys are package-relative), byte-identical to the desktop
root's and held to a fresh build by the same test. The package's suite runs
`flutter build web --release` with the editor linked, which is the web build
D33 §3.6 requires.

## The time-zone database

Before its first widget the root sets the reader's time zone
(Tom Core's `tomSetReaderTimeZone`), and its `tomSetupTimezones` fetches the
IANA database in a browser: `packages/timezone/data/latest.tzf`, relative to
the page (`timezone`'s `tzDataDefaultFilename`). `timezone` is a pure-Dart
package and declares no Flutter assets, so the root ships the file in
`web/packages/timezone/data/`, which `flutter build web` copies to the page's
root; without it startup fails before the first frame.

It stays current through `test/webtzdb1_timezone_database_test.dart`: the
shipped file must equal, byte for byte, the one of the `timezone` version the
lock resolves, under the file name that version fetches. After a `timezone`
upgrade the test fails and names the `cp` command that copies it again.
`test/web_build_test.dart` checks the built page carries it, and
`test/browser/webtzdb1_reader_zone_test.dart` that startup sets the zone in
Chrome and a time formats in it.

## Office and PDF file sections

A document's PDF or office file (a file section) opens in Forge's own
editors, registered with the kit by `webworkWebKitModules`
(`lib/src/kit_modules.dart`), each constructed under its package's name, with
the storage hook `webworkWebKitStorageOf` (the file section's own file system,
never a local path):

- **PDFs** in Forge's pdf.js editor (`tom_forge_pdf_pdfjs`): pdf.js from the
  application's own assets, the document a blob URL of its bytes, the
  `components` mode (the generic viewer's pages cannot be served from static
  assets). A save writes the section — one undo step — and the document's
  Save takes it to its tier.
- **Office files** in Forge's ZetaOffice editor
  (`tom_forge_office_zetaoffice`): ZetaOffice in an iframe of the page,
  loaded by the browser from allotropia's CDN after the user agrees, with
  the file's download as the fallback when it fails in use; the saved file
  comes back by message and is written like an edit. It needs the page to be
  cross-origin isolated: the web server sends
  `Cross-Origin-Opener-Policy: same-origin` and
  `Cross-Origin-Embedder-Policy: require-corp` (or `credentialless`) with
  every response (`flutter run --cross-origin-isolation`). The CDN's use by
  a third-party application is to be agreed with allotropia first (legal
  L-2, tom_forge `zetacdn1_allo-agree-cdn-use-with-allotropia`): until then
  a build offers ZetaOffice only with `--dart-define=WEBWORK_ZETAOFFICE=true`,
  and a release keeps *Save as*, the download.

`web/index.html` loads the webview's browser part, in whose iframes both run.
A link in a PDF opens in a new tab.

The browser test runs both in Chrome
(`integration_test/woneb16_file_sections_web_test.dart`: a PDF file section
opens, takes a highlight and is saved into its section; an office file
section opens in ZetaOffice and is saved, or offers the download where
ZetaOffice fails). It needs a chromedriver of the installed Chrome's version
listening on port 4444 (`npx @puppeteer/browsers install
chromedriver@<version>` into the root's `ztmp/`, started by hand) and the
network for ZetaOffice:

```bash
flutter drive --driver=test_driver/integration_test.dart \
  --target=integration_test/woneb16_file_sections_web_test.dart \
  -d web-server --browser-name=chrome --headless \
  --web-header=Cross-Origin-Opener-Policy=same-origin \
  --web-header=Cross-Origin-Embedder-Policy=credentialless
```

## Building

```bash
flutter pub get
flutter test          # the composition root's own claims
flutter build web --release
```

`flutter build web` is the finding-detector this root exists to be: the shell
pulls in `appflowy_editor`, `pluto_grid` and `table_calendar`, and a content
view that stops linking for the browser shows up here rather than in a release
nobody can cut. It is the `:web` stage of the manually driven CI
(`buildkit -p WWBUILD :tool ci -- :web`); `test/web_build_test.dart` runs the same
build when `flutter test` is run here on its own.

## Entry point

`package:tom_webwork_web/main.dart` — an application, not a library: nothing
here is meant to be imported by another package. Reusable behaviour belongs one
level down, in `tom_webwork_ui` or `tom_webwork_core`.

## Example

The worked example *is* the composition root, so what follows is the smallest
one that stands the shell up in a browser — the decisions this package exists
to make. Compare it with `tom_webwork_app`'s: the shell, the content views and
the sync loop are the same objects; every line below differs.

```dart
import 'package:material_ui/material_ui.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_core_storage/github.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_core_storage/web.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_views/tom_webwork_views.dart';
import 'package:tom_webwork_web/src/repository_actions.dart';
import 'package:tom_webwork_scripts/tom_webwork_scripts.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final tokens = TomInMemoryTokenSource(); // the tab, until settings unlock
  final documentKeys = TomKdbxKeyProvider(); // opens .webwork.kdbx
  final keys = WebworkKeyController(
    provider: documentKeys,
    collaborationProvider: TomKdbxKeyProvider(),
    store: TomInMemoryKeyStore(), // the `keys` group replaces it at unlock
  );

  final app = WebworkAppState(
    // D35 §6: the agent audit trail, in its own IndexedDB namespace.
    audit: await webworkOpenAuditLog(tomOpenBrowserMedium('webwork.audit')),
    workspace: WebworkWorkspaceController(),
    keys: keys,
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: const [],
      store: WebworkDocumentStore(
        backends: [TomGitHubStorage(tokens: tokens)], // remote tiers only
        codecs: [
          const WebworkBundleDocumentCodec(),
          WebworkKdbxDocumentCodec(keys: documentKeys), // runs in a browser
        ],
      ),
    ),
    sync: WebworkSyncController(
      scheduler: TomSyncScheduler(),
      journal: TomMediumCommitJournal(
        medium: tomOpenBrowserMedium('webwork.journal'), // IndexedDB
      ),
      persistSettings: (_) async => false, // until the passphrase is typed
    ),
    // `ai` omitted: both D13 transports are local processes a tab cannot start.
  );
  app.actions = WebworkRepositoryActions(app);
  registerWebworkContentViews(app);

  runApp(MaterialApp(
    home: WebworkAppScope(
      state: app,
      child: const Scaffold(body: SafeArea(child: WebworkShell())),
    ),
  ));
}
```

The compiled form of this section is
[`example/readme_example.dart`](example/readme_example.dart): every fence above
appears there verbatim, so a snippet that drifts from the API fails a test
rather than a reader.

License: BSD-3-Clause (see `LICENSE`).

Status: 0.1.0 — green under `flutter test` and `flutter build web --release`,
with no network, credential or device needed.
