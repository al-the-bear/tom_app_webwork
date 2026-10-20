/// D3 §2.4 — documents loaded because a reference reached for them.
///
/// Opening a document loads its own sections; a document it references is
/// loaded **lazily**, when the reference is first rendered (the §3.7 section
/// frame) or expanded (the Explorer), and the shell **prefetches** the
/// documents one hop away in the background after an open, so the first
/// expansion is usually instant.
///
/// **Decision: a referenced document is held hidden.** It joins the resolver —
/// every `$ref` into it resolves — and not the open set: it adds no tab, no
/// Explorer tree of its own, no sync unit, no search entries, and no undo
/// history. The user opened one document; a background read that put three
/// more in the tab bar, or in front of the sync loop's request budget, would be
/// the shell acting on a guess. A document the user then opens explicitly is
/// read afresh through the ordinary open path and the hidden copy is dropped,
/// so there is never a second model of one open container. Content reached
/// through a reference is shown read-only in the frame and is edited in its own
/// tab (D6 §3.3), which is what the hidden copy needs no undo history for.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import '../keys/key_prompt.dart';

/// The hidden set: documents loaded for references, and the loads in flight.
///
/// A [WebworkDocumentResolver] over what it holds, so the shell layers it under
/// the open set and every reader of a `$ref` sees both.
class WebworkReferencedDocuments extends ChangeNotifier
    implements WebworkDocumentResolver {
  /// Reads a document through the lifecycle's open path — the same store,
  /// codecs and cache as an explicit open.
  final Future<WebworkOpenDocument> Function(String locator) open;

  WebworkReferencedDocuments({required this.open});

  final Map<String, WebworkDocument> _documents = {};
  final Map<String, Future<WebworkDocument?>> _inFlight = {};
  final Map<String, String> _failures = {};

  /// The hidden documents by locator.
  Map<String, WebworkDocument> get documents => Map.unmodifiable(_documents);

  @override
  WebworkDocument? documentAt(String locator) => _documents[locator];

  @override
  String? locatorOf(WebworkDocument document) {
    for (final entry in _documents.entries) {
      if (identical(entry.value, document)) return entry.key;
    }
    return null;
  }

  /// Whether [locator] is being read right now.
  bool isLoading(String locator) => _inFlight.containsKey(locator);

  /// Why the last **lazy** load of [locator] failed, or null. A prefetch
  /// failure records nothing (§2.4: it is silent, and the reference simply
  /// resolves lazily later).
  String? failureFor(String locator) => _failures[locator];

  /// Loads [locator] for a reference being rendered or expanded, through the
  /// lifecycle's open path and the P8 key flow raised from [context].
  ///
  /// One read per locator at a time: a frame that draws the same reference
  /// twice, or a frame and the Explorer at once, share it. A declined key
  /// prompt or a storage failure is recorded ([failureFor]) so the frame can
  /// say the document is unavailable instead of asking again on every build.
  Future<WebworkDocument?> load(BuildContext context, String locator) {
    final held = _documents[locator];
    if (held != null) return Future.value(held);
    final pending = _inFlight[locator];
    if (pending != null) return pending;
    final read = _inFlight[locator] = _read(locator, () async {
      final opened = await withWebworkKeyFlow(
        context,
        locator,
        () => open(locator),
      );
      if (opened == null) throw const _Declined();
      return opened.document;
    }, record: true);
    notifyListeners();
    return read;
  }

  /// Forgets a failed lazy load of [locator], so the next render tries again.
  void retry(String locator) {
    if (_failures.remove(locator) != null) notifyListeners();
  }

  /// Background-loads the documents [document], open under [holder], refers
  /// to **directly** (§2.4: not transitively), skipping those [isOpen] says
  /// the workspace holds, those already here, and references across storage
  /// backends (D3 §2.2), which never resolve.
  ///
  /// **No key prompt.** A dialog for a document the user did not ask for is
  /// not a background load; an encrypted document that no configured key
  /// opens is simply not prefetched, and the frame asks for its key when the
  /// reference is first drawn. Every failure is silent.
  Future<void> prefetch(
    String holder,
    WebworkDocument document, {
    required bool Function(String locator) isOpen,
  }) async {
    final wanted = <String>{};
    for (final section in document.sections.values) {
      for (final ref in webworkOutgoingRefs(section)) {
        final written = ref.documentLocator;
        if (written == null) continue;
        if (webworkCrossBackendReference(holder: holder, written: written) !=
            null) {
          continue;
        }
        final locator = webworkAbsoluteLocator(base: holder, ref: written);
        if (locator == holder || isOpen(locator)) continue;
        if (_documents.containsKey(locator) ||
            _inFlight.containsKey(locator)) {
          continue;
        }
        wanted.add(locator);
      }
    }
    if (wanted.isEmpty) return;
    final reads = [
      for (final locator in wanted)
        _inFlight[locator] = _read(
          locator,
          () async => (await open(locator)).document,
          record: false,
        ),
    ];
    notifyListeners();
    await Future.wait(reads);
  }

  /// Drops the hidden copy of each of [locators] — called when the workspace
  /// opens one explicitly, which reads it afresh.
  void releaseOpened(Iterable<String> locators) {
    var changed = false;
    for (final locator in locators) {
      changed = _documents.remove(locator) != null || changed;
      changed = _failures.remove(locator) != null || changed;
    }
    if (changed) notifyListeners();
  }

  Future<WebworkDocument?> _read(
    String locator,
    Future<WebworkDocument> Function() read, {
    required bool record,
  }) async {
    try {
      final document = await read();
      _documents[locator] = document;
      _failures.remove(locator);
      return document;
    } on Object catch (error) {
      // Any failure is one fact to a reference: its document could not be
      // read. Which backend refused, and why, is the storage layer's to
      // report; the frame names it as unavailable.
      if (record) _failures[locator] = _describe(error);
      return null;
    } finally {
      unawaited(_inFlight.remove(locator));
      if (!_disposed) notifyListeners();
    }
  }

  static String _describe(Object error) => switch (error) {
        _Declined() => 'no key was supplied',
        TomStorageException(:final message) => message,
        _ => '$error',
      };

  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

class _Declined implements Exception {
  const _Declined();
}
