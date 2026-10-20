/// Desktop host capabilities (macOS, Linux, Windows): the two-flavour
/// clipboard, the concealed protected-value clipboard binding, the platform
/// keychain as a secret store, and printing through the platform's print
/// pipeline. Imports `dart:io`.
library;

export 'src/clipboard/desktop_clipboard_port.dart';
export 'src/clipboard/rich_clipboard.dart';
export 'src/print/desktop_print.dart';
export 'src/secret_store/platform_secret_store.dart';
export 'tom_reusable_ui.dart';
