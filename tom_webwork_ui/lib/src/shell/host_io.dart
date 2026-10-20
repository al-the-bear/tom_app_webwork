/// The IO primitives a host lends the shell's flows.
///
/// [WebworkShellActions] is the *command* surface — the buttons the chrome
/// invokes. These are the far smaller thing underneath it: the one capability
/// each flow cannot supply for itself. A flow keeps the decisions, the
/// rendering and the reporting; a host reaches the destination.
///
/// They live together rather than beside the flow that first needed one,
/// because "write this file" is not an iCalendar concept: the D9 §6.2 export
/// and the D5 §8 HTML target want the identical function, and two typedefs
/// with one shape is how two flows come to disagree about what `null` means.
///
/// The print and clipboard shapes are not here: printing an HTML document and
/// placing both clipboard flavours are `tom_reusable_ui`'s `TomPrintHtml` and
/// `TomPlaceOnClipboard`, whose desktop and browser implementations live in
/// that package.
library;

/// Writes [content] wherever the host can, returning a short description of
/// where it went (a path, a file name) or **null when nothing was written** —
/// the user cancelled the picker, or this build cannot write files at all.
///
/// One return value for both refusals on purpose: a caller does nothing
/// different for them, and a host that had to distinguish them would be
/// inventing a distinction in order to report it.
typedef WebworkSaveFile = Future<String?> Function(
  String suggestedFileName,
  String content,
);
