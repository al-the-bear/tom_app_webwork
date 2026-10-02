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
import 'locator.dart';

/// Answers "is this document loaded, and if so which is it".
///
/// Deliberately tiny and synchronous. A lazy source — a cache, a store, a
/// preloading shell — satisfies it by having already loaded what it can; it
/// never blocks inside a walk.
///
/// **Base-aware.** A reference records its document *relative to the document
/// that holds it* (format spec §4.1), so a locator on its own names nothing:
/// `../handbook.webwork` is a different file from every holder. A resolver
/// keys its documents by the locator each is loaded under, and the same key is
/// the base a reference read from that document is joined to. That is why the
/// port answers both directions — [documentAt] for a key, [locatorOf] for the
/// base — and why resolution goes through [WebworkReferenceResolution.documentFrom],
/// which takes the holding document, rather than through [documentAt] with a
/// locator as written.
abstract interface class WebworkDocumentResolver {
  /// The document loaded under [locator] — a key as this resolver holds it,
  /// not a locator as a reference writes it — or null when this build cannot
  /// see it.
  ///
  /// Null means **not loaded**, which is a different fact from "the section is
  /// not there" and is reported differently: a walk that hits it records the
  /// locator so a caller can load it and walk again.
  WebworkDocument? documentAt(String locator);

  /// The locator [document] is loaded under here, by identity, or null when it
  /// is not one of this resolver's documents.
  String? locatorOf(WebworkDocument document);
}

/// Resolving a locator **as written in a given document**.
extension WebworkReferenceResolution on WebworkDocumentResolver {
  /// The locator [locator], written in [holder], names: joined to the
  /// locator [holder] is loaded under (`webworkAbsoluteLocator`).
  ///
  /// A holder this resolver cannot place has no base, and its locator is then
  /// taken as written — the only reading left, and the one a resolver keyed by
  /// the same strings the references use (a test, a one-folder export) needs.
  String locatorFrom(WebworkDocument holder, String locator) {
    final base = locatorOf(holder);
    return base == null
        ? locator
        : webworkAbsoluteLocator(base: base, ref: locator);
  }

  /// The document [locator], written in [holder], names — or null when it is
  /// not loaded.
  WebworkDocument? documentFrom(WebworkDocument holder, String locator) =>
      documentAt(locatorFrom(holder, locator));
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

  @override
  String? locatorOf(WebworkDocument document) {
    for (final entry in documents.entries) {
      if (identical(entry.value, document)) return entry.key;
    }
    return null;
  }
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

  @override
  String? locatorOf(WebworkDocument document) => null;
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

  @override
  String? locatorOf(WebworkDocument document) =>
      primary.locatorOf(document) ?? fallback.locatorOf(document);
}
