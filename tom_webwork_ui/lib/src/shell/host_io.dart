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

/// Hands one finished §8 HTML rendering to the platform print pipeline,
/// returning a short description of what happened or null when the user backed
/// out.
///
/// The host receives **HTML and not a job description**, which is the whole of
/// §8's "PDF and the printer path render the same HTML-equivalent layout via
/// the platform/print backend": there is one rendering, and the platform lays
/// it out. It is also where the PDF file comes from — every platform wave 1
/// targets puts "save as PDF" inside its own print dialog, so routing PDF
/// through a second Dart-side writer would produce a second layout engine for
/// a format the platform already renders from the first.
typedef WebworkPrintHtml = Future<String?> Function(
  String jobTitle,
  String html,
);

/// What a host managed to put on the clipboard.
///
/// §7 requires both flavors "always", so a host that can only place one has to
/// be able to *say* so: the alternative is a paste that silently lost its
/// formatting, which is indistinguishable to the user from the feature not
/// working.
enum WebworkClipboardPlacement {
  /// HTML and plain text, together.
  both,

  /// Plain text only — this platform has no rich flavor available to us.
  plainTextOnly,

  /// Nothing was placed.
  failed,
}

/// Places **both** §7 flavors in one act.
///
/// One function taking both rather than two functions taking one each: a
/// clipboard is last-writer-wins, so two calls are a race in which the second
/// flavor erases the first. The signature is what makes "both flavors always"
/// the only thing a host *can* implement.
typedef WebworkPlaceOnClipboard = Future<WebworkClipboardPlacement> Function({
  required String html,
  required String text,
});
