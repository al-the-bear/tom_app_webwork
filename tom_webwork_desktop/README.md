# tom_webwork_desktop

Webwork's **desktop host capabilities** — what both desktop hosts owe the user
and answer the same way. There are two such hosts: the standalone application
(`tom_webwork_app`) and the Tom Forge adapter (`tom_webwork_forge`). Both run
on a desktop operating system, both keep settings for the person at that
machine, and both copy through the same runner channel. Before this package the answers lived in the
standalone root, so the Forge host had none: a remembered key was forgotten on
restart, a settings edit was "applied, but not saved", and print, copy with
formatting and iCalendar export were unreachable. Now both hosts bind one
implementation.

## What is here

- **`WebworkAppSettings`** — the D3 §1.1/§1.2 settings container
  (`settings.webwork.kdbx`) and its D3 §1.4 bootstrap. `WebworkAppSettings.local`
  opens the pair of files in a directory the host names — the device-settings
  file holding the key *handle*, and the container — reached through the same
  `TomStorage` backend the documents use, minting the container's key into
  the platform keychain on first launch. **There is no plaintext fallback, by
  design**: the container holds tokens and P8 keys, so D3 §1.3 forbids an
  unencrypted copy, and until a key exists user settings cannot be stored at
  all. Every write reports whether it landed, and `storageState` says for the
  whole session which state the container is in — writable, no key yet, key
  unavailable (the secret store could not be asked), locked (a key the file
  refuses) or unreadable. The locked case offers `startFresh`, confirmed by
  the user and refused by the container unless the file really does not open.
  A container it cannot open is **reported, not absorbed**: both exits log an
  event and queue a sentence (`takeNotices`) that says the documents are
  unaffected.
- **The same container under a passphrase, for the browser root (kpass2).**
  A browser has no platform secret store, so D3 §1.4 makes the container's
  key a passphrase typed once per session. The browser root builds
  `WebworkAppSettings` over its own `TomKdbxSettingsContainer` (in IndexedDB,
  through `TomMediumFileStorage`) with no bootstrap, and drives it with
  `unlockWithPassphrase` — which registers the passphrase, reads the
  container, writes it at once when it did not exist yet, and withdraws a
  passphrase the file refuses, leaving the state `passphraseRequired` — and
  `replaceWithPassphrase`, the forgotten-passphrase way out: fresh settings
  under a new passphrase through `startFresh`, the old file kept beside them
  when asked. `containerExists` tells the prompt whether it is choosing a
  passphrase or asking for one. `WebworkAppTokenSource` takes the root's
  session source and whether a token is kept beyond the session, which in a
  browser changes at unlock.
- **A secret store that fails is a state, not a crash (woneqrb9).** The §1.4
  bootstrap reaches the platform keychain, and a keychain can be locked or
  denied, missing an entitlement, or behind a channel that errors. `local`
  never throws for it: the object comes back in `keyUnavailable`, one
  `settings.key.unavailable` event is logged (the step, the failure's type and
  the platform's code — never the secret, never the store's message), one
  notice is queued, and the session runs on in-memory settings — every group
  at its defaults, every write applied and reported unsaved. `retryBootstrap`
  (the Settings banner's "Try again") asks the store again and, if it answers,
  reads the container as a launch would; a retry it still refuses logs again
  but queues nothing new, because the notice is once per *episode*, not per
  attempt. **A key the user asks to remember while the store is down is kept
  for the session and reported as not saved** — the `keys` group does not
  exist, so the key controller keeps its in-session store, the shape woneqrb1
  gave early keys — and a successful retry's `keyStore` is adopted by the
  root, which carries it into the container. Pinned by WONEQRB9-5..8 on the
  mocked `flutter_secure_storage` channel.

  Each D3 §1.2 group — `sync`, `collaboration`, `identity`, `preferences`,
  `ai`, `agentTools`, `scripting`, `locations` — is hydrated **independently**
  and falls back to its own defaults when it cannot be parsed, so one malformed
  fragment does not reset the others. Each has a `persist…` write half, which
  is what a host binds to the shell's settings callbacks. The class is also the
  `locations` registry (`TomLocationRegistry`). Tokens are **not** cached:
  `tokenFor(host)` re-reads the container, because a stale credential is a
  session that keeps using one the user just revoked.

  `keyStore` is the D3 §1.2 `keys` group, for `WebworkKeyController.store`, and
  **every write to it commits the container**: a key the prompt was told to
  remember is on disk when the prompt returns, not waiting for some other
  group's write to carry it.
- **`webworkAnnotationStores`**, **`webworkCollaborationConverter`**,
  **`webworkCollaborationSyncUnits`** — the D11 collaboration builders both
  desktop hosts hand their `WebworkAnnotationController`: the store factory
  (the sidecar in either §4.2 form over the backend that can reach the
  folder, GitHub Issues for a `github:` folder with a token, a refusal —
  `WebworkAnnotationBackendUnavailable` — rather than a silent fallback when
  the configured backend cannot be built), the §4.2 container-form conversion,
  and the D28 §9 sync-unit factory that puts a folder's container on the
  host's loop. One builder with two callers, so the standalone root and the
  Forge module cannot drift into two refusal policies. The factory *chooses*
  nothing: the controller resolves the backend from the settings pin and hands
  it the form; it builds what was chosen. It is why this is the one Webwork
  package outside `tom_webwork_core` that names `tom_github_api`: the issue
  store owns its client. The seam audit's D11-5 names this package beside the
  composition roots for exactly these three functions.
- **`webworkResolveAiTrailDirectory`** — the D13 §12.6 trail directory, by
  the first rule that applies: the device's `aiTrailDirectory`, `--trail-dir`,
  a writable working directory that is not the root, then
  `<app data>/trails/`. It answers the rule beside the path, in the words the
  trail view's header shows, and takes the working directory as a parameter.
  A host that is not a launched app passes none, so its trails never land in
  the folder it runs in.
- **`webworkDesktopStorageTiers`** and **`WebworkDeviceCache`** — the D3 §5
  storage tiers both desktop hosts register: the local filesystem; GitHub,
  over the D3 §3 device cache (`<data>/cache/`, in memory for a host that
  names no directory) and the host's token source; and git (D3 §2.5) — a
  repository on a server through a clone under `<data>/git/`, or one in a
  folder on this computer in place — over the same tokens by host, its
  commits by the identity the host's `committer` supplies. One builder with
  two callers, for the reason the D11 builders are: the standalone root once
  registered two tiers and the Forge module the local filesystem alone, so a
  `github:` document was an unrecognised address in Forge (woneqrc1). Each
  root still states that it registers them — it calls this and hands the set
  to its lifecycle controller and its annotation factory. `WebworkDeviceCache`
  owns the cache, its policy and the controller the Settings area's cache
  section edits; it is inert until the host's `adopt(device)` has told it what
  the device chose (quota, sealing under a keychain key), and a keychain that
  will not hold a key leaves **no** cache rather than a plaintext one. A test
  passes `gitHubClient:` to put the GitHub tier over the testkit's fake
  server.
- **`WebworkAppTokenSource`** — the `TomTokenSource` over the container,
  consulted lazily because the container opens after the backends are built;
  a token typed this session wins over the one on file. It is also the shell's
  `TomTokenKeeper`: it lists the hosts held (session and container, no
  secret), stores, and revokes in both places (`WebworkAppSettings.revokeToken`,
  `tokenListings`).
- `WebworkAppSettings.local` takes the host's `TomDeviceSettings` (`tom_core_storage`'s `settings.dart`) when it
  already holds one: the device file's writes are queued on the object, so a
  process keeps one object per file.
- **`webworkPlatformSecretStore`** — the D3 §1.4 secret store both desktop
  hosts bind: `tom_credentials_ui`'s `TomPlatformSecretStore` over
  `flutter_secure_storage`, under Webwork's keychain namespace
  `webworkSecretKeyPrefix`. The one secret a device holds is the settings
  container's master key, under `webwork.settingsKey.<handle>`. The store is
  tested against the plugin's method channel in `tom_credentials_ui`
  (SECRET-STORE-1, -2): a miss is `null`, and a keychain failure surfaces as
  the `PlatformException` rather than as a miss — which the bootstrap above
  turns into `keyUnavailable` (WONEQRB9-5..8). **On macOS it asks for the
  login keychain** (`MacOsOptions(usesDataProtectionKeychain: false)`). The
  plugin's default, the data-protection keychain, needs a
  `keychain-access-groups` entitlement, and Xcode refuses that entitlement on
  `tom_webwork_app`'s ad-hoc signed sandboxed build ("has entitlements that
  require signing with a development certificate"); without it every call
  fails with -34018. The login keychain needs no entitlement and is encrypted
  under the user's login. Verified on the sandboxed release build: the first
  launch minted the key into `login.keychain-db` (service
  `flutter_secure_storage_service`) and recorded its handle, the second read it
  back without rewriting it, and the log held no settings or keychain error.
- **The clipboard, bound to the runners' channel** — `webworkClipboardChannel`
  (`tom_webwork_app/clipboard`), `webworkRichClipboard` (D5 §7 copy with
  formatting, a `TomRichClipboard`) and `webworkDesktopClipboardPort` (the
  D3 §6 protected-copy binding, a `TomDesktopClipboardPort`). The
  implementations — and the print path, `tomPrintHtmlWithPlatform` — are
  `tom_host_ui`'s (`package:tom_host_ui/desktop.dart`); its README
  says per platform what each does and which native halves a host provides.
  This application's halves are `tom_webwork_app`'s runners: the GTK and
  Win32 `place` and the macOS `placeConcealed` / `clearIfUnchanged`. Both
  desktop hosts bind these values; a runner that does not answer the channel
  (Tom Forge) gets the portable fallbacks (WONEPRPD23-16 holds the channel
  name and method in all three runners).

- **What a device keeps, bound to a shell state** — `WebworkDesktopDeviceBinding`
  binds a `WebworkAppState` to a device settings file the way both desktop
  roots do: this device's theme override (D4 §5), the AI trail panel, trail
  files and sessions (D13 §12.5–§12.8, the trail directory resolved by the
  root's own rules), the D36 Workspace browser's roots, filters, presets and
  boards, and the pane layout (D4 §2.2), written as they change and restored
  after the `keys` group is hydrated. With no device file the browser starts on
  its defaults and the layout comes from the shell's. The Workspace browser
  comes from the root as a `WebworkDeviceWorkspace` — its quest folders and its
  own binding to the device file, `WebworkDeviceWorkspace(questFolders:
  browser.questFolders, bind: browser.bindDeviceSettings)` — so this package
  does not depend on `tom_webwork_workspace`, and the browser root, which takes
  it for `portable.dart`, reaches neither the Workspace browser nor the Markdown
  editor, its Mermaid view or the webview.

- **What a desktop root chooses before its first frame** — `selectWebworkFormulaBackend`
  reads the device settings file the root holds and makes the D34 §4.1 formula
  backend it names the process's (native, or the interpreter-backed one), and
  `openWebworkAuditLog` opens the D35 §6 audit stream under the root's data
  directory. Both desktop roots — the standalone app and Webforge — call them;
  whether to call the first is still the root's decision, since the backend is
  per process and only the process's owner may choose it (S25).

## What is deliberately not here

- **Nothing a composition root decides on its own.** No codec registration,
  no AI transport, no choice of collaboration backend. A host still states
  what its build contains; this package supplies capabilities it binds — the
  D11 builders above build what a host's controller chose, and the storage
  tiers builder builds what both desktop hosts have already decided to
  register. That is why it is not on the seam audit's list of composition
  roots, and is named separately (`storeBuildingPackages`) for the builders.
- **No directory choice.** `WebworkAppSettings.local` takes the directory as an
  argument: resolving the platform app-support path is a platform channel, and
  where a host keeps device state is that host's decision.
- **Nothing in `portable.dart` that needs `dart:io`.** The browser root
  imports only that entry point; the clipboard binding, the storage tiers,
  the device cache, the secret store and the store factory stay behind the
  default one. The shell does not depend on this package.

## Entry point

`package:tom_webwork_desktop/tom_webwork_desktop.dart` — everything above. It
pulls in Flutter, the shell, `flutter_secure_storage`, `dart:io` and the KDBX
side of `tom_webwork_core`.

`package:tom_webwork_desktop/portable.dart` — `WebworkAppSettings` with
`WebworkAppTokenSource`, and the D28 §9 collaboration sync-unit factory
(`webworkCollaborationSyncUnits`): the part a root without a file system
binds too. It links under dart2js; the browser root is its other caller.

## Example

```dart
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_host_ui/desktop.dart';
import 'package:tom_webwork_desktop/tom_webwork_desktop.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

/// Opens this device's settings container and binds it to a hosted document
/// state — what each desktop host does once, after its first frame.
///
/// [directory] is the host's device-local directory: the standalone app's
/// app-support directory, or the one the Forge host hands its module.
Future<WebworkAppSettings> bindDesktopSettings(
  WebworkAppState app,
  TomKdbxKeyProvider documentKeys,
  String directory,
) async {
  // The D3 §1.4 bootstrap mints the container's key into the platform keychain
  // on first launch; only its handle goes in the plaintext device file.
  final settings = await WebworkAppSettings.local(
    keys: documentKeys,
    secrets: webworkPlatformSecretStore,
    directory: directory,
  );
  await settings.hydrate();

  // The `keys` group lives inside the container, so the key controller moves
  // onto it once the container is open — carrying across any key it was told
  // to remember while the container was still opening — and every key it is
  // told to remember from now on is committed there.
  final keyStore = settings.keyStore;
  if (keyStore != null) await app.keys.adoptStore(keyStore);

  // Each D3 §1.2 group is adopted (read, not written back) and its write path
  // bound, so a Settings-panel edit is saved rather than only applied.
  app.preferences
    ..adopt(settings.preferences)
    ..persist = settings.persistPreferences;
  app.ai.adoptSettings(settings.ai);
  app.scripts.adoptSettings(settings.scripting);
  return settings;
}

/// The host's two output capabilities, as the shell's flows take them: the
/// clipboard bound to the runners' channel, and tom_host_ui's print path.
Future<void> copyAndPrint(String html, String text) async {
  // Both D5 §7 flavours in one act; the answer says what the platform took.
  final placed = await webworkRichClipboard.place(html: html, text: text);
  print(placed); // TomClipboardPlacement.both on macOS, Linux and Windows

  // The §8 rendering, handed to the platform's own print pipeline.
  print(await tomPrintHtmlWithPlatform('Handbook', html));
}
```

The compiled form of this section is
[`example/readme_example.dart`](example/readme_example.dart): every fence above
appears there verbatim, so a snippet that drifts from the API fails a test
rather than a reader.

License: BSD-3-Clause (see `LICENSE`).

Quest context: `_ai/quests/webwork/` (D3 §1 for the settings container, D5 §7
for the clipboard, D12 §5 for why the Forge host binds the
same container).

Status: 0.1.0 — bound by both desktop hosts, the collaboration builders and
the storage tiers included; green under `flutter test`, with no clipboard,
keychain or device touched.
