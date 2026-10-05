/// The one cross-cutting index contract — **seam S5**.
///
/// A cross-cutting index answers the same three questions whatever it holds:
/// what is there (`build`), which of it satisfies a condition (`query`), and
/// what is the value of a property of one entry (`valueOf`). The todo and the
/// event aggregations are **instances** of this contract and not two classes
/// that resemble each other, because a later specification dissolves them
/// into one dataset index: with a contract that is one implementation swapped
/// under the call sites, and without one it is a rewrite of every consumer at
/// once, since the surfaces would have nothing in common to migrate through.
///
/// ## The three operations
///
/// * **`build`** is how an instance comes to exist: a `build` factory over the
///   sections and the folder's annotation store. It cannot be a member of an
///   interface — a constructor is not inherited — so it is part of the
///   contract by rule and the package audit checks that each instance
///   declares one.
/// * **[WebworkIndex.query]** takes the D8 §5.2 `match:` condition. That
///   grammar is already facet-agnostic and evaluated over a property lookup
///   (seam S6), so S5 and S6 are one mechanism: an index supplies the lookup
///   and the grammar does the rest. There is no query type per index.
/// * **[WebworkIndex.valueOf]** *is* that lookup. It answers **null** for a
///   property an entry has not set and for a key the instance does not carry,
///   alike. Unset fails every predicate, so a condition over a property an
///   index does not have matches nothing rather than throwing.
///
/// ## Password sections
///
/// **No instance answers anything for an entry of a password section** (D25
/// §11, seam S9): not its payload's properties, not the section facets. An
/// index is a projection like a print or a search, and a password section's
/// content is in no projection — a `match:` over an index is a way to read a
/// value back one predicate at a time. The question is asked through
/// [webworkWithholdsPasswordContent], in [WebworkIndexSections.answersFor],
/// which every instance consults before it answers.
library;

import '../categories/category_resolver.dart';
import '../model/board.dart';
import '../model/document.dart';
import '../model/password_exclusion.dart';
import '../model/section.dart';

/// Where an index entry came from.
enum WebworkIndexSource {
  /// Stored in a section's own body.
  section,

  /// Anchored on a section, in the folder's D11 collaboration file.
  collaboration,
}

/// One thing an index holds: a payload, and where it belongs.
///
/// For a [WebworkIndexSource.section] entry [sectionId] is the section whose
/// body holds the payload; for a [WebworkIndexSource.collaboration] entry it
/// is the section the annotation is anchored on.
class WebworkIndexEntry<T> {
  final T payload;

  /// The payload's own id. Carried here, because an entry has to be
  /// addressable without the index knowing what a payload is.
  final String id;

  final String sectionId;
  final WebworkIndexSource source;

  const WebworkIndexEntry({
    required this.payload,
    required this.id,
    required this.sectionId,
    required this.source,
  });

  @override
  bool operator ==(Object other) =>
      other is WebworkIndexEntry<T> &&
      other.payload == payload &&
      other.id == id &&
      other.sectionId == sectionId &&
      other.source == source;

  @override
  int get hashCode => Object.hash(payload, id, sectionId, source);

  @override
  String toString() => 'WebworkIndexEntry<$T>(${source.name} $sectionId $id)';
}

/// The contract. Implemented through [WebworkIndexQuery], which supplies
/// [query] so that there is one implementation of it.
abstract interface class WebworkIndex<T> {
  /// Everything the index holds, in the instance's own stated order.
  List<WebworkIndexEntry<T>> get entries;

  /// The value of property [key] for [entry], or null when it is unset or the
  /// instance carries no such property.
  ///
  /// A collection-valued property is returned as an [Iterable]. The keys an
  /// instance answers are listed by [properties].
  Object? valueOf(WebworkIndexEntry<T> entry, String key);

  /// The property keys [valueOf] answers for this instance.
  ///
  /// Stated, because an unknown key and an unset property are both null: this
  /// is what lets a caller tell a condition that cannot match from one that
  /// merely did not.
  Set<String> get properties;

  /// The entries [condition] accepts, in [entries] order.
  ///
  /// [today] anchors the relative `due` keywords; it is an argument and not
  /// the clock, so the same query on the same index gives the same answer.
  List<WebworkIndexEntry<T>> query(
    WebworkMatchCondition condition, {
    required DateTime today,
  });
}

/// [WebworkIndex.query], once, for every instance.
///
/// The condition is lowered by the grammar and evaluated over [valueOf]; an
/// instance contributes what its entries' properties are and nothing about
/// how a condition is decided.
mixin WebworkIndexQuery<T> implements WebworkIndex<T> {
  @override
  List<WebworkIndexEntry<T>> query(
    WebworkMatchCondition condition, {
    required DateTime today,
  }) {
    final lowered = condition.lower(today: today);
    return [
      for (final entry in entries)
        if (lowered.matches((key) => valueOf(entry, key))) entry,
    ];
  }
}

/// What an instance knows about the **sections** its entries belong to: the
/// two properties every entry has whatever its payload is.
///
/// Shared, so that `type` and `category` mean one thing in every index. The
/// effective categories are resolved per document and kept, because resolving
/// them walks the document and a query asks once per entry.
class WebworkIndexSections {
  /// The keys this answers, which are the D8 §5.2 section facets.
  static const properties = {
    WebworkMatchCondition.keyType,
    WebworkMatchCondition.keyCategory,
  };

  final List<WebworkSection> Function() _sections;
  final Map<WebworkDocument, Map<String, Set<String>>> _categories =
      Map.identity();

  WebworkIndexSections(this._sections);

  /// Forgets what was resolved. Called when the index converges, since a
  /// category is a section property and may have been what changed.
  void invalidate() => _categories.clear();

  /// Whether an instance may answer anything for an entry of [sectionId]:
  /// false for a password section (S9, through
  /// [webworkWithholdsPasswordContent]). A section the index was not built
  /// over is not known to be one, and answers.
  bool answersFor(String sectionId) {
    final section = _section(sectionId);
    return section == null || !webworkWithholdsPasswordContent(section);
  }

  /// `type` or `category` for [sectionId], or null — for any other key, for a
  /// section the index was not built over, and for a password section.
  Object? valueOf(String sectionId, String key) {
    if (!properties.contains(key)) return null;
    final section = _section(sectionId);
    if (section == null || webworkWithholdsPasswordContent(section)) {
      return null;
    }
    if (key == WebworkMatchCondition.keyType) return section.typeName;
    final document = section.document;
    // A section no document holds is its own root: §3.1's mode rules applied
    // to an empty inheritance, exactly what an orphan resolves to inside a
    // document. The stored list is not the answer — `+x` / `-y` are
    // operations, not category names.
    if (document == null) {
      return const WebworkCategoryResolver().apply(section.categories, const {});
    }
    final resolved = _categories.putIfAbsent(
      document,
      () => const WebworkCategoryResolver().effectiveByPrimaryPath(document),
    );
    return resolved[sectionId] ?? const <String>{};
  }

  WebworkSection? _section(String sectionId) =>
      _sections().where((s) => s.id == sectionId).firstOrNull;
}
