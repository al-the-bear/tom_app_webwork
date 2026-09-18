/// How a cross-document `$ref` finds its target.
///
/// D1 §4 makes a reference `[<document-locator>]#<section-uuid>`, so resolving
/// one can require a document the holder never mentioned. D5 §7 calls that
/// "lazy ref resolution via the D3 cache" while also requiring the serialize
/// visitor to be **pure and synchronous** — two statements that only fit
/// together behind a port: something synchronous answers "what is loaded now",
/// and loading is somebody else's explicit, asynchronous step.
///
/// The alternative, which this replaces, was a `Map<String, WebworkDocument>`
/// every caller assembled up front. It cannot work, and not for want of
/// diligence: the caller would have to know the transitive closure of the ref
/// graph before walking it, which means walking it — and a caller that guessed
/// wrong got a rendered document that *looked* complete with a marker where the
/// content should have been.
library;

import 'document.dart';

/// Answers "is this document loaded, and if so which is it".
///
/// Deliberately tiny and synchronous. A lazy source — a cache, a store, a
/// preloading shell — satisfies it by having already loaded what it can; it
/// never blocks inside a walk.
abstract interface class WebworkDocumentResolver {
  /// The document at [locator], or null when this build cannot see it.
  ///
  /// Null means **not loaded**, which is a different fact from "the section is
  /// not there" and is reported differently: a walk that hits it records the
  /// locator so a caller can load it and walk again.
  WebworkDocument? documentAt(String locator);
}

/// A resolver over documents that are already in hand, keyed by locator.
///
/// Holds the map by reference rather than copying it, so a shell can hand over
/// its live open-document map and have a later-opened document resolve without
/// rebuilding anything.
class WebworkOpenDocuments implements WebworkDocumentResolver {
  final Map<String, WebworkDocument> documents;

  const WebworkOpenDocuments(this.documents);

  @override
  WebworkDocument? documentAt(String locator) => documents[locator];
}

/// A resolver that sees nothing outside the document it was handed.
///
/// The default, and an honest one: a caller that has not said where other
/// documents come from has not got any. Every cross-document ref then renders
/// as "not loaded" and is *reported* as such, which is the state a caller can
/// act on — unlike the empty map it replaces, which was indistinguishable from
/// a genuinely broken reference.
class WebworkNoExternalDocuments implements WebworkDocumentResolver {
  const WebworkNoExternalDocuments();

  @override
  WebworkDocument? documentAt(String locator) => null;
}

/// A resolver that consults [primary] first and [fallback] second.
///
/// The shape a pre-load needs: the shell's open documents stay authoritative
/// (they carry unsaved edits), and documents loaded only to satisfy a render
/// layer underneath them without being adopted into the workspace.
class WebworkLayeredDocuments implements WebworkDocumentResolver {
  final WebworkDocumentResolver primary;
  final WebworkDocumentResolver fallback;

  const WebworkLayeredDocuments(this.primary, this.fallback);

  @override
  WebworkDocument? documentAt(String locator) =>
      primary.documentAt(locator) ?? fallback.documentAt(locator);
}
