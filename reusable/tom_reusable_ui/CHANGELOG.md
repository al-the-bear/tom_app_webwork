## 0.1.0

- `TomSignIn.sessionNote` is settable and repaints the item: an
  application whose tokens become kept once a settings store opens drops the
  "kept for this tab only" note then.
- The network wait (`testing.dart`): `tester.pumpUntil(finder)`,
  `pumpUntilGone` and `pumpUntilTrue` (`TomPumpUntil`) over
  `tom_test_support`'s `tomPumpUntil`, and `describeTomScreen`. It came from
  the Webwork application's test support.
- First version: the two-flavour clipboard (`TomRichClipboard`, with the
  CF_HTML and AppleScript builders), the protected-value clipboard bindings
  (`TomFlutterClipboardPort`, `TomDesktopClipboardPort`), printing through the
  platform's print dialog (`tomPrintHtmlWithPlatform`, `tomPrintHtmlInBrowser`)
  and the browser clipboard (`tomPlaceOnBrowserClipboard`).
- The platform secret store, `TomPlatformSecretStore` (`desktop.dart`): the
  keychain behind `tom_core_settings`' `TomSecretStore`, over
  `flutter_secure_storage`, with the key prefix the application names. It came
  from the Webwork desktop host, where it was `WebworkPlatformSecretStore`.
- The three-way merge view (`TomMergeView`, `TomMergeRow`, `TomMergeSide`,
  `TomMergeResolution`, `TomMergeRendererRegistry`, `TomMergeBodyRequest`,
  `TomMergeFieldTable`): rows and renderers supplied by the application, two
  panes without a base, an unreachable side explained and not offered, one
  decision per row confirmed through the application. Came from Webwork's D5
  merge view.
- The sync status (`TomSyncPresentation`, `TomSyncSummary`, `TomSyncTone`,
  `TomOfflineLocation`, `TomSyncIndicator`) over `tom_core_sync`'s status
  types. Adds `tom_core_storage` and `tom_core_sync` as dependencies.
- The credential prompts (`TomKeyFields`, `TomKeyStep`, `TomKeyStepController`,
  `TomKeyRequest`, `TomKeyFile`, `TomKeyFilePicker`, `showTomKeyDialog`,
  `tomLocatorFileName`, `TomTokenKeeper`, `TomSessionTokenKeeper`,
  `showTomTokenDialog`, `withTomTokenFlow`, `TomSignIn`,
  `TomSignInIndicator`), so every application asks for a key or a token with
  the same dialogs. Came from Webwork's `keys/` and its sign-in item.
