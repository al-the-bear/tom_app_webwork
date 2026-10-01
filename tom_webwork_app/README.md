# tom_webwork_app

The **standalone Webwork application** — the `tom_webwork_ui` shell (D4) hosted
over the local-filesystem storage backend (D3 §2). This package is a
composition root and almost nothing else: five files that pick the concrete
implementations the shell's seams ask for.

- **`main.dart`** — assembles `WebworkAppState` from a
  `WebworkWorkspaceController`, a `WebworkLifecycleController`, a
  `WebworkKeyController`, a `WebworkSyncController` driven by a
  `WebworkSyncScheduler`, and a `WebworkAnnotationController` (D11). It
  registers **both** wave-1 storage
  backends — the local filesystem and GitHub (D3 §2.3) — because which backends
  exist is a composition-root decision, not a shell one. GitHub is registered
  even when no token is configured yet: the backend authenticates lazily and
  raises `WebworkTokenRequiredException`, which is the accurate answer, whereas
  leaving it out would make a `github:` locator look like an unrecognised
  address. **Both tiers are reachable from the same two commands**:
  `WebworkLocalFileActions` opens and creates through the shell's location
  picker, which lists registered places of either tier as one list and then
  offers "A folder on this computer…" (the platform's file dialogs, behind
  `WebworkNativeFilePickers` so a test can stand in for them) and "A GitHub
  repository…" (the shell's locator dialog). The picker is shown even with
  nothing registered, because here it also asks which tier. A missing or
  refused token is asked for by the shell's storage step; `WebworkAppTokenSource`
  keeps the answer for the session ahead of the container — a token just
  typed is the one meant, and it must work when the container is locked — and
  records it in the D3 §1.2 `tokens` group.
- **The D32 script host** — `WebworkD4rtScriptHost`, built by name here for
  the reason the AI provider is: `tom_webwork_ui` consumes `WebworkScriptHost`
  from core and may name neither this implementation nor the interpreter behind
  it (S26, arc §5 rule 4). This root **owns its teardown**: the host holds a
  resident worker isolate, so a root that built one and never released it would
  leak it for the life of the process, silently — an isolate leak is invisible
  to a test framework, which is why the host carries `isDisposed` and why the
  host is an injectable parameter of `WebworkApp` alongside the AI transports
  and the secret store. A build that passed no host would show every D33 §5.1
  affordance as **absent** rather than disabled (D32 §1.2, seam S25).
- **The D3 §7.1 diagnostics log** — a `WebworkFileDiagnostics` under
  `<dataDirectory>/logs/webwork.log`, bound at **one field** and handed to every
  producer. That single binding is the whole reason each of them takes the port
  rather than reaching for a logger. §7.1 puts the *location* in device
  settings, which are read after the first frame, so the root starts at its own
  default and then reconciles in both directions: a device file that states a
  path wins (that is the only way a user has to move the log), and one that
  states none is told where the log is (so the file names the location rather
  than it being folklore about where this build happens to put things). The
  shell gets `WebworkDesktopDiagnosticsLog`, which reads the path and any
  failure off the sink live and reveals the file in the platform's file
  manager. The **level** is read from the same device file at the same moment,
  in one direction only: a device that states none gets `info` and nothing is
  written for it. Setting it from the Diagnostics section applies it to the
  sink and records it beside the path (`info` is recorded as nothing), so it
  survives a restart.
- **`webworkAnnotationStores`** — the D11 store factory, and the one function
  that has to know all three backends. It lives here for the reason seam S26
  exists: the backends take three unrelated transports (a `BundleMedium`; a
  `WebworkStorage` plus a `WebworkKeyProvider`; a `GitHubApiClient`), and two of
  them sit behind non-default `tom_webwork_core` entry points — a shell that
  built them would drag `kdbx` and an HTTP stack into every build, including the
  web one that cannot link either. It never *chooses* a backend
  (`resolveAnnotationBackend` already did, inside the controller, from the
  settings), and it reads no settings of its own: the §4.2 form the settings
  ask for is handed to it with the backend. It builds what was chosen and
  **refuses** when it cannot, raising
  `WebworkAnnotationBackendUnavailable` rather than falling back to a sidecar —
  which would write a user's review comments to a file beside the document while
  they believed they were filing issues. This is also why this package is the
  one Webwork package outside `tom_webwork_core` that names `tom_github_api`
  directly: the §6 issue store *owns* its client (it closes it on dispose), so
  it cannot share the storage backend's.
- **`WebworkLocalFileActions`** — the shell's `WebworkShellActions` over the
  local filesystem (D3 §2). A locator is a path whose extension picks the
  format: `…/doc.webwork/` (bundle directory), `…/doc.webwork.zip`,
  `…/doc.webwork.kdbx`. It performs no IO itself — it picks locators, runs the
  dialogs, and hands the work to the lifecycle controller, so a save is one
  compare-and-swap commit here exactly as on any other backend — which is why
  registering the direct GitHub backend (D3 §2.3) changed `main.dart`'s backend
  list and not a line of this class. Its two D9 §6.2 contributions are a file
  picker and a save panel: the `.ics` review, the export's scope choice and the
  encode are all the shell's.
- **`registerWebworkContentViews`** — wires the production content editors into
  the shell's `WebworkContentViewRegistry`. It comes from
  **`tom_webwork_views`**, the one registration this root and the browser root
  both call, not from `tom_webwork_ui` — which is why the shell stays on
  `tom_webwork_core` alone and never hard-depends on `appflowy_editor` /
  `pluto_grid` / `table_calendar`. Registered: `text` → `WebworkDocumentEditor` at depth 0 and
  `WebworkTextSectionBody` inside a host (the D6 editor cannot rebase heading
  levels, and a §3.7 embed needs it to — woneprpc56), `todo` →
  `WebworkTodoChecklist`, `spreadsheet` → `WebworkSheetGrid`, `calendar` →
  `WebworkCalendarView`, `kanban` → `WebworkBoardView`, `script` →
  `WebworkScriptSectionBody` (the D33 §3.7 degraded editor, which comes from
  `tom_webwork_ui` rather than a content package because C9 has no Flutter
  package and cannot have one); `container` and `password` keep the read-only
  fallback until their editors land.
- **`WebworkAppSettings`** — the D3 §1.1/§1.2 settings container in the
  platform app-support directory, reached through the *same* `WebworkStorage`
  backend the documents use, and supplied to the shell through its settings
  **callback**. There is no plaintext fallback by design: the container holds
  tokens and P8 keys, so D3 §1.3 forbids an unencrypted copy — until a key
  exists, user settings cannot be stored at all; every write reports whether it
  landed, which is what the settings area shows, and `storageState` says for
  the whole session which state the container is in — writable, no key yet,
  locked (a key the file refuses) or unreadable — and the Settings area leads
  with it as a banner. The locked case offers the one way forward,
  `startFresh`: confirmed in the shell, keeping the old file beside the new one
  as `settings.webwork.kdbx.locked-<stamp>` unless the user declines, and
  refused by the container itself unless the file really does not open. It is
  the only thing in the product that removes a settings container. **A container it
  cannot open is reported, not absorbed** — the D3 §1.4 bootstrap is built to
  survive a wiped or migrated keychain (it re-mints under the same handle, and
  never writes over a file it could not read), and before this that survival
  was indistinguishable from a settings reset: every group reverted and nothing
  said why. Both exits now log an event and hand a sentence to the shell
  (`settings.container.locked` / `.unreadable`), and every sentence says the
  documents are unaffected, because P8 keys are their own and that is the fact
  which stops a user acting on the wrong problem. A refused *write* is logged
  too and carries no notice: the panel that asked for it already reports the
  refusal, and the record is for the complaint that arrives a week later. It caches the
  `sync`, `collaboration`, `identity` and `preferences` groups but deliberately
  **not** tokens: `tokenFor(host)` re-reads the container on every call, because
  a token is read once per backend authentication and a stale copy is a session
  that keeps using a credential the user just revoked. `persistCollaboration` is
  also the D3 §1.2 `locations` registry — it *implements*
  `WebworkLocationRegistry`, so the open and create commands register the folder
  a document landed in and offer it next time, and the credential for a
  location stays where it belongs (a `tokens` entry keyed by host; a location
  entry carries no `Password`). `persistCollaboration` is
  the write half for the collaboration group, and `persistPreferences` is bound
  to `WebworkAppState.preferences` so the settings panel can write the roaming
  group — which this root also *consumes*, the theme being applied to the
  `MaterialApp` above the shell rather than to anything inside it. That is why
  the group is held on a controller rather than in a field of this state: the
  panel is below the widget that has to change, and a `setState` here would
  need the panel to reach back up. `persistCollaboration` is
  the write half: it is what lets a **completed** D11 §5 migration pin the
  folder's new backend, and it is the one writer of that group — which is why
  the write's answer matters here too, since a migration whose pin could not be saved
  must say so rather than look complete.

  Each group is hydrated **independently**, through a small `_group` helper that
  falls back to that group's own defaults and logs a `WebworkDiagnosticEvent`.
  Reading them in one `try` would make a single malformed `preferences` fragment
  silently reset the sync cadence and the collaboration pin, which is a far
  larger consequence than the fault that caused it.
- **`WebworkPlatformSecretStore`** — the D3 §1.4 secret store over
  `flutter_secure_storage` (BSD-3, so GPL-compatible). The one secret a device
  holds is the settings-KDBX master key; §1.3 keeps it out of the plaintext
  device file, which carries only its handle.

## Start-up ordering

Start-up is deliberately two-stage. Everything the first frame needs is built
synchronously in `initState`; everything that needs IO is hydrated afterwards
and *applied* to the already-running objects. A `FutureBuilder` gate over the
whole shell would trade a brief period of default settings for a splash screen
on every launch, including the many launches with nothing to read.

Within the hydration, the order is dictated by the D3 key hierarchy rather than
by preference: **container → key store → key hydrate → groups**. The container's
own key is not a P8 key — §1.4 mints it into the platform secret store precisely
so the `keys` group can live *inside* the container — so hydrating the key
controller first would find nothing and then unlock nothing. Three edges of this
root reach outside the process and are therefore constructor parameters rather
than literals (`aiTransports`, `secrets`, `dataDirectory`): probing a
transport is a port scan, the real secret store is the platform keychain, and
the app-support directory comes from a platform channel — a test that let any of
them through would be asserting a property of the machine rather than of the
composition.

The D35 §6 audit trail follows the same rule. `main()` opens it under
`<data>/audit/` (`openWebworkAuditLog`) before the first frame and passes it in as
the **required** `auditLog`, because the only default the widget could write is
the in-memory log, which is not a record. It has a folder of its own because
opening the stream lists its medium, and the data directory also holds the cache.

`dataDirectory` is **required, and resolved by `main()` before the first frame**
rather than defaulted inside the widget. It covers everything device-local: the
D3 §1.1 settings pair *and* the D3 §4 commit journal. The journal is the reason
it cannot join the post-frame hydration — it has to exist before the first sync
tick can fail a push, and a journal that arrived a few frames late would be a
journal that missed the one save it was there for.

## The script editor's summary scope (D33 §3.2)

`main()` opens D33 §3's script editor before the first frame
(`openWebworkDartScriptEditor` from `tom_webwork_views`, over this root's
generated `SummaryScopes.initialize`) and passes the result in as
`scriptEditor`. When the scope fails to load or fails the start-up probe,
there is no editor: script sections keep the §3.7 plain editor, and the reason
is logged as `script.editor.unavailable`.

The scope is `buildkit.yaml`'s `dart-editor-bundler:` block, built from the
analysis stub in `tom_webwork_scripts/script_api`. The bundles under
`assets/summaries/` and `lib/generated/summary_scopes.g.dart` are committed
build artefacts. Regenerate them after a bridge change, and delete
`sdk_summary.sum` first after a Flutter upgrade, because the bundler reuses
one it finds. `test/woneprpd143_script_editor_scope_test.dart` rebuilds them
and fails while they lag. `analyzer` is pinned to an exact version, because the
editor reaches its internal APIs (D33 §3.6).

## The on-disk cache (D3 §3)

What has been read from GitHub is kept in `<dataDirectory>/cache/` — `blobs/`
and `meta/`, and nothing else — so the next launch does not fetch it again and
a launch with no network still opens it. `WebworkDeviceCache`
(`src/device_cache.dart`) owns it. The commit journal is beside that directory
and not inside it, so emptying the cache, from the Settings panel or by
deleting the directory, removes nothing that cannot be fetched again.

The cache is built with the backends, before device settings have been read,
and does nothing until `adopt(device)` has told it what the device chose:

| Device setting | Default | Meaning |
| --- | --- | --- |
| `cacheQuotaBytes` | 1 GiB | how much `blobs/` may hold |
| `cacheEncryption` | off | seal cached files with AES-256-GCM |

Encryption is off by default because a desktop has disk encryption to rely on
(FileVault, BitLocker, LUKS). Switched on, the key is minted into the platform
keychain under `webwork.cache.key`; when the keychain will not hold one, the
build keeps **no** cache rather than a plaintext one and logs
`cache.key.unavailable`. Encrypted documents are cached as the encrypted
containers they are in either case.

## Running it

```bash
cd tom_webwork_app
flutter run -d macos     # or: -d linux, -d windows
```

**This app is the desktop composition root**, and only that. `macos/`, `linux/`
and `windows/` are configured and build; there is deliberately **no `web/`
scaffold**.

## Packaging a release

```bash
cd tom_webwork_app
dart run tool/package_app.dart          # this host's platform
dart run tool/package_app.dart --verify # check a build, change nothing
```

`flutter build … --release` alone produces an app whose **AI button is
permanently grey**, because the D13 §2.3 standalone transport runs a Node
server that has to be shipped beside the executable. This step runs the Flutter
build and then `tom_webwork_ai`'s bundler into `<app-executable-dir>/ai/`,
which is the one place the transport looks. Pass `--no-flutter-build` to
refresh only the payload.

**Nothing forces a release to use this step**, so the step proves its own
output and `--verify` runs the same check against an existing build without
touching it. It exits non-zero when the built bundle is not shippable — no
payload directory, a missing server script, an Agent SDK whose entry point or
peer packages are missing, a Claude Code CLI for another platform (or none for
this one), or a CLI binary that lost its executable bit —
and that exit code is what a release pipeline gates on. A plain `flutter build`
output fails it, naming the step that was skipped.

The failure it exists to prevent is quiet: a payload copied to the wrong place
is a **closed §8 gate**, not an error, so nothing complains — the AI
affordances simply never appear. The per-platform executable directory is
therefore encoded once, in the script, rather than in a README line that each
release re-derives.

**Node is not shipped.** It is a prerequisite the user supplies (D13 §2.3): the
standalone transport's other prerequisite is an Anthropic credential, and there
is no population of users holding one of those and no Node. A machine without
one gets the same closed gate, which is the specified degradation — never an
install prompt.

Cross-building is refused: the payload carries only the host's native Claude
Code CLI (~225 MB per platform, pinned Agent SDK 0.3.286), so a macOS-built
Linux payload would ship a binary that cannot execute.

That is a design statement, not a gap. D3 §5 gives web *GitHub only* — no
local-filesystem backend — whereas everything distinctive about this app is the
local filesystem: `WebworkLocalFileActions` picks filesystem locators, and
`WebworkAppSettings.local` sits in the platform app-support directory. A web
build is therefore a **different composition root** over the same
`tom_webwork_ui` shell, not a build flag on this one, and it is tracked
separately.

`tom_webwork_core` itself *is* web-safe: its default entry point compiles under
dart2js on every test run, and the `dart:io` half lives behind
`package:tom_webwork_core/tom_webwork_io.dart`, which this app imports and a web
root would not. Mobile targets are not scaffolded; the phone layout itself is
exercised by `tom_webwork_ui`'s widget tests.

## What only this package can test

Registering the content views is what makes this root the only place a
shell-plus-real-editor chain can be driven: `tom_webwork_ui` may not name a
content-type package (S26), so its own widget tests open panes that render a
fallback. Two joins live only here.

The **board** one is the sharper of them. The D8 §9 Boards panel lists boards
across the open set and selecting one opens a section in a document that is
routinely not the active tab — so the content-view registry has to hand the
board *that* document, and the undo group the board opens on it has to reach
this shell's per-document `WebworkUndoStack`. A condition-directed drop writes
two bodies, the item's section and the board's, and arrives as one entry; the
test presses the icon bar's undo rather than calling the stack, because the
claim is that a user can get to it.

The **annotation panel over the Issues store** is driven here with no
network (`test/woneprpd74_annotation_panel_issues_test.dart`), over
`FakeGitHubServer` from `tom_webwork_testkit`. The shell may not
name the GitHub entry point, so this root is where the panel and that store
meet in a test that runs by default; `woneprpc66` is the same walk against a
real repository, behind a credential.

The **collaboration** one is its neighbour: a folder's store is created by the
factory this root supplies, so only here can a sidecar appointment be seen
reaching a calendar section the shell opened.

The **script** one is split across two harnesses, because `testWidgets` runs a
test in a fake-async zone where a future cannot complete while a worker isolate
is working. `test/woneprpc108_script_end_to_end_test.dart` proves the press
reaches the controller (against a host that never answers) and, separately,
that a real run started from the controller leaves one undo entry.
`integration_test/woneprpd146_press_run_test.dart` joins the two on the
integration binding, where the clock is real: it presses Run in the section
frame, waits for the real D4rt host's verdict and undoes the run in one step.
It needs a device and is run by hand, not by `testkit :test`:

```bash
flutter test integration_test -d macos
```

## Printing and the clipboard (D5 §7/§8)

Both are host capabilities the shell borrows, and this root's answers are
deliberately unglamorous.

**Printing** writes the §8 self-contained HTML to a scratch file and hands it to
the OS opener, which lands in the default browser, whose print dialog both
prints and saves a PDF. That *is* what §8 means by "render the same
HTML-equivalent layout via the platform/print backend" — one rendering, laid out
by the platform. A Dart-side PDF writer would be a second layout engine for a
format the platform already renders from the first, which is why
`WebworkPrintTarget` has two members rather than §8's three names. The scratch
file is not deleted: the opener returns as soon as the handoff succeeds, long
before the browser has read it, and deleting it here is a race whose loser is a
blank print preview.

**The clipboard.** Flutter's own `Clipboard` carries plain text and nothing
else, so the rich flavor has to come from the platform. A clipboard is
last-writer-wins, so both flavors are placed in **one act** on every platform,
and `placeWebworkClipboard` answers `both` on all three:

| Platform | Who places them | How |
| --- | --- | --- |
| macOS | `osascript` | one statement, `set the clipboard to {string:…, «class HTML»:«data HTML…»}`. The script goes to a file rather than through `-e`, because a hex-encoded HTML document is the size of a chapter and `ARG_MAX` is not |
| Linux | the runner itself | it is already a GTK application, so it takes the ownership and offers `text/html` and every plain-text target (`linux/runner/webwork_clipboard_gtk.cc`) |
| Windows | the runner itself | it is already a Win32 window, so it opens the clipboard once and sets `CF_UNICODETEXT` and `HTML Format` (`windows/runner/webwork_clipboard_win32.cpp`) |

On Linux and Windows the shell reaches the runner over one method channel,
`tom_webwork_app/clipboard`. There is no second process and no package: a
helper program that has to stay alive to serve a selection, and a plugin that
builds through a Rust toolchain on every machine, were both the price of not
using the clipboard owner the platform already has.

What can be wrong is built in Dart, as pure functions over two strings, and
tested without a clipboard: the AppleScript program, the Windows line endings,
and the **CF_HTML payload** — a descriptor of four byte offsets into itself,
written ten digits wide so its own length does not depend on the values it
states. A runner that refuses, raises or is not there leaves the plain flavor
and the flow says one flavor; it never claims both.

**What has been observed, and on what.** `tool/clipboard_check/run.sh`
exercises the native halves inside containers, so it never touches the
clipboard of the machine it runs on:

- *Linux* — against a real X server. Both flavors are read back by another
  program byte-identical, under `text/html` and `UTF8_STRING`; the runner lets
  go without a warning when another program copies; and the runner's own
  sources compile and link against Flutter's embedder.
- *Windows* — cross-compiled and run under **Wine**. Both formats are read back
  through the Win32 API byte-identical, and Wine's own CF_HTML reader, applying
  the descriptor's offsets, yields exactly the fragment. `flutter_window.cpp`
  compiles against Flutter's C++ wrapper headers.

Wine is Wine's implementation of the clipboard, not Windows'. A paste into a
program on a Windows machine has not been observed.

## Entry point

`package:tom_webwork_app/main.dart` — an application, not a library: nothing
here is meant to be imported by another package. Reusable behaviour belongs one
level down, in `tom_webwork_ui` or `tom_webwork_core`.

## Example

The worked example *is* the composition root, so what follows is the smallest
one that stands the shell up — the five decisions this package exists to make.
A different root (web, Forge) changes these lines and nothing below them.

```dart
import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_github.dart';
import 'package:tom_webwork_core/tom_webwork_io.dart';
// The KDBX binding: this root opens encrypted documents, so it links the
// codec, the stores and `WebworkKeyProvider` from behind this entry point
// (S26). The shell itself names none of them.
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

// In-package, because an application exports nothing. A file under `lib/`
// writes these as relative imports; a file outside it, like this one, says
// `package:tom_webwork_app/src/…` — the same libraries, addressed from where
// the reader is standing.
import 'package:tom_webwork_app/src/annotation_stores.dart';
import 'package:tom_webwork_app/src/app_settings.dart';
import 'package:tom_webwork_views/tom_webwork_views.dart';
import 'package:tom_webwork_app/src/local_file_actions.dart';

WebworkAppState buildDesktopRoot() {
  // 0. Where D3 §7.1 findings go. Bounded and in-memory, which is what core
  //    ships without a platform; §7.1's device-local rolling file is a
  //    `dart:io` backend that swaps in at this one binding. Every producer
  //    takes the port rather than reaching for a logger, which is what makes
  //    that a one-line change.
  final diagnostics = WebworkInMemoryDiagnostics();
  // 1. Which key store (P8). It starts in-session and is replaced with the D3
  //    §1.2 `keys` group once the settings container is open — that group lives
  //    *inside* `settings.webwork.kdbx`, so there is nothing to bind until the
  //    §1.4 bootstrap has minted the key that opens it. Two providers, because
  //    documents and collaboration sidecars have independent defaults — and
  //    held by name, because the controller is typed on the `kdbx`-free port
  //    while the codec and the stores below need the binding itself.
  final documentKeys = WebworkKeyProvider();
  final collaborationKeys = WebworkKeyProvider();
  final keys = WebworkKeyController(
    provider: documentKeys,
    collaborationProvider: collaborationKeys,
    store: InMemoryWebworkKeyStore(),
  );

  // 2. Which storage backends exist. This is the desktop root, so both wave-1
  //    tiers. A web root registers GitHub alone and never imports
  //    `tom_webwork_io.dart` (D3 §5).
  final tokens = WebworkAppTokenSource(() => settings);
  // Named once and shared: the annotation sidecar has to be built over the
  // backend that can actually reach the folder, so the same set the documents
  // resolve through is what the store factory is given (woneprpc76).
  final storageBackends = <WebworkStorage>[
    const LocalFileSystemStorage(),
    WebworkGitHubStorage(tokens: tokens),
  ];
  final lifecycle = WebworkLifecycleController(
    keys: keys,
    backends: storageBackends,
    // Which codecs exist is a root decision like the backends. The shell
    // registers none; without this entry an encrypted locator is refused.
    codecs: [
      const WebworkBundleDocumentCodec(),
      WebworkKdbxDocumentCodec(keys: documentKeys),
    ],
  );

  final app = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: lifecycle,
    keys: keys,
    sync: WebworkSyncController(
      scheduler: WebworkSyncScheduler()..start(),
      // 2b. Where a refused commit is kept. Durable, because that is the only
      //     version of the D3 §4 journal that does anything; which medium backs
      //     it is a root decision like the backends above — a folder here,
      //     browser storage on a web root.
      journal: WebworkMediumCommitJournal(
        medium: DirectoryBundleMedium(Directory(dataDirectory)),
      ),
      // The same store save uses — two stores would reconcile different files.
      documentStore: lifecycle.store,
    ),
    // 3. Which D11 collaboration backends exist. The controller does the folder
    //    scoping and the refcounting; only the factory knows the transports —
    //    and only the factory runs §4.1 discovery, so it also returns whatever
    //    that discovery found worth reporting.
    //    It never *chooses* a backend (the controller already resolved that
    //    from the §5 pin) and it never substitutes one: a missing GitHub token
    //    raises, which the shell shows, rather than quietly writing review
    //    comments into a file beside the document.
    annotations: WebworkAnnotationController(
      settings: WebworkCollaborationSettings(),
      diagnostics: diagnostics,
      createStore: webworkAnnotationStores(
        // The collaboration scope, not the document one: a shared folder's
        // sidecar is routinely opened by people who cannot open every
        // document in it.
        keys: collaborationKeys,
        tokens: tokens,
        // Device-local, and durable: D11 §7.3 promises that an annotation
        // written while GitHub is unreachable survives a restart, and §7.1.1
        // that one written while the sync loop owns a folder's container
        // does too; only a real medium delivers either.
        journalMedium: DirectoryBundleMedium(Directory(dataDirectory)),
        // Passed rather than defaulted: a single backend resolves nothing for
        // a remote folder, so the factory takes the whole set.
        storageBackends: storageBackends,
      ),
      // The D11 §4.2 container-form conversion, bound on the same terms: it
      // runs over `package:kdbx`, behind an entry point the shell may not name.
      // A build without KDBX binds none, and the action is absent there rather
      // than present and failing.
      convertContainer: webworkCollaborationConverter(
        keys: collaborationKeys,
      ),
    ),
  );

  // 4. Which lifecycle commands the chrome runs (open/save locators).
  app.actions = WebworkLocalFileActions(app);
  // 5. Which content-type editors exist. Registering them *here* is what keeps
  //    `tom_webwork_ui` off `appflowy_editor` / `pluto_grid` / `table_calendar`.
  registerWebworkContentViews(app);
  return app;
}

Widget host(WebworkAppState app) => WebworkAppScope(
      state: app,
      child: const Scaffold(body: SafeArea(child: WebworkShell())),
    );
```

The compiled form of this section is
[`example/readme_example.dart`](example/readme_example.dart): every fence above
appears there verbatim, so a snippet that drifts from the API fails a test
rather than a reader.

License: GPL-3.0-or-later (all `tom_webwork_*` packages adopt the
`kdbx` / `appflowy_editor` license as the product license).

Quest context: `_ai/quests/webwork/` (D3 §1, §2; D4; strategy §3.9, P5, P6).

Status: 0.1.0 — green under `flutter test`, with no network, credential or
device needed.
