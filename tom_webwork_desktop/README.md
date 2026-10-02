# tom_webwork_desktop

Webwork's **desktop host capabilities** — what both desktop hosts owe the user
and answer the same way. There are two such hosts: the standalone application
(`tom_webwork_app`) and the Tom Forge adapter (`tom_webwork_forge`). Both run
on a desktop operating system, both keep settings for the person at that
machine, and both print and copy. Before this package the answers lived in the
standalone root, so the Forge host had none: a remembered key was forgotten on
restart, a settings edit was "applied, but not saved", and print, copy with
formatting and iCalendar export were unreachable. Now both hosts bind one
implementation.

## What is here

- **`WebworkAppSettings`** — the D3 §1.1/§1.2 settings container
  (`settings.webwork.kdbx`) and its D3 §1.4 bootstrap. `WebworkAppSettings.local`
  opens the pair of files in a directory the host names — the device-settings
  file holding the key *handle*, and the container — reached through the same
  `WebworkStorage` backend the documents use, minting the container's key into
  the platform keychain on first launch. **There is no plaintext fallback, by
  design**: the container holds tokens and P8 keys, so D3 §1.3 forbids an
  unencrypted copy, and until a key exists user settings cannot be stored at
  all. Every write reports whether it landed, and `storageState` says for the
  whole session which state the container is in — writable, no key yet, locked
  (a key the file refuses) or unreadable. The locked case offers `startFresh`,
  confirmed by the user and refused by the container unless the file really
  does not open. A container it cannot open is **reported, not absorbed**: both
  exits log an event and queue a sentence (`takeNotices`) that says the
  documents are unaffected.

  Each D3 §1.2 group — `sync`, `collaboration`, `identity`, `preferences`,
  `ai`, `agentTools`, `scripting`, `locations` — is hydrated **independently**
  and falls back to its own defaults when it cannot be parsed, so one malformed
  fragment does not reset the others. Each has a `persist…` write half, which
  is what a host binds to the shell's settings callbacks. The class is also the
  `locations` registry (`WebworkLocationRegistry`). Tokens are **not** cached:
  `tokenFor(host)` re-reads the container, because a stale credential is a
  session that keeps using one the user just revoked.

  `keyStore` is the D3 §1.2 `keys` group, for `WebworkKeyController.store`, and
  **every write to it commits the container**: a key the prompt was told to
  remember is on disk when the prompt returns, not waiting for some other
  group's write to carry it.
- **`WebworkAppTokenSource`** — the `WebworkTokenSource` over the container,
  consulted lazily because the container opens after the backends are built;
  a token typed this session wins over the one on file.
- **`WebworkPlatformSecretStore`** — the D3 §1.4 secret store over
  `flutter_secure_storage` (BSD-3, so GPL-compatible). The one secret a device
  holds is the settings container's master key.
- **`printWebworkHtml`** — the D5 §8 print path, a `WebworkPrintHtml`: the
  self-contained HTML goes to a scratch file and the OS opener hands it to the
  default browser, whose print dialog prints and saves a PDF. One rendering,
  laid out by the platform; a Dart-side PDF writer would be a second layout
  engine. The scratch file is not deleted — the opener returns long before the
  browser has read it.
- **`placeWebworkClipboard`** — the D5 §7 two-flavor clipboard, a
  `WebworkPlaceOnClipboard`. A clipboard is last-writer-wins, so both flavors
  go over in **one act**:

  | Platform | Who places them | How |
  | --- | --- | --- |
  | macOS | `osascript` | one statement, `set the clipboard to {string:…, «class HTML»:«data HTML…»}`, from a script file rather than `-e` (a hex-encoded chapter exceeds `ARG_MAX`) |
  | Linux | the application's runner | the `tom_webwork_app/clipboard` method channel; `tom_webwork_app`'s GTK runner takes the ownership and offers `text/html` and the plain-text targets |
  | Windows | the application's runner | the same channel; `tom_webwork_app`'s Win32 runner sets `CF_UNICODETEXT` and `HTML Format` in one open |

  The native halves are the standalone application's runners; this is the
  Dart half. What can be *wrong* is built here as pure functions over two
  strings and tested without a clipboard — the AppleScript program, the
  Windows line endings, and the CF_HTML payload, whose descriptor states four
  byte offsets into itself, written ten digits wide so its own length does not
  depend on them. A runner that refuses, raises or is not there — a host whose
  runner carries no clipboard code — leaves the plain flavor and answers
  `plainTextOnly`; it never claims both.

## What is deliberately not here

- **Nothing a composition root decides.** No storage-backend list, no codec
  registration, no annotation store, no AI transport. A host still states what
  its build contains; this package supplies capabilities it binds. That is why
  it is not on the seam audit's list of composition roots.
- **No directory choice.** `WebworkAppSettings.local` takes the directory as an
  argument: resolving the platform app-support path is a platform channel, and
  where a host keeps device state is that host's decision.
- **Nothing a browser can link.** The container reaches `package:kdbx` behind
  `tom_webwork_core`'s `tom_webwork_kdbx.dart` entry point, and the print and
  clipboard paths use `dart:io`. The browser root and the shell do not depend
  on this package.

## Entry point

`package:tom_webwork_desktop/tom_webwork_desktop.dart` — the only one. It pulls
in Flutter, the shell, `flutter_secure_storage` and the KDBX side of
`tom_webwork_core`.

## Example

```dart
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_desktop/tom_webwork_desktop.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

/// Opens this device's settings container and binds it to a hosted document
/// state — what each desktop host does once, after its first frame.
///
/// [directory] is the host's device-local directory: the standalone app's
/// app-support directory, or the one the Forge host hands its module.
Future<WebworkAppSettings> bindDesktopSettings(
  WebworkAppState app,
  WebworkKeyProvider documentKeys,
  String directory,
) async {
  // The D3 §1.4 bootstrap mints the container's key into the platform keychain
  // on first launch; only its handle goes in the plaintext device file.
  final settings = await WebworkAppSettings.local(
    keys: documentKeys,
    secrets: const WebworkPlatformSecretStore(),
    directory: directory,
  );
  await settings.hydrate();

  // The `keys` group lives inside the container, so the key controller moves
  // onto it once the container is open — and every key it is told to remember
  // is committed there.
  final keyStore = settings.keyStore;
  if (keyStore != null) {
    app.keys.store = keyStore;
    await app.keys.hydrate();
  }

  // Each D3 §1.2 group is adopted (read, not written back) and its write path
  // bound, so a Settings-panel edit is saved rather than only applied.
  app.preferences
    ..adopt(settings.preferences)
    ..persist = settings.persistPreferences;
  app.ai.adoptSettings(settings.ai);
  app.scripts.adoptSettings(settings.scripting);
  return settings;
}

/// The host's two output capabilities, as the shell's flows take them.
Future<void> copyAndPrint(String html, String text) async {
  // Both D5 §7 flavors in one act; the answer says what the platform took.
  final placed = await placeWebworkClipboard(html: html, text: text);
  print(placed); // WebworkClipboardPlacement.both on macOS, Linux and Windows

  // The §8 rendering, handed to the platform's own print pipeline.
  print(await printWebworkHtml('Handbook', html));
}
```

The compiled form of this section is
[`example/readme_example.dart`](example/readme_example.dart): every fence above
appears there verbatim, so a snippet that drifts from the API fails a test
rather than a reader.

License: GPL-3.0-or-later (all `tom_webwork_*` packages adopt the
`kdbx` / `appflowy_editor` license as the product license).

Quest context: `_ai/quests/webwork/` (D3 §1 for the settings container, D5 §7
and §8 for the clipboard and print, D12 §5 for why the Forge host binds the
same container).

Status: 0.1.0 — bound by both desktop hosts; green under `flutter test`, with
no clipboard, keychain or device touched.
