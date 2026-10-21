import 'package:tom_core_query/tom_core_query.dart';

import 'dart:async';

import 'package:meta/meta.dart';

import '../categories/category_resolver.dart';
import '../model/change_event.dart';
import '../model/document.dart';
import '../model/section.dart';
import 'section_text.dart';

/// One index entry per section (spec_core_model §5.1).
class WebworkSearchEntry {
  /// Locator of the document this section belongs to (the key passed to
  /// [WebworkSearch.addDocument]).
  final String documentLocator;
  final String sectionId;
  final String headline;
  final WebworkSectionType type;

  /// The stored, verbatim category list.
  final List<String> categoriesVerbatim;

  /// The effective category set resolved for the section's primary path.
  final Set<String> categoriesEffective;

  /// Extracted plain body text (§5.2).
  final String text;

  WebworkSearchEntry({
    required this.documentLocator,
    required this.sectionId,
    required this.headline,
    required this.type,
    required this.categoriesVerbatim,
    required this.categoriesEffective,
    required this.text,
  });
}

/// A search query (spec_core_model §5.3).
class WebworkSearchQuery {
  /// Free-text terms; matched case-insensitively as tokens over
  /// `headline` + `text`. All tokens must match (AND semantics).
  final String? text;

  /// Restrict to a single section type.
  final WebworkSectionType? type;

  /// Restrict to a category and its descendants (hierarchy-expanding, §3.2),
  /// matched against `categoriesEffective`.
  final String? category;

  /// Restrict to these document locators; `null` = all open documents.
  final Set<String>? scopeLocators;

  const WebworkSearchQuery({
    this.text,
    this.type,
    this.category,
    this.scopeLocators,
  });
}

/// In-memory full-text + category search over the open documents
/// (spec_core_model §5). The index is not persisted in 1.0; it is built and
/// updated incrementally via [addDocument]/[removeDocument]/[reindexSection]/
/// [removeSection].
///
/// [follow] binds those primitives to a document's §8.2 change stream, which is
/// how the shell holds a live index: the index becomes a function of the stream
/// rather than of a rebuild schedule, so an edit, an undo, a script run and a
/// merge all converge it the same way.
class WebworkSearch {
  final WebworkCategoryResolver _resolver;
  final Map<WebworkSectionType, WebworkSectionTextExtractor> _extractors;

  /// Entries keyed by `documentLocator` → `sectionId`.
  final Map<String, Map<String, WebworkSearchEntry>> _byDocument = {};

  WebworkSearch({
    WebworkCategoryResolver resolver = const WebworkCategoryResolver(),
    Map<WebworkSectionType, WebworkSectionTextExtractor>? extractors,
  })  : _resolver = resolver,
        _extractors = {
          ...webworkDefaultSectionTextExtractors(),
          ...?extractors,
        };

  /// All current index entries, in no particular order.
  Iterable<WebworkSearchEntry> get entries =>
      _byDocument.values.expand((byId) => byId.values);

  /// Indexes (or re-indexes) every section of [document] under [locator].
  /// Effective categories are resolved for each section's primary path.
  void addDocument(
    String locator,
    WebworkDocument document, {
    Set<String> documentDefaults = const {},
  }) {
    final effectiveByPath = _resolver.effectiveByPrimaryPath(
      document,
      documentDefaults: documentDefaults,
    );
    final byId = <String, WebworkSearchEntry>{};
    for (final section in document.sections.values) {
      byId[section.id] = _entryFor(
        locator,
        section,
        effectiveByPath[section.id] ?? const {},
      );
    }
    _byDocument[locator] = byId;
  }

  /// Removes all entries for [locator].
  void removeDocument(String locator) => _byDocument.remove(locator);

  /// Re-indexes a single [section] under [locator] (incremental update). The
  /// caller provides the section's resolved effective categories; when omitted
  /// the verbatim list is resolved at root context (no inheritance).
  @visibleForTesting
  void reindexSection(
    String locator,
    WebworkSection section, {
    Set<String>? effectiveCategories,
  }) {
    final byId = _byDocument.putIfAbsent(locator, () => {});
    byId[section.id] = _entryFor(
      locator,
      section,
      effectiveCategories ??
          _resolver.apply(section.categories, const {}),
    );
  }

  /// Removes a single section entry.
  @visibleForTesting
  void removeSection(String locator, String sectionId) {
    _byDocument[locator]?.remove(sectionId);
  }

  // ── §8.2 subscription ───────────────────────────────────────────────────

  /// Indexes [document] under [locator] and then keeps the index current from
  /// the §8.2 change stream, returning the subscription to cancel on close.
  ///
  /// This is what the D2 §5 index being *incremental* is for. Without it every
  /// consumer that wants a live index has to re-run [addDocument] on a timer or
  /// after each edit, which is a rebuild wearing an update's clothes: it costs
  /// the whole document per keystroke and it is wrong in between. With it the
  /// index is a function of the stream, so a script run, a merge and a human
  /// edit converge it identically — which is the property §8.2 exists to give.
  ///
  /// The initial [addDocument] is part of `follow` rather than the caller's job
  /// because the two must not be separable: a subscription opened *after* the
  /// initial index would miss every event in between, and one opened before it
  /// would have its work overwritten by the full index that followed.
  ///
  /// [documentDefaults] are the §3 root-context categories, and they are held
  /// for the life of the subscription — the sweep below re-resolves inheritance
  /// against them, so a caller that changes them re-`follow`s.
  StreamSubscription<WebworkChangeEvent> follow(
    String locator,
    WebworkDocument document, {
    Set<String> documentDefaults = const {},
  }) {
    addDocument(locator, document, documentDefaults: documentDefaults);
    return document.changes.listen(
      (event) => _applyEvent(locator, document, documentDefaults, event),
    );
  }

  /// Folds one §8.2 event into the index.
  ///
  /// The two document-scoped kinds are skipped on the event's own authority
  /// ([WebworkChangeEvent.isSectionScoped]): preferences hold no indexed text
  /// and a §8.4 conflict record is the document's memory of a merge, not
  /// content.
  void _applyEvent(
    String locator,
    WebworkDocument document,
    Set<String> documentDefaults,
    WebworkChangeEvent event,
  ) {
    if (!event.isSectionScoped) return;
    final id = event.sectionId;
    if (id == null) return;

    final section = document.sections[id];
    if (section == null) {
      // `removed`, or a kind whose section has since gone. Detaching a section
      // can orphan its subtree, and an orphan resolves at root context (§3), so
      // the sweep is not optional here.
      removeSection(locator, id);
      _sweepInheritance(locator, document, documentDefaults);
      return;
    }

    if (event.kind == WebworkChangeKind.contentChanged) {
      // A body edit is the one section-scoped kind that provably cannot move a
      // descendant's effective set: §3 inheritance reads `categories` and the
      // child graph, neither of which lives in `content`. So this is the hot
      // path — one extraction, no walk — and it is the shape of the events a
      // typing user actually produces.
      final entry = _byDocument[locator]?[id];
      reindexSection(
        locator,
        section,
        effectiveCategories: entry?.categoriesEffective ??
            _resolver.apply(section.categories, documentDefaults),
      );
      return;
    }

    // `added`, `metaChanged` and `childrenChanged` can each move inheritance —
    // a category list, a re-parenting, a new subtree — and the event says only
    // *which section* changed, not which field. Re-resolving is one walk of the
    // section map; re-extracting body text for a subtree that did not move
    // would cost far more, so the sweep re-indexes only what actually shifted.
    _sweepInheritance(locator, document, documentDefaults, always: {id});
  }

  /// Re-resolves §3 inheritance for the whole document and re-indexes every
  /// section whose effective set moved, plus [always].
  ///
  /// "Whose effective set moved" is the point: this is not [addDocument] under
  /// another name. Resolution is one pre-order walk; the expensive half — the
  /// per-type text extraction in [_entryFor] — runs only for sections that
  /// genuinely changed, which for the common case (one section re-categorized)
  /// is that section and its descendants rather than the document.
  void _sweepInheritance(
    String locator,
    WebworkDocument document,
    Set<String> documentDefaults, {
    Set<String> always = const {},
  }) {
    final effective = _resolver.effectiveByPrimaryPath(
      document,
      documentDefaults: documentDefaults,
    );
    final byId = _byDocument.putIfAbsent(locator, () => {});
    for (final section in document.sections.values) {
      final resolved = effective[section.id] ?? const <String>{};
      final entry = byId[section.id];
      final unchanged = entry != null &&
          !always.contains(section.id) &&
          _sameSet(entry.categoriesEffective, resolved);
      if (unchanged) continue;
      reindexSection(locator, section, effectiveCategories: resolved);
    }
    // A section can leave the map without its own `removed` event reaching us —
    // an `adoptSection` replacing a load, say. Reconciling here keeps the index
    // a function of the document rather than of the event sequence alone.
    byId.removeWhere((id, _) => !document.sections.containsKey(id));
  }

  static bool _sameSet(Set<String> a, Set<String> b) =>
      a.length == b.length && a.containsAll(b);

  WebworkSearchEntry _entryFor(
    String locator,
    WebworkSection section,
    Set<String> effective,
  ) {
    final extractor = _extractors[section.type];
    return WebworkSearchEntry(
      documentLocator: locator,
      sectionId: section.id,
      headline: section.headline,
      type: section.type,
      categoriesVerbatim: List.unmodifiable(section.categories),
      categoriesEffective: Set.unmodifiable(effective),
      text: extractor == null ? '' : extractor(section),
    );
  }

  /// Runs [query] over the index, returning entries ordered by simple relevance
  /// (headline hits before body-only hits).
  List<WebworkSearchEntry> query(WebworkSearchQuery query) {
    final tokens = _tokenize(query.text ?? '');
    final scored = <_ScoredEntry>[];

    for (final entry in entries) {
      if (query.scopeLocators != null &&
          !query.scopeLocators!.contains(entry.documentLocator)) {
        continue;
      }
      if (query.type != null && entry.type != query.type) continue;
      if (query.category != null &&
          !_matchesCategory(entry.categoriesEffective, query.category!)) {
        continue;
      }

      final score = _textScore(entry, tokens);
      if (score == null) continue;
      scored.add(_ScoredEntry(entry, score));
    }

    scored.sort((a, b) => b.score.compareTo(a.score));
    return [for (final s in scored) s.entry];
  }

  /// A category filter matches a section whose effective set contains the
  /// queried category **or any descendant** of it (`docs` matches `docs/api`).
  bool _matchesCategory(Set<String> effective, String category) =>
      effective.any((c) => tomCoversPath(category, c));

  /// Returns a relevance score, or `null` when the entry does not match all
  /// text tokens. Score 2 = every token present in the headline; 1 = all
  /// tokens present across headline+body (at least one body-only). Empty query
  /// text matches everything with score 0.
  int? _textScore(WebworkSearchEntry entry, List<String> tokens) {
    if (tokens.isEmpty) return 0;
    final headline = entry.headline.toLowerCase();
    final body = entry.text.toLowerCase();
    var allInHeadline = true;
    for (final token in tokens) {
      final inHeadline = headline.contains(token);
      final inBody = body.contains(token);
      if (!inHeadline && !inBody) return null;
      if (!inHeadline) allInHeadline = false;
    }
    return allInHeadline ? 2 : 1;
  }

  List<String> _tokenize(String text) => text
      .toLowerCase()
      .split(RegExp(r'\s+'))
      .where((t) => t.isNotEmpty)
      .toList();
}

class _ScoredEntry {
  final WebworkSearchEntry entry;
  final int score;
  const _ScoredEntry(this.entry, this.score);
}
