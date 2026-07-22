import '../categories/category_resolver.dart';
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
          ...defaultSectionTextExtractors(),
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
  void removeSection(String locator, String sectionId) {
    _byDocument[locator]?.remove(sectionId);
  }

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
  bool _matchesCategory(Set<String> effective, String category) {
    for (final c in effective) {
      if (c == category || c.startsWith('$category/')) return true;
    }
    return false;
  }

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
