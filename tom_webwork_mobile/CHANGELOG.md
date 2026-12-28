# Changelog

## 0.1.0+1

- Files on a phone (webwork 07_woneb18, OR-12, OR-13 (c)): a PDF file section opens in PDFium (`webworkMobileKitModules`, the library bundled into the app); an office file goes to another app (`WebworkHandover`, `WebworkMobileFileActions`, the channel `tom_webwork_mobile/another_app`: Android's `FileProvider` and `ACTION_EDIT`, iOS's *Open in* menu) and its changed copy comes back into its section, on Android when the app returns to the foreground, on both through *Take back a changed copy*. The iOS minimum is iOS 17, the PDFium build's.
- The Webwork application for phones and tablets (webwork 10_woneb1, D3 §5, D4 §1.1, §3): iOS (iPhone and iPad, iOS 16) and Android (API 26), over the app's documents folder, GitHub and git; the settings key in the iOS Keychain / Android Keystore; the 256 MiB cache default; `WebworkSandboxFiles` and its browser of the documents folder; no AI transports, Workspace browser, office or PDF editors, or analyzer-backed script editor.
