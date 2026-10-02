import 'package:uuid/uuid.dart';

import '../categories/category_resolver.dart';
import '../model/board.dart';
import '../model/board_projection.dart';
import '../model/document.dart';
import '../model/password_exclusion.dart';
import '../model/ref.dart';
import '../model/section.dart';
import '../ops/instantiate.dart';
import '../ops/sheet_structure.dart';
import 'content_views.dart';
import 'dom_command.dart';

/// Where a DOM write goes (D32 §3.1).
///
/// Two implementations exist because a run happens in a worker isolate: the
/// owner applies straight onto the real document, the worker applies onto its
/// replica *and* forwards. Both route through [webworkApplyDomCommand], so
/// there is exactly one place a script write becomes a §2.3 mutation.
abstract interface class WebworkDomSink {
  /// Applies one write. Throws [WebworkDomBudgetException] once the run has
  /// spent its mutation budget.
  void apply(WebworkDomCommand command);

  /// How many writes have been applied — the §6.2 mutation budget's meter and
  /// the `mutationCount` a [ScriptRunRecord] reports.
  int get mutationCount;
}

/// Raised when a run exceeds its §6.2 mutation budget.
///
/// It is a throw rather than a silent stop because a partially-applied run must
/// roll back, and the only thing that triggers a rollback is an exception
/// escaping the group body.
class WebworkDomBudgetException implements Exception {
  final int budget;

  const WebworkDomBudgetException(this.budget);

  @override
  String toString() =>
      'WebworkDomBudgetException: the run exceeded its budget of $budget '
      'document mutations.';
}

/// Raised when a script asks the DOM for something the document does not have.
class WebworkDomException implements Exception {
  final String message;

  const WebworkDomException(this.message);

  @override
  String toString() => 'WebworkDomException: $message';
}

/// The owner-side sink: applies each command to [document] through §2.3.
class WebworkLocalDomSink implements WebworkDomSink {
  final WebworkDocument document;
  final int budget;

  /// Where [document] is loaded, when known — what a cross-backend child slot
  /// is refused against (D3 §2.2, [webworkApplyDomCommand]).
  final String? documentLocator;

  WebworkLocalDomSink(this.document,
      {this.budget = 100000, this.documentLocator});

  @override
  int get mutationCount => _count;
  int _count = 0;

  /// The D7 §6 row/column operations applied, in order.
  ///
  /// A run's world is one document, so what a shift moves outside it — sheets
  /// in other open documents, the folder's annotation anchors — is left for
  /// the owner of those stores, which reads this.
  List<WebworkSheetShiftRecord> get sheetShifts =>
      List.unmodifiable(_sheetShifts);
  final List<WebworkSheetShiftRecord> _sheetShifts = [];

  @override
  void apply(WebworkDomCommand command) {
    if (_count >= budget) throw WebworkDomBudgetException(budget);
    _count++;
    webworkApplyDomCommand(document, command,
        documentLocator: documentLocator);
    if (command.kind == WebworkDomCommandKind.restructureSheet) {
      _sheetShifts.add(WebworkSheetShiftRecord(
        command.args['id']! as String,
        WebworkSheetShift.fromMap(
          Map<String, Object?>.from(command.args['shift']! as Map),
        ),
      ));
    }
  }
}

/// The worker-side sink: applies to the replica so the script reads back its
/// own writes, and hands the command to [onCommand] for the owner to apply.
///
/// The forward is deliberately fire-and-forget. There is no synchronous
/// cross-isolate call in Dart and `D4rt.execute` is synchronous, so a blocking
/// round trip per write cannot exist. Ordering is what actually matters, and a
/// `SendPort` preserves it — so the owner replays the writes in the order the
/// script made them, which is what D2 §8.2 promises about the change stream.
class WebworkReplicaDomSink implements WebworkDomSink {
  final WebworkDocument replica;
  final void Function(WebworkDomCommand command) onCommand;
  final int budget;

  /// Where the document the replica copies is loaded, when known — see
  /// [WebworkLocalDomSink.documentLocator].
  final String? documentLocator;

  WebworkReplicaDomSink(
    this.replica,
    this.onCommand, {
    this.budget = 100000,
    this.documentLocator,
  });

  @override
  int get mutationCount => _count;
  int _count = 0;

  @override
  void apply(WebworkDomCommand command) {
    if (_count >= budget) throw WebworkDomBudgetException(budget);
    // Apply first: a command the replica rejects (a missing parent, an id that
    // is already taken) must not reach the owner, or the two would diverge and
    // the owner's rollback would be undoing a write the script never made.
    webworkApplyDomCommand(replica, command,
        documentLocator: documentLocator);
    _count++;
    onCommand(command);
  }
}

/// The document object model a script sees (D32 §2).
///
/// A façade, never a second model: it reads the live [WebworkDocument] and
/// writes by emitting [WebworkDomCommand]s onto a [WebworkDomSink] (seam S27).
/// It holds no state of its own beyond those two references, so a handle can
/// never go stale in a way the document has not.
class WebworkDom {
  final WebworkDocumentHandle document;

  WebworkDom(WebworkDocument document, WebworkDomSink sink)
      : document = WebworkDocumentHandle(document, sink);

  WebworkDom._scoped(WebworkDocument document, WebworkDomSink sink)
      : document = WebworkDocumentHandle(
          document,
          WebworkScopedDomSink(document, sink),
          const WebworkDomScope(),
        );

  /// The sink's meter, which is what a run record reports.
  int get mutationCount => document._sink.mutationCount;
}

/// The D35 §4 scope-bound proxy (seam S31): the **only** handle that may be
/// injected into an agent tool call or an agent-initiated script run.
///
/// A section whose content is withheld (the S9 predicate — a password
/// section) is **structurally absent** from it: not enumerated, not
/// addressable, never returned by `find`, present in a parent's `children`
/// only as a contentless [WebworkChildSlot.isOpaque] slot that keeps its
/// index, and not writable. Its writes pass through a [WebworkScopedDomSink],
/// which also refuses any write whose transitive effect reaches an absent
/// section.
///
/// A type of its own, so a consumer that must only ever hold the proxy —
/// `WebworkAgentDocument` — can say so in its signature rather than trusting
/// every caller.
final class WebworkScopedDom extends WebworkDom {
  WebworkScopedDom(super.document, super.sink) : super._scoped();
}

/// Which sections a scoped handle leaves out (D35 §4.1).
///
/// It asks the one S9 predicate and holds no type test of its own (§4.5).
class WebworkDomScope {
  const WebworkDomScope();

  /// Whether [section] is absent from the handle. The root never is — a
  /// document's root is the handle's own starting point, and the format never
  /// lets a password section be one.
  bool hides(WebworkSection section) =>
      section.id != section.document?.rootId &&
      webworkWithholdsPasswordContent(section);

  /// Whether every section reachable from [section] through internal child
  /// slots — [section] itself included — is present in the handle.
  bool subtreeVisible(WebworkSection section) {
    final document = section.document;
    final seen = <String>{};
    bool walk(WebworkSection s) {
      if (!seen.add(s.id)) return true;
      if (hides(s)) return false;
      for (final child in s.children) {
        if (!child.ref.isInternal) continue;
        final target = document?.sections[child.ref.sectionId];
        if (target != null && !walk(target)) return false;
      }
      return true;
    }

    return walk(section);
  }
}

/// §2.2 — the document handle.
class WebworkDocumentHandle {
  final WebworkDocument _document;
  final WebworkDomSink _sink;
  final WebworkDomScope? _scope;

  WebworkDocumentHandle(this._document, this._sink, [this._scope]);

  String get rootId => _document.rootId;

  WebworkSectionHandle get root =>
      WebworkSectionHandle(_document.root, _sink, _scope);

  bool _present(WebworkSection section) => !(_scope?.hides(section) ?? false);

  /// Every section in the document, in no particular order.
  List<WebworkSectionHandle> get sections => [
        for (final section in _document.sections.values)
          if (_present(section)) WebworkSectionHandle(section, _sink, _scope),
      ];

  /// The section with [id], or null. Null rather than a throw because "is there
  /// a section with this id" is a question a script legitimately asks.
  ///
  /// Under a scope, a section the scope hides answers exactly as an id that
  /// was never allocated does (D35 §4.3): a distinguishable denial would be an
  /// existence oracle.
  WebworkSectionHandle? section(String id) {
    final section = _document.sections[id];
    return section == null || !_present(section)
        ? null
        : WebworkSectionHandle(section, _sink, _scope);
  }

  /// The section with [id] or a [WebworkDomException] — the form to use when
  /// absence is a bug in the script rather than an answer.
  WebworkSectionHandle require(String id) =>
      section(id) ??
      (throw WebworkDomException('No section with id "$id" in this document.'));

  /// §2.2 `find`, over the **D8 §5.2 `match:` grammar** rather than a second
  /// query language.
  ///
  /// [match] is the same map a board column's `match:` block holds, so a script
  /// that filters sections and a board that groups them are saying the same
  /// thing in the same words. Item facets (`status`, `priority`, `due`) name
  /// todo items, not sections, and read as unset here — a query that uses only
  /// those matches nothing, which is the honest answer.
  ///
  /// `category:` reads a section's **effective** categories (D2 §3.3), as a
  /// board column does — the stored list is only what the section adds to what
  /// it inherits, and a script that asked it would disagree with the board
  /// about the same `match:` block. A script is headless, so the root context
  /// is empty rather than any workspace's configured defaults.
  List<WebworkSectionHandle> find(
    Map<String, Object?> match, {
    DateTime? today,
  }) {
    final condition = WebworkMatchCondition.fromMap(match);
    final query = condition.lower(today: today ?? DateTime.now().toUtc());
    final effective =
        const WebworkCategoryResolver().effectiveByPrimaryPath(_document);
    return [
      for (final section in _document.sections.values)
        if (_present(section) &&
            query.matches(WebworkBoardProjection.sectionLookup(
                section, effective[section.id] ?? const <String>{})))
          WebworkSectionHandle(section, _sink, _scope),
    ];
  }

  /// §2.3 `createSection`, optionally slotting the new section under [parentId].
  WebworkSectionHandle createSection({
    required String id,
    required WebworkSectionType type,
    String headline = '',
    List<String>? categories,
    Map<String, Object?>? content,
    String? parentId,
    int? index,
    bool embedded = false,
    String? alias,
  }) {
    _sink.apply(WebworkDomCommand(WebworkDomCommandKind.createSection, {
      'id': id,
      'type': type.name,
      'headline': headline,
      'categories': categories,
      'content': content,
      'parentId': parentId,
      'index': index,
      'embedded': embedded,
      'alias': alias,
    }));
    return require(id);
  }

  /// D27 §3 `instantiateTemplate`: a deep copy of [templateId]'s subtree under
  /// fresh ids, slotted under [parentId] at [index] (appended when null).
  /// Returns the new root. Within this document only — a run is scoped to one.
  WebworkSectionHandle instantiateTemplate(
    String templateId, {
    required String parentId,
    int? index,
    bool clearTemplateFlag = true,
  }) {
    final count = webworkTemplateSubtree(_document, templateId).length;
    if (count == 0) {
      throw WebworkDomException('No section with id "$templateId" in this '
          'document.');
    }
    const uuid = Uuid();
    final ids = [for (var i = 0; i < count; i++) uuid.v4()];
    _sink.apply(WebworkDomCommand(WebworkDomCommandKind.instantiateTemplate, {
      'templateId': templateId,
      'parentId': parentId,
      'index': index,
      'clearTemplateFlag': clearTemplateFlag,
      'ids': ids,
      'now': DateTime.now().toUtc().toIso8601String(),
    }));
    return require(ids.first);
  }
}

/// §2.3 — one section.
///
/// Every setter is a command; nothing here touches a section field. That is not
/// a stylistic preference: `WebworkSection`'s field-writing hand is `@internal`
/// and `tool/package_seams.dart` rule S8 fails the build for any file inside
/// core that reaches it outside the mutation API.
class WebworkSectionHandle {
  final WebworkSection _section;
  final WebworkDomSink _sink;
  final WebworkDomScope? _scope;

  WebworkSectionHandle(this._section, this._sink, [this._scope]);

  String get id => _section.id;
  String get headline => _section.headline;
  WebworkSectionType get type => _section.type;
  List<String> get categories => _section.categories;
  Map<String, Object?> get content => _section.content;
  bool get template => _section.template;
  DateTime get created => _section.created;
  DateTime get modified => _section.modified;

  WebworkChildList get children => WebworkChildList(_section, _sink, _scope);

  /// The model object behind this handle.
  ///
  /// Exposed for the §2.4 content views, which project a *typed* reading of the
  /// same body and need the section to hand to a codec or to the one S9
  /// plain-text visitor. It is a read door and not a write one: `WebworkSection`
  /// carries no public setters, and seam S8 fails the build for any file in core
  /// that reaches its `@internal` write hand outside the mutation API.
  WebworkSection get rawSection => _section;

  /// The D32 §2.4 typed view of this section's body.
  WebworkContentView get view => webworkContentViewFor(this);

  set headline(String value) => _sink.apply(
        WebworkDomCommand(WebworkDomCommandKind.updateHeadline, {
          'id': id,
          'headline': value,
        }),
      );

  /// Applies a D7 §6 row/column operation to this spreadsheet — the whole
  /// rewrite, as one command. Reached through the `spreadsheet` view's four
  /// members; on any other section type the replay refuses and the run fails.
  void applySheetShift(WebworkSheetShift shift) => _sink.apply(
        WebworkDomCommand(WebworkDomCommandKind.restructureSheet, {
          'id': id,
          'shift': shift.toMap(),
        }),
      );

  /// Replaces the whole body. Whole-body rather than per-key because §2.3's
  /// `updateContent` is whole-body, and a per-key setter would have to read,
  /// merge and write — three steps whose inverse is the same one write, but
  /// which a concurrent merge could interleave.
  void setContent(Map<String, Object?> content) => _sink.apply(
        WebworkDomCommand(WebworkDomCommandKind.updateContent, {
          'id': id,
          'content': content,
        }),
      );

  void setCategories(List<String> categories) => _sink.apply(
        WebworkDomCommand(WebworkDomCommandKind.updateCategories, {
          'id': id,
          'categories': categories,
        }),
      );

  set type(WebworkSectionType value) => _sink.apply(
        WebworkDomCommand(WebworkDomCommandKind.updateType, {
          'id': id,
          'type': value.name,
        }),
      );

  set template(bool value) => _sink.apply(
        WebworkDomCommand(WebworkDomCommandKind.updateTemplate, {
          'id': id,
          'template': value,
        }),
      );

  void delete() => _sink.apply(
        WebworkDomCommand(WebworkDomCommandKind.deleteSection, {'id': id}),
      );

  @override
  String toString() => 'WebworkSectionHandle($id, ${type.name})';
}

/// §2.3 — a section's child slots, as a list-ish surface.
class WebworkChildList {
  final WebworkSection _section;
  final WebworkDomSink _sink;
  final WebworkDomScope? _scope;

  WebworkChildList(this._section, this._sink, [this._scope]);

  int get length => _section.children.length;
  bool get isEmpty => length == 0;
  bool get isNotEmpty => length > 0;

  WebworkChildSlot operator [](int index) {
    if (index < 0 || index >= length) {
      throw WebworkDomException(
        'Child index $index is out of range for section ${_section.id} '
        '(length $length).',
      );
    }
    return WebworkChildSlot(_section, index, _sink, _scope);
  }

  List<WebworkChildSlot> toList() =>
      [for (var i = 0; i < length; i++) this[i]];

  /// Inserts an existing section as a child at [index] (append when null).
  void insert(
    String sectionId, {
    int? index,
    String? documentLocator,
    bool embedded = false,
    String? alias,
  }) =>
      _sink.apply(WebworkDomCommand(WebworkDomCommandKind.insertChild, {
        'parentId': _section.id,
        'index': index,
        'sectionId': sectionId,
        'documentLocator': documentLocator,
        'embedded': embedded,
        'alias': alias,
      }));

  void removeAt(int index) => _sink.apply(
        WebworkDomCommand(WebworkDomCommandKind.removeChild, {
          'parentId': _section.id,
          'index': index,
        }),
      );

  /// Moves a slot within this section, or into [toParentId] when given.
  void move(int fromIndex, int toIndex, {String? toParentId}) => _sink.apply(
        WebworkDomCommand(WebworkDomCommandKind.moveChild, {
          'fromParentId': _section.id,
          'fromIndex': fromIndex,
          'toParentId': toParentId ?? _section.id,
          'toIndex': toIndex,
        }),
      );
}

/// §2.3 — one child slot.
///
/// A slot is a *position*, not a section: [ref], [embedded] and [alias] belong
/// to the slot, and the same section may appear in two slots under two aliases.
class WebworkChildSlot {
  final WebworkSection _parent;
  final int index;
  final WebworkDomSink _sink;
  final WebworkDomScope? _scope;

  WebworkChildSlot(this._parent, this.index, this._sink, [this._scope]);

  WebworkChild get _child => _parent.children[index];

  WebworkSection? get _targetSection {
    final ref = _child.ref;
    if (!ref.isInternal) return null;
    return _parent.document?.sections[ref.sectionId];
  }

  /// Whether this slot holds a section the scope leaves out (D35 §4.2).
  ///
  /// Such a slot keeps its **index** — child-slot operations are index-based,
  /// so omitting it would make every later index point at the wrong section —
  /// and carries nothing else: no id, no type, no headline, no content. Its
  /// [ref], [embedded] and [alias] refuse, [target] is null, and it cannot be
  /// removed or moved.
  bool get isOpaque {
    final target = _targetSection;
    return target != null && (_scope?.hides(target) ?? false);
  }

  WebworkChild get _visibleChild {
    if (isOpaque) throw const WebworkDomException('This child slot is opaque.');
    return _child;
  }

  WebworkRef get ref => _visibleChild.ref;
  bool get embedded => _visibleChild.embedded;
  String? get alias => _visibleChild.alias;

  /// The section this slot points at, or null when it points into another
  /// document (which a run, scoped to one document, cannot reach) or is
  /// [isOpaque].
  WebworkSectionHandle? get target {
    final section = _targetSection;
    if (section == null || isOpaque) return null;
    return WebworkSectionHandle(section, _sink, _scope);
  }

  void remove() => _sink.apply(
        WebworkDomCommand(WebworkDomCommandKind.removeChild, {
          'parentId': _parent.id,
          'index': index,
        }),
      );
}

/// Raised when a write through a scoped handle would reach a section the
/// handle does not carry (D35 §4.4).
///
/// Its message names **visibility**, never the reason a section is absent —
/// a refusal that said why would say what is there.
class WebworkDomVisibilityException extends WebworkDomException {
  const WebworkDomVisibilityException()
      : super('The target is not fully visible to this handle.');
}

/// The write half of the D35 §4 proxy: validates each command against the
/// [document] it will apply to, then hands it to [inner].
///
/// Two refusals, and they are different on purpose:
/// * a command that **names** an absent section fails exactly as it would for
///   an id that was never allocated (§4.3);
/// * a command whose **effect** reaches one — deleting, moving or unlinking a
///   subtree that holds it — is a [WebworkDomVisibilityException] (§4.4):
///   Webwork does not half-delete a subtree, and it does not let a caller
///   relocate what it cannot see.
///
/// Used on both sides of the isolate boundary: the worker validates against
/// its replica, and the owner validates again against the real document
/// before it applies — §4.4's re-check on the real model, not a trust in what
/// the worker sent.
class WebworkScopedDomSink implements WebworkDomSink {
  final WebworkDocument document;
  final WebworkDomSink inner;
  final WebworkDomScope scope;

  WebworkScopedDomSink(this.document, this.inner,
      [this.scope = const WebworkDomScope()]);

  @override
  int get mutationCount => inner.mutationCount;

  @override
  void apply(WebworkDomCommand command) {
    _check(command);
    inner.apply(command);
  }

  WebworkSection _present(Object? id) {
    final section = id is String ? document.sections[id] : null;
    if (section == null || scope.hides(section)) {
      throw WebworkDomException('No section with id "$id" in this document.');
    }
    return section;
  }

  WebworkSection? _slotTarget(WebworkSection parent, Object? index) {
    if (index is! int || index < 0 || index >= parent.children.length) {
      return null; // the replay reports a bad index in its own words
    }
    final ref = parent.children[index].ref;
    return ref.isInternal ? document.sections[ref.sectionId] : null;
  }

  void _reachable(WebworkSection? section) {
    if (section != null && !scope.subtreeVisible(section)) {
      throw const WebworkDomVisibilityException();
    }
  }

  void _check(WebworkDomCommand command) {
    final args = command.args;
    switch (command.kind) {
      case WebworkDomCommandKind.createSection:
        if (args['parentId'] != null) _present(args['parentId']);
        _creatable(args['type']);
      case WebworkDomCommandKind.deleteSection:
        _reachable(_present(args['id']));
      case WebworkDomCommandKind.instantiateTemplate:
        // A copy reads the whole subtree, so the whole subtree must be
        // visible — the same rule a deletion obeys.
        _reachable(_present(args['templateId']));
        _present(args['parentId']);
      case WebworkDomCommandKind.updateHeadline ||
            WebworkDomCommandKind.updateContent ||
            WebworkDomCommandKind.updateCategories ||
            WebworkDomCommandKind.updateTemplate ||
            WebworkDomCommandKind.restructureSheet:
        _present(args['id']);
      case WebworkDomCommandKind.updateType:
        _present(args['id']);
        _creatable(args['type']);
      case WebworkDomCommandKind.insertChild:
        _present(args['parentId']);
        if (args['documentLocator'] == null) _present(args['sectionId']);
      case WebworkDomCommandKind.removeChild:
        _reachable(_slotTarget(_present(args['parentId']), args['index']));
      case WebworkDomCommandKind.moveChild:
        final from = _present(args['fromParentId']);
        _present(args['toParentId']);
        _reachable(_slotTarget(from, args['fromIndex']));
    }
  }

  /// A scoped handle cannot make a section it would then refuse to show: a
  /// section of a withheld type would vanish from the handle the moment it
  /// existed.
  void _creatable(Object? type) {
    if (type is String &&
        webworkTypeWithholdsContent(WebworkSectionType.parse(type))) {
      throw const WebworkDomVisibilityException();
    }
  }
}
