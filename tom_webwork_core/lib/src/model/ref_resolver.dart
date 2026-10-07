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

import 'package:meta/meta.dart';

import 'document.dart';
import 'errors.dart';
import 'locator.dart';
import 'ref.dart';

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
  /// not loaded, or when it is on another storage backend than [holder]
  /// ([crossBackendFrom]): such a reference never resolves, whatever is open.
  WebworkDocument? documentFrom(WebworkDocument holder, String locator) =>
      crossBackendFrom(holder, locator) != null
          ? null
          : documentAt(locatorFrom(holder, locator));

  /// Whether [locator], written in [holder], names another storage backend
  /// (D3 §2.2) — and if so, which.
  ///
  /// Null when the two share a backend **and** when this resolver cannot place
  /// [holder]: a holder with no locator has no backend to compare against, and
  /// its locators are then taken as written ([locatorFrom]).
  WebworkCrossBackendReference? crossBackendFrom(
    WebworkDocument holder,
    String locator,
  ) {
    final base = locatorOf(holder);
    return base == null
        ? null
        : webworkCrossBackendReference(holder: base, written: locator);
  }

  /// Why [ref], held by [holder], does not resolve — or null when it does.
  ///
  /// The one answer every renderer of an unresolved reference draws from, so
  /// the editor, the Explorer and the D5 §7 serialize visitor say the same
  /// thing about the same reference.
  WebworkUnresolvedReference? unresolvedFrom(
    WebworkDocument holder,
    WebworkRef ref,
  ) {
    if (ref.isInternal) {
      return holder.sections.containsKey(ref.sectionId)
          ? null
          : _absent(ref, holder);
    }
    final written = ref.documentLocator!;
    final crossing = crossBackendFrom(holder, written);
    if (crossing != null) {
      return WebworkUnresolvedReference(
        ref,
        WebworkUnresolvedReason.crossBackend,
        crossBackend: crossing,
      );
    }
    final locator = locatorFrom(holder, written);
    final document = documentAt(locator);
    if (document == null) {
      return WebworkUnresolvedReference(
        ref,
        WebworkUnresolvedReason.notLoaded,
        locator: locator,
      );
    }
    return document.sections.containsKey(ref.sectionId)
        ? null
        : _absent(ref, document, locator: locator);
  }

  /// Why [document] holds no section [ref] names: the part it is stored in
  /// could not be read (D33 §2.5, `WebworkDocument.partLoadErrors`), or there
  /// is no such section. Told apart because only one of the two is a broken
  /// reference an author can mend — the other is a file to fix.
  static WebworkUnresolvedReference _absent(
    WebworkRef ref,
    WebworkDocument document, {
    String? locator,
  }) {
    for (final error in document.partLoadErrors) {
      if (error.sectionId == ref.sectionId) {
        return WebworkUnresolvedReference(
          ref,
          WebworkUnresolvedReason.unreadablePart,
          locator: locator,
          partLoadError: error,
        );
      }
    }
    return WebworkUnresolvedReference(
      ref,
      WebworkUnresolvedReason.missingSection,
      locator: locator,
    );
  }
}

/// Why a `$ref` does not resolve.
enum WebworkUnresolvedReason {
  /// The reference names a document on another storage backend (D3 §2.2).
  /// It never resolves in 1.0, so loading cannot help.
  crossBackend,

  /// The document it names is not loaded. Loading it (D3 §2.4) may resolve
  /// it.
  notLoaded,

  /// The document is there and holds no such section: a broken reference,
  /// which only an author can mend.
  missingSection,

  /// The document is there and binds the section to a part that could not be
  /// read (D33 §2.5): the section exists in the container and is absent from
  /// the model. Neither loading nor authoring helps — the part has to be
  /// mended where it is stored, and the document reopened.
  unreadablePart,
}

/// A reference that does not resolve, with the reason.
class WebworkUnresolvedReference {
  final WebworkRef ref;
  final WebworkUnresolvedReason reason;

  /// The locator the resolver looked the document up under — set for
  /// [WebworkUnresolvedReason.notLoaded] (what to load) and for a missing
  /// section in another document.
  final String? locator;

  /// The crossing, for [WebworkUnresolvedReason.crossBackend].
  final WebworkCrossBackendReference? crossBackend;

  /// The load error, for [WebworkUnresolvedReason.unreadablePart]: the part,
  /// the line and the cause.
  final WebworkPartLoadError? partLoadError;

  const WebworkUnresolvedReference(
    this.ref,
    this.reason, {
    this.locator,
    this.crossBackend,
    this.partLoadError,
  });

  /// The placeholder text a renderer draws in the reference's place.
  String get label => switch (reason) {
        WebworkUnresolvedReason.crossBackend =>
          'reference to another storage backend: ${ref.encode()}',
        WebworkUnresolvedReason.notLoaded =>
          'reference to an unopened document: ${ref.encode()}',
        WebworkUnresolvedReason.missingSection =>
          'unresolved reference: ${ref.encode()}',
        WebworkUnresolvedReason.unreadablePart =>
          'section could not be read: ${ref.encode()}',
      };

  /// The reason in a sentence, for a tooltip or a warning.
  String get message => switch (reason) {
        WebworkUnresolvedReason.crossBackend => crossBackend!.message,
        WebworkUnresolvedReason.notLoaded =>
          'Reference ${ref.encode()} points into "${ref.documentLocator}", '
              'which is not loaded; its content was not included.',
        WebworkUnresolvedReason.missingSection =>
          'Unresolved reference ${ref.encode()}',
        WebworkUnresolvedReason.unreadablePart =>
          'Section ${ref.encode()} could not be read — '
              '${partLoadError!.message}. Fix the part where it is stored '
              'and reopen the document.',
      };

  @override
  String toString() => 'WebworkUnresolvedReference(${reason.name}, $label)';
}

/// A resolver over documents that are already in hand, keyed by locator.
///
/// Holds the map by reference rather than copying it, so a shell can hand over
/// its live open-document map and have a later-opened document resolve without
/// rebuilding anything.
@visibleForTesting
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

/// A resolver that **withholds** the documents [admits] refuses — D13 §4.2's
/// context resolver.
///
/// A document whose effective AI state is off contributes nothing to a prompt,
/// and that has to hold for every path by which the walk can reach it: a child
/// reference, an embed, and equally a projection that resolves on its own (a
/// sheet whose formula reads another document's cell). Refusing at the
/// resolver covers all three, because every one of them asks this port.
///
/// To everything that only resolves, a withheld document looks **not loaded**.
/// The D5 §7 visitor asks [withholds] before it says so, and renders such a
/// reference as nothing at all rather than as a "not loaded" marker: a marker
/// would tell the model that something is missing which loading could supply,
/// and loading cannot — the document said no. The visitor lists the section it
/// left out instead ([WebworkSerializedStream.excludedSectionIds]).
final class WebworkWithholdingResolver implements WebworkDocumentResolver {
  /// The resolver whose documents are filtered.
  final WebworkDocumentResolver inner;

  /// Whether [document], loaded under [locator], may be read. Asked on every
  /// lookup, never cached: a document's opt-out can change between two walks.
  /// [locator] is null for a document this resolver cannot place.
  final bool Function(WebworkDocument document, String? locator) admits;

  const WebworkWithholdingResolver(this.inner, {required this.admits});

  @override
  WebworkDocument? documentAt(String locator) {
    final document = inner.documentAt(locator);
    if (document == null) return null;
    return admits(document, locator) ? document : null;
  }

  @override
  String? locatorOf(WebworkDocument document) => inner.locatorOf(document);

  /// Whether [locator] names a document that is loaded and refused — as
  /// opposed to one that is simply not loaded.
  bool withholds(String locator) {
    final document = inner.documentAt(locator);
    return document != null && !admits(document, locator);
  }

  /// Whether [document] itself is refused. A document this resolver cannot
  /// place is asked about with a null locator, which [admits] answers for the
  /// document alone.
  bool withholdsDocument(WebworkDocument document) =>
      !admits(document, inner.locatorOf(document));
}
