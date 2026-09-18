/// Loading the documents a render reaches for, before it renders.
///
/// D5 §7 requires the serialize visitor to be **pure and synchronous** and in
/// the same breath calls for "lazy ref resolution". The two only fit together
/// if loading happens *outside* the walk — which leaves one question: what does
/// the walk need? Nobody can answer it in advance, because the answer is the
/// transitive closure of the ref graph and computing that means walking it.
///
/// So the walk answers it. A render reports the locators it could not see
/// (`unloadedDocuments`), the caller loads them, and the render runs again.
/// Each pass either loads something new or stops, so the loop converges on the
/// closure without anyone enumerating it and **without a second walk** — which
/// seam S10 would forbid anyway, and which would be a second answer to the
/// question the first walk already answers.
library;

import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import '../keys/key_prompt.dart';
import '../shell/app_state.dart';

/// The outcome of growing a resolver until a render stops asking.
class WebworkReferenceLoad {
  /// What to render with: the open documents, layered over anything loaded
  /// only to satisfy this render.
  final WebworkDocumentResolver resolver;

  /// Locators a render asked for that could not be loaded — a missing file, a
  /// refused key, a backend that is offline.
  ///
  /// Distinct from a reference that is simply *broken*: that one never reaches
  /// this list, because the document it names loaded fine and the section is
  /// not in it. One is a document problem the user may be able to fix; the
  /// other is a document problem only an author can.
  final List<String> unavailable;

  /// Documents loaded for this render and not adopted into the workspace.
  final Map<String, WebworkDocument> loaded;

  const WebworkReferenceLoad({
    required this.resolver,
    required this.unavailable,
    required this.loaded,
  });
}

/// Runs [probe] with a growing resolver until it reports nothing more.
///
/// [probe] is the render itself — called with a candidate resolver, returning
/// the locators it could not see. It must be **pure**, which the §7 entry
/// points are; it is run once per pass and its output is discarded, so the
/// final render is a separate call with the resolver this returns.
///
/// The documents loaded here are deliberately **not** opened into the
/// workspace: printing a document that embeds a chapter from another one should
/// not leave that other one sitting in the user's tab bar afterwards.
Future<WebworkReferenceLoad> webworkLoadReferencedDocuments(
  BuildContext context, {
  required Set<String> Function(WebworkDocumentResolver resolver) probe,
}) async {
  final app = WebworkAppState.of(context);
  final loaded = <String, WebworkDocument>{};
  final unavailable = <String>[];
  // Every locator is tried **once**. Without this the loop would re-ask for a
  // document whose load just failed, forever — the probe has no way to know a
  // load was attempted, only that the document still is not there.
  final attempted = <String>{};

  var resolver = WebworkLayeredDocuments(
    app.workspace.resolver,
    WebworkOpenDocuments(loaded),
  );

  while (true) {
    final wanted = probe(resolver).difference(attempted);
    if (wanted.isEmpty) break;
    for (final locator in wanted) {
      attempted.add(locator);
      if (!context.mounted) {
        return WebworkReferenceLoad(
          resolver: resolver,
          unavailable: unavailable,
          loaded: loaded,
        );
      }
      final document = await _load(context, locator);
      if (document == null) {
        unavailable.add(locator);
        continue;
      }
      loaded[locator] = document;
    }
    resolver = WebworkLayeredDocuments(
      app.workspace.resolver,
      WebworkOpenDocuments(loaded),
    );
  }

  return WebworkReferenceLoad(
    resolver: resolver,
    unavailable: unavailable,
    loaded: loaded,
  );
}

/// Opens one referenced document, through the P8 key flow.
///
/// The key flow is not optional here even though this is a background load: a
/// referenced document may be an encrypted container, and asking for its key is
/// the only way to include its content. A user who declines gets the reference
/// reported as unavailable, which is the truthful outcome — not a silent gap.
Future<WebworkDocument?> _load(BuildContext context, String locator) async {
  final app = WebworkAppState.of(context);
  try {
    final open = await withWebworkKeyFlow(
      context,
      locator,
      () => app.lifecycle.open(locator),
    );
    return open?.document;
  } on Object {
    // Any failure is the same fact to the caller: this reference's document
    // could not be read. Which backend refused, and why, is the key flow's and
    // the storage layer's to report through their own surfaces.
    return null;
  }
}
