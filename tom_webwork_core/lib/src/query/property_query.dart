/// The standalone, facet-agnostic condition evaluator behind the C4 board
/// (D8 §5.2) — **seam S6**.
///
/// Nothing in this file knows what a `status` or a `due` date is. It knows
/// *terms*: a property key, and a predicate over whatever value a lookup
/// function returns for that key. The board's facet vocabulary reaches it only
/// by **lowering** (`WebworkMatchCondition.lower`), which is derived and never
/// persisted — the same "keep the source form, lower for evaluation" split D34
/// uses for spreadsheet formulas.
///
/// That is what the seam demands, and it is not a formality: a later
/// specification promotes this grammar verbatim to a query language over
/// arbitrary typed properties, with the board as one renderer among several.
/// An evaluator that read `item.status` directly would have to be rewritten
/// rather than reused.
library;

/// Whether [candidate] is [wanted] or a descendant of it under the D2 §3.2
/// path-hierarchy rule: `docs` covers `docs/api`, but **not** `docsets`.
///
/// The rule is segment-aware, which is the whole of its content — that is why
/// it is a plain string function here rather than a method on the category
/// resolver. Both readers of the hierarchy (the board's `category:` facet and
/// the search index's category filter) share this one implementation.
bool webworkCoversPath(String wanted, String candidate) =>
    candidate == wanted || candidate.startsWith('$wanted/');

/// Resolves a property by key for one candidate. Returns null when unset.
///
/// A collection-valued property (a category set, a tag list) is returned as an
/// [Iterable]; [WebworkAnyOf] tests membership over it.
typedef WebworkPropertyLookup = Object? Function(String key);

/// A predicate over a single property value.
abstract class WebworkPropertyPredicate {
  const WebworkPropertyPredicate();

  /// Whether [value] — the result of a [WebworkPropertyLookup] — satisfies
  /// this predicate. A null [value] means the property is unset.
  bool test(Object? value);
}

/// Disjunction over a closed value list — the `[a, b]` form of the grammar.
///
/// A scalar property matches when it equals one of [values]; a collection
/// property matches when **any** member does. Comparison is over
/// `toString()`, so callers may hand back an enum wire name, a String, or a
/// Set of Strings without the evaluator learning their types.
class WebworkAnyOf extends WebworkPropertyPredicate {
  final List<String> values;

  /// Path-hierarchy expansion (D2 §3.2): `docs` matches `docs/api`.
  ///
  /// Segment-aware — `docs` must not match `docsets`.
  final bool hierarchical;

  const WebworkAnyOf(this.values, {this.hierarchical = false});

  @override
  bool test(Object? value) {
    if (value == null) return false;
    final candidates = value is Iterable
        ? value.map((v) => v.toString())
        : [value.toString()];
    for (final candidate in candidates) {
      for (final wanted in values) {
        if (hierarchical
            ? webworkCoversPath(wanted, candidate)
            : candidate == wanted) {
          return true;
        }
      }
    }
    return false;
  }
}

/// An inclusive date window. A null bound is open on that side.
///
/// An unset property is never inside a window — "has no date" is
/// [WebworkUnset], a different question.
class WebworkDateWindow extends WebworkPropertyPredicate {
  final DateTime? from;
  final DateTime? to;

  const WebworkDateWindow({this.from, this.to});

  @override
  bool test(Object? value) {
    if (value is! DateTime) return false;
    if (from != null && value.isBefore(from!)) return false;
    if (to != null && value.isAfter(to!)) return false;
    return true;
  }
}

/// The property is not set.
class WebworkUnset extends WebworkPropertyPredicate {
  const WebworkUnset();

  @override
  bool test(Object? value) => value == null;
}

/// One `key: predicate` pair of a query.
class WebworkQueryTerm {
  final String key;
  final WebworkPropertyPredicate predicate;

  const WebworkQueryTerm(this.key, this.predicate);
}

/// A conjunction of [WebworkQueryTerm]s.
///
/// A **list** rather than a map, because lowering may produce two terms on one
/// key: `due: overdue` becomes a past-window term on `due` *and* an
/// open-status term on `status`, which is how the grammar expresses "not in
/// the done group" without owning a negation operator.
class WebworkPropertyQuery {
  final List<WebworkQueryTerm> terms;

  const WebworkPropertyQuery(this.terms);

  /// An empty query matches everything — a column with `match: {}` is "every
  /// section in scope", not "nothing".
  bool matches(WebworkPropertyLookup lookup) {
    for (final term in terms) {
      if (!term.predicate.test(lookup(term.key))) return false;
    }
    return true;
  }
}
