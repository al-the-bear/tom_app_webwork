## 0.1.0

- First version: the two-flavour clipboard (`TomRichClipboard`, with the
  CF_HTML and AppleScript builders), the protected-value clipboard bindings
  (`TomFlutterClipboardPort`, `TomDesktopClipboardPort`), printing through the
  platform's print dialog (`tomPrintHtmlWithPlatform`, `tomPrintHtmlInBrowser`)
  and the browser clipboard (`tomPlaceOnBrowserClipboard`).
- The platform secret store, `TomPlatformSecretStore` (`desktop.dart`): the
  keychain behind `tom_core_settings`' `TomSecretStore`, over
  `flutter_secure_storage`, with the key prefix the application names. It came
  from the Webwork desktop host, where it was `WebworkPlatformSecretStore`.
