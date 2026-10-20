/// Reusable UI and host capabilities for Tom applications — the portable part.
///
/// Imports no `dart:io` and no `package:web`, so every platform can take it:
/// the clipboard placement result and the place/print function shapes, and
/// the protected-value clipboard binding over Flutter's own clipboard.
///
/// Platform halves have entry points of their own:
/// `package:tom_reusable_ui/desktop.dart` (the two-flavour clipboard, the
/// concealed protected-value binding, printing through the OS) and
/// `package:tom_reusable_ui/web.dart` (the browser clipboard and print
/// dialog).
library;

export 'src/clipboard/clipboard_placement.dart';
export 'src/clipboard/flutter_clipboard_port.dart';
export 'src/print/print_html.dart';
