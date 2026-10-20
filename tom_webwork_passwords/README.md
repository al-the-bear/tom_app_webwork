# tom_webwork_passwords

Webwork's **password content type (C8)** — the Flutter half of D10, **read-only
in wave 1**.

The model half is not here, and that is the point. `TomProtectedValue`
(the secret's type, `tom_crypto`'s), `WebworkPasswordFields` (the typed §2.1
view of a section's content), the S9 exclusion predicate and the KDBX entry
mapping all live outside Flutter — the type in `tom_crypto`, the rest in
`tom_webwork_core` — because the store, the search index, the serialize
visitor and the scripting DOM read them and cannot depend on Flutter (D2
§1.2). This package is scoped to exactly what needs a widget tree.

## What is here

- **`WebworkPasswordSectionBody`** — the D10 §2.1 field form inside the common
  section frame (the headline is the frame's): UserName, URL with the
  open-in-browser affordance, and Notes (plain multi-line) in the clear;
  Password masked (`••••`), **revealed for thirty seconds** on request with a
  countdown chip, and masked again on expiry, when the body is disposed — a
  closed tab, a closed document — and when the section it draws is replaced.

  **Copy buttons** on UserName, Password and URL go through the shell's
  `TomProtectedClipboard` (D3 §6), so the auto-clear applies
  (`clipboardClearSeconds`, 30 s by default) and the status line's countdown
  chip shows it. A body given no clipboard has no copy buttons, rather than
  buttons that copy plainly.

  **Foreign fields** (D10 §2.2) — string fields another KDBX application wrote
  on the entry — are listed **by name**: a protected one masked, a plain one
  as its name alone. Their values are never read into the model, so none can
  be drawn. Attachments are a count. The §5 footer says how many of each are
  preserved.

  The body reads the secret in exactly two places, both through
  `WebworkPasswordFields.revealPassword()`: to draw the revealed text, and to
  hand it to the protected clipboard. It is marked as a
  `WebworkEditingSurfaceKind.password` surface, so a host offers no clipboard
  action over it (D12 §3.1).

- **Read-only, by decision.** Wave 1's goal for passwords is reading: a
  `.webwork.kdbx` that mixes password sections with other content, and one
  whose sections are all passwords, both open and show their entries. Editing
  the fields, the §6 generator and the §3 creation flow are a separate todo
  (`wtwoprp32`). Nothing here writes a section, so there is no mutation path
  to hold to the D2 §2.3 API.

- **A plain KeePass database is not a Webwork document.** A KDBX file without
  the `webwork.rootEntry` / `webwork.formatVersion` markers is refused by the
  store with `WebworkForeignContainerException` (D1 §6.1, D10 §9); this
  package never sees it. Inspecting such files is the D14 companion's job.

## Entry point

`package:tom_webwork_passwords/tom_webwork_passwords.dart` — the only one. It
pulls in Flutter, the shell (for the content-view context, the editing-surface
marker and the clipboard service) and `url_launcher` for the URL field's
open-in-browser action; the protected value, the typed fields and the KDBX
mapping are all in `tom_webwork_core`.

## Registration

The body is registered into the shell's `WebworkContentViewRegistry` for
`WebworkSectionType.password` by the **composition roots**, through
`tom_webwork_views`, not by `tom_webwork_ui` — that seam is what keeps the
shell on `tom_webwork_core` alone. A password section drawn *inside* a host —
an embed, a sub-section frame — is still its D10 §1 projection (the headline,
and a line saying its fields are shown in its own tab); the body is drawn in
the section's own tab and in a merge pane.

## Example

The body reads one section — one the KDBX store produced, whose secret is a
`TomProtectedValue` from the moment it was read — and the shell's
protected clipboard:

```dart
import 'package:flutter/material.dart';
import 'package:tom_basics/utilities.dart';
import 'package:tom_crypto/protected_value.dart';
import 'package:tom_reusable_ui/tom_reusable_ui.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_passwords/tom_webwork_passwords.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

void main() {
  // What the KDBX store hands the model: the secret is a protected value from
  // the moment it is read, never a String (D10 §2.3).
  final login = WebworkSection(
    id: '11111111-1111-4111-8111-111111111111',
    headline: 'Bank',
    type: WebworkSectionType.password,
    content: {
      'username': 'ada',
      'password': TomProtectedValue.of('correct horse battery staple'),
      'url': 'https://bank.example',
      'notes': 'Second factor on the phone.',
    },
  );
  final document = WebworkDocument.of(rootId: login.id, sections: [login]);

  // The shell's protected clipboard: every copy the body makes goes through
  // it, so the D3 §6 auto-clear applies. The roots bind the port; the Flutter
  // one compares text over `Clipboard`.
  final clipboard = TomProtectedClipboard(
    port: const TomFlutterClipboardPort(),
  );

  runApp(MaterialApp(
    home: Scaffold(
      body: WebworkPasswordSectionBody(
        data: WebworkContentViewContext(
          scope: WebworkRenderScope(
            document: document,
            registry: WebworkContentViewRegistry(),
            resolver: (ref) => document.sections[ref.sectionId],
          ),
          section: login,
          depth: 0,
          ancestors: {login.id},
          categories: const {},
          readOnly: true,
        ),
        clipboard: clipboard,
      ),
    ),
  ));

  // The one way to the plaintext, and the only two callers are the body's
  // reveal and its copy:
  // WebworkPasswordFields.of(login).revealPassword();
}
```

The compiled form of this section is
[`example/readme_example.dart`](example/readme_example.dart): the fence above
appears there verbatim, so a snippet that drifts from the API fails a test
rather than a reader.

License: GPL-3.0-or-later (all `tom_webwork_*` packages adopt the
`kdbx` / `appflowy_editor` license as the product license).

Quest context: `_ai/quests/webwork/` (D10 §1, §2, §5, §7–§9; strategy §2.3 C8;
the woneqrc3 amendment for the wave-1 read-only scope).

Status: 0.1.0 — green under `flutter test`, with no network, credential or
device needed; read-only by the wave-one decision, editing in a later todo.
