# tom_webwork_web

The **Webwork browser application** — the `tom_webwork_ui` shell (D4) hosted
over the GitHub storage backend alone (D3 §5). Like `tom_webwork_app` this
package is a composition root and almost nothing else: it picks the concrete
implementations the shell's seams ask for, and everything it picks differs from
the desktop root's choices.

It is a **separate root rather than a flag** on `tom_webwork_app` because the
backend set is a composition-root decision and web's is a list of one.
Everything distinctive about the desktop root is the local filesystem —
`WebworkLocalFileActions` picks filesystem paths with a native picker,
`WebworkAppSettings.local` sits in the platform app-support directory — and
neither has a web meaning. The shell is shared; the root is not.

## What a browser build is

| | Desktop (`tom_webwork_app`) | Browser (this package) |
| --- | --- | --- |
| Storage backends | local filesystem + GitHub + git (server or folder) | **GitHub + git on a server** (not `github.com` through git: no CORS) |
| Document formats | `.webwork`, `.webwork.zip`, `.webwork.kdbx` | **`.webwork`, `.webwork.zip`** |
| Password sections (P7) | yes, in KDBX | **no** — they live in KDBX |
| Settings | `settings.webwork.kdbx` + platform keychain | **none persisted** |
| GitHub credential | settings container | session only, in memory |
| P8 document keys | persisted `keys` group | in-session only |
| Annotations (D11) | issues, YAML sidecar, KDBX sidecar | **GitHub Issues only** |
| AI (D13) | VS Code server / Node child | **absent** |
| Content views | text, todo, kanban, spreadsheet, calendar | **the same five** |

## Why there is no KDBX here

This is the one limitation that is not a platform convention but a measured
fact, and it is worth stating exactly because the obvious test gives the wrong
answer.

`package:kdbx` **links** under dart2js. `dart compile js` over a program that
imports `tom_webwork_core/tom_webwork_kdbx.dart` succeeds with no diagnostics —
so a probe that only compiles concludes, wrongly, that KDBX works in a browser.

Running it is where it fails. The first container it touches throws:

```
Unsupported operation: Uint64 accessor not supported by dart2js.
```

The KDBX4 header carries its KDF parameters in a variant dictionary whose
64-bit fields are written with `ByteData.setUint64` and read back with
`getUint64` (`kdbx/lib/src/utils/byte_utils.dart`). JavaScript has no 64-bit
integer for either to use, so the accessors are unimplemented on the web
platform. This was confirmed in **both directions** — creating and saving a new
container, and reading a container written on the VM — so it is not a
write-only limitation that a read-only browser build could work around.

The consequence reaches further than documents. D3 §1.3 keeps the settings in
`settings.webwork.kdbx`, so a browser build has no settings container either:
this root holds the session's GitHub token in memory, keeps P8 keys in the
in-session store, and persists nothing. §1.4's rule that a web build MUST NOT
write a key to browser storage in plaintext is honoured by there being no key
to write.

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
through a `TomSessionTokenKeeper` — listed, replaced and revoked for this
tab only — and the Keys section is absent, since this build opens no encrypted
document.

**Sign-in is a pasted token, held for the tab (D3 §5, woneqrc5).** The status
line carries **Sign in**, which raises the shell's token dialog — the same one
a `github:` open raises when no token is held — and afterwards the host and
account the session is signed into, with the note that it is kept for this
tab only and a reload signs it out; its popover offers *Replace the token…*
and *Sign out*. The root binds one `TomSignIn` over the session keeper as
both `WebworkAppState.signIn` and the token keeper, so the status line, the
storage prompt and the Settings area's Tokens section write to the one
in-memory source the GitHub backend reads — and the backend re-reads it on
every request, so a sign-out stops the next request rather than waiting for a
401. Nothing about the token reaches `localStorage`, `sessionStorage` or
IndexedDB; the browser suite's `test/browser/sign_in_test.dart` signs in on
Chrome, opens a document from the in-memory GitHub of
`package:tom_github_api/testing.dart` through the
root's `gitHubClient` factory, and checks every store the browser has. An
OAuth device flow needs a client id and a server, and is wave 3 (D15 §2).

**The journals are the only things a browser build persists, and they are
tested in a browser.** D3 §4's commit queue and the D11 §7.3 annotation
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

The D3 §1.2 `locations` group is **in-session** here for the same reason, and
that is the honest answer rather than a shortfall: a registry that claimed to
persist would be claiming something the platform cannot do. Opening a second
document from the same repository in one sitting is the case it serves — and
`github:<owner>/<repo>` is the least memorable address in wave 1, so it is the
case that matters most on this root.

The settings **panel** is nevertheless the same panel, and every write it makes
here is refused — which the sections report as "applied, but not saved". That
sentence has two halves, and the second is this root's to keep: the value is in
effect *now*. So the roaming `preferences` group's theme is read from
`WebworkAppState.preferences` rather than hardcoded, and a theme chosen on this
platform changes the screen for the session and is gone at reload. A hardcoded
`ThemeMode.system` — which is what stood here — would have made the panel's
claim a lie on this platform alone.

`package:kdbx` is **not linked** by this build. `WebworkKeyController` — the
shell's P8 surface, which every root builds — is typed on the `kdbx`-free
`TomKeyRegistry` port, and this root gives it `TomMemoryKeyRegistry`,
which holds what the key prompt collects and opens nothing. No KDBX codec is
registered, the actions refuse an encrypted locator in front of the dialog with
the reason, and the store refuses it behind. That this root's import closure
does not reach `package:kdbx` is asserted by
`tom_webwork_core/test/wonecodeprpd7_key_port_test.dart`.

See the D3 §5 amendment recorded in `wave1.spec_technical_design.webwork.md`.

## The files

- **`main.dart`** — assembles `WebworkAppState`: a `WebworkDocumentStore` built
  explicitly (the controller's default would register the KDBX codec), the D28
  sync scheduler, the D3 §4 commit journal over browser storage, and the D11
  annotation controller. `ai` is omitted, so the controller's default provider
  reports unavailable — truthful, since both D13 §2.3 transports are local
  processes a tab cannot start. The annotation controller is given a bounded
  in-memory `TomDiagnostics`, and unlike the desktop root that is where it
  **stays**: §7.1's device-local rolling file wants a filesystem, which a tab
  does not have, so this is the browser's answer rather than a placeholder. It
  is given **no** `convertContainer`, for the reason it registers no KDBX codec
  — and doubly so, since a browser folder is a repository path with no
  collaboration *file* to convert. The D11 §4.2 control is therefore absent
  here rather than present and failing.
- **`src/repository_actions.dart`** — `WebworkRepositoryActions`, the
  `WebworkShellActions` where every locator names a repository: a GitHub one
  (`github:owner/repo[@branch]/path`, through GitHub's API) or a git
  repository on a server (`git:<url>[#<branch>]::<path>`, D3 §2.5). Both are
  named through the shell's location picker and `WebworkLocationSteps` — the
  same dialogs the desktop roots use, validated by the backends' own locator
  parsers. `webworkBrowserGitProblem` refuses `github.com` in the git dialog,
  whose git endpoints send no CORS headers, naming the GitHub row that
  reaches the same repository, and a `file:` repository, which a page cannot
  open. Git clones are held in memory for the tab. A token the shell's
  storage step asks for is kept for the tab. Save as (D4 §4.4) uses the
  same location picker a new document does; its W14 dialog offers the two
  plaintext forms only, because this root registers no KDBX codec. An `.ics` import is a paste box,
  which is the browser's stand-in for a file picker; the export needs no
  stand-in at all, because a download **is** the browser's destination picker —
  the user chooses where it lands afterwards, in their own chrome.
- **`src/annotation_stores.dart`** — the D11 factory with one backend. The
  plaintext sidecar needs a `TomBundleMedium` over a folder, which off a filesystem
  there is nothing to make; it is **refused** with the reason rather than
  silently substituted, the rule D11 §5 sets. A folder in a git repository
  outside GitHub has no Issues either, so it has no annotations in a browser.
- **Printing and the clipboard** — the D5 §7/§8 host hooks are
  `tom_reusable_ui`'s browser halves (`package:tom_reusable_ui/web.dart`), and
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
(`tom_webwork_build/ci.sh :web`); `test/web_build_test.dart` runs the same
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
import 'package:flutter/material.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_core_storage/github.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_core_storage/web.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_views/tom_webwork_views.dart';
import 'package:tom_webwork_web/src/repository_actions.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final tokens = TomInMemoryTokenSource(); // session only — no container
  final keys = WebworkKeyController(
    provider: TomMemoryKeyRegistry(), // holds keys, opens nothing
    store: TomInMemoryKeyStore(), // in-session, permanently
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
        backends: [TomGitHubStorage(tokens: tokens)], // the only backend
        codecs: const [WebworkBundleDocumentCodec()], // no KDBX codec
      ),
    ),
    sync: WebworkSyncController(
      scheduler: TomSyncScheduler(),
      journal: TomMediumCommitJournal(
        medium: tomOpenBrowserMedium('webwork.journal'), // IndexedDB
      ),
      persistSettings: (_) async => false, // nothing to persist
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

License: GPL-3.0-or-later (all `tom_webwork_*` packages adopt the
`kdbx` / `appflowy_editor` license as the product license).

Quest context: `_ai/quests/webwork/` (D3 §1.3, §1.4, §5 and its
wonecodeprpc6 amendment; D4; D11 §5, §6; constraint 2).

Status: 0.1.0 — green under `flutter test` and `flutter build web --release`,
with no network, credential or device needed.
