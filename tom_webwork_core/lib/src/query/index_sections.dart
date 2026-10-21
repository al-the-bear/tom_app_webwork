/// Webwork's instances of the one index contract — **seam S5**.
///
/// The contract itself — [TomIndex], its one [TomIndexQuery.query] and the
/// [TomIndexEntry] it holds — is `tom_core_query`'s. The todo, event and
/// backlink aggregations are instances of it, and a D8 §5.2 `match:` condition
/// reaches an instance lowered, `index.query(condition.lower(today: today))`,
/// so the grammar is evaluated over [TomIndex.valueOf] (seams S5 and S6 are one
/// mechanism). An instance is built through a `build` factory over the sections
/// and the folder's annotation store; a constructor is not inherited, so the
/// package audit checks that each instance declares one.
///
/// What is Webwork's is where an entry came from ([WebworkIndexSource], carried
/// as [TomIndexEntry.origin]) and the two properties every entry has whatever
/// its payload is ([WebworkIndexSections]). An entry's [TomIndexEntry.ownerId]
/// is a section id: for a [WebworkIndexSource.section] entry the section whose
/// body holds the payload, for a [WebworkIndexSource.collaboration] entry the
/// section the annotation is anchored on.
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

import 'package:tom_core_query/tom_core_query.dart';

import '../categories/category_resolver.dart';
import '../model/board.dart';
import '../model/document.dart';
import '../model/password_exclusion.dart';
import '../model/section.dart';

/// Where an index entry came from, carried as [TomIndexEntry.origin].
enum WebworkIndexSource {
  /// Stored in a section's own body.
  section,

  /// Anchored on a section, in the folder's D11 collaboration file.
  collaboration,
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
      return const WebworkCategoryResolver().apply(
        section.categories,
        const {},
      );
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
