import 'dart:async';

import '../categories/category_resolver.dart';
import '../model/change_event.dart';
import '../model/document.dart';
import '../model/ref.dart';
import '../model/script.dart';
import '../model/section.dart';
import '../ops/instantiate.dart';
import '../ops/reference.dart';
import '../ops/sheet_structure.dart';
import 'dom.dart' show WebworkDomException;

/// The closed set of writes a script can make (D32 §3.1).
///
/// It is closed on purpose, and it is **narrower than the D2 §2.3 mutation
/// API**. Two absences are load-bearing:
///
/// * There is no `updatePreferences`. A script that could write
///   `preferences.scripting` would widen its own ceiling for the next run,
///   which D32 §4.3 forbids by construction — "narrowing-only, with no widening
///   mode, trust flag or bypass". A permission model a program can edit is a
///   suggestion.
/// * There is no `attachSection` / `detachSection`. Both move sections between
///   documents, and a run is scoped to one document.
///
/// Every other §2.3 call has a member here, so the omissions are decisions
/// rather than gaps.
enum WebworkDomCommandKind {
  createSection,
  deleteSection,
  updateHeadline,
  updateContent,
  updateCategories,
  updateType,
  updateTemplate,
  insertChild,
  removeChild,
  moveChild,

  /// D27 §3 — stamp a template within the run's document. The fresh ids travel
  /// in the command, minted where the script runs, so the replay in the owner
  /// produces exactly the sections the script read back from its replica.
  instantiateTemplate,

  /// A D7 §6 row/column insert or delete on a spreadsheet. One command rather
  /// than an `updateContent` per affected sheet, so that the replay performs
  /// the whole rewrite through the one implementation, and so that the owner
  /// can tell which section moved and move what a script cannot reach.
  restructureSheet,

  /// D32 §2.2 `save()` — **not a mutation**. It changes nothing in the model,
  /// so its replay is a no-op on either side of the isolate boundary; it is a
  /// command because a run's owner is the only party that can reach the
  /// storage path, and the command channel is the only thing a worker has
  /// that reaches the owner. The owner performs the save once the run has
  /// kept its writes ([WebworkLocalDomSink.saveRequested]); a sink never
  /// counts it against the mutation budget.
  save;

  /// Whether this command changes the model. Only [save] does not.
  bool get isMutation => this != save;

  static WebworkDomCommandKind parse(String name) =>
      values.firstWhere(
        (v) => v.name == name,
        orElse: () =>
            throw FormatException('Unknown DOM command kind: "$name"'),
      );
}

/// One write, as a value.
///
/// A script's writes are values rather than direct calls because a run happens
/// in a worker isolate (D32 §6.2) and a `WebworkDocument` cannot cross an
/// isolate boundary — it owns a broadcast `StreamController`. So the worker
/// emits commands, the owner applies them, and [webworkApplyDomCommand] is the
/// single place a script write becomes a §2.3 call. That is exactly seam S27:
/// the DOM is a façade over the mutation API, never a second write path.
///
/// [args] holds primitives only (strings, ints, bools, lists and maps of
/// those), which is what makes a command sendable and, incidentally, loggable.
class WebworkDomCommand {
  final WebworkDomCommandKind kind;
  final Map<String, Object?> args;

  const WebworkDomCommand(this.kind, this.args);

  /// Wire form — `{kind, args}`. Sent across the isolate port and used by the
  /// diagnostics that report what a run did.
  Map<String, Object?> toMap() => {'kind': kind.name, 'args': args};

  static WebworkDomCommand fromMap(Map<Object?, Object?> map) =>
      WebworkDomCommand(
        WebworkDomCommandKind.parse(map['kind']! as String),
        Map<String, Object?>.from(map['args']! as Map),
      );

  @override
  String toString() => '${kind.name}($args)';
}

/// Applies one script write through the D2 §2.3 mutation API (seam S27).
///
/// It is a free function rather than a method on the DOM because both sides of
/// the isolate boundary run it: the worker against its replica so that a script
/// reads back what it just wrote, and the owner against the real document so
/// that the write lands on the change stream and inside the run's undo group.
/// One implementation, applied twice, is what makes the replica and the
/// document agree.
///
/// [documentLocator] is where [document] is loaded, when the caller knows: a
/// child slot naming a document on another storage backend is then refused
/// with a [WebworkReferenceRefused] of kind
/// [WebworkReferenceRefusal.crossBackend] (D3 §2.2), before anything is
/// written. A run that states no locator has no backend to compare against.
void webworkApplyDomCommand(
  WebworkDocument document,
  WebworkDomCommand command, {
  WebworkChangeOrigin origin = WebworkChangeOrigin.user,
  String? documentLocator,
}) {
  _applyCommand(document, command, origin, documentLocator);
  // After the write, so an observer sees only writes that happened. The D35
  // §6 audit recording is the observer: it installs itself for the duration
  // of one tool call, and this is the one function every DOM write runs
  // through on either side of the isolate boundary.
  (Zone.current[webworkDomCommandObserverKey] as void Function(
    WebworkDomCommand,
  )?)
      ?.call(command);
}

/// The zone key under which an observer of applied DOM commands is installed
/// — `void Function(WebworkDomCommand)`. See [webworkApplyDomCommand].
const webworkDomCommandObserverKey = #webworkDomCommandObserver;

void _applyCommand(
  WebworkDocument document,
  WebworkDomCommand command,
  WebworkChangeOrigin origin,
  String? documentLocator,
) {
  final args = command.args;
  String str(String key) => args[key]! as String;
  String? strOrNull(String key) => args[key] as String?;
  int intOf(String key) => args[key]! as int;
  int? intOrNull(String key) => args[key] as int?;
  bool boolOf(String key) => (args[key] as bool?) ?? false;
  List<String>? stringList(String key) {
    final value = args[key];
    if (value == null) return null;
    return (value as List).map((v) => v! as String).toList();
  }

  Map<String, Object?>? mapOf(String key) {
    final value = args[key];
    if (value == null) return null;
    return Map<String, Object?>.from(value as Map);
  }

  // D33 §2.4: a script body is normalized at the DOM boundary, so every D32
  // write — a script's `ScriptView.source`, a `setContent`, a D35 agent tool —
  // stores what the next save writes. Here because this is the one function
  // every DOM write runs through, on both sides of the isolate boundary, so
  // the worker's replica and the UI document normalize identically.
  Map<String, Object?>? scriptBody(
    Map<String, Object?>? content,
    WebworkSectionType? type,
  ) =>
      content != null && type == WebworkSectionType.script
          ? webworkNormalizeScriptContent(content)
          : content;

  // D32 §7.4: a script MUST NOT be able to store a category name D2 §3.2
  // forbids. Checked here, the one function every DOM write runs through, so
  // the worker refuses it at the script's own call and the owner refuses it
  // again before anything lands.
  List<String>? categoryList(String key) {
    final list = stringList(key);
    if (list == null) return null;
    for (final entry in list) {
      try {
        webworkValidateCategoryEntry(entry);
      } on FormatException catch (e) {
        throw WebworkDomException('Not a valid category: ${e.message}');
      }
    }
    return list;
  }

  switch (command.kind) {
    case WebworkDomCommandKind.save:
      // Not a mutation — see [WebworkDomCommandKind.save].
      return;
    case WebworkDomCommandKind.createSection:
      final type = WebworkSectionType.parse(str('type'));
      document.createSection(
        id: str('id'),
        type: type,
        headline: strOrNull('headline') ?? '',
        categories: categoryList('categories'),
        content: scriptBody(mapOf('content'), type),
        parentId: strOrNull('parentId'),
        index: intOrNull('index'),
        embedded: boolOf('embedded'),
        alias: strOrNull('alias'),
        label: 'Script: create section',
        origin: origin,
      );
    case WebworkDomCommandKind.deleteSection:
      document.deleteSection(
        str('id'),
        label: 'Script: delete section',
        origin: origin,
      );
    case WebworkDomCommandKind.updateHeadline:
      document.updateHeadline(
        str('id'),
        str('headline'),
        label: 'Script: rename section',
        origin: origin,
      );
    case WebworkDomCommandKind.updateContent:
      document.updateContent(
        str('id'),
        scriptBody(mapOf('content'), document.sections[str('id')]?.type) ??
            const {},
        label: 'Script: edit content',
        origin: origin,
      );
    case WebworkDomCommandKind.updateCategories:
      document.updateCategories(
        str('id'),
        categoryList('categories') ?? const [],
        label: 'Script: edit categories',
        origin: origin,
      );
    case WebworkDomCommandKind.updateType:
      document.updateType(
        str('id'),
        WebworkSectionType.parse(str('type')),
        label: 'Script: change section type',
        origin: origin,
      );
    case WebworkDomCommandKind.instantiateTemplate:
      final fresh = stringList('ids')!.iterator;
      webworkInstantiateTemplate(
        document: document,
        templateId: str('templateId'),
        parentId: str('parentId'),
        index: intOrNull('index'),
        clearTemplateFlag: boolOf('clearTemplateFlag'),
        now: DateTime.parse(str('now')),
        newId: () => fresh.moveNext()
            ? fresh.current
            : throw StateError('instantiateTemplate: the command carries fewer '
                'ids than the template has sections — it was minted against a '
                'different document state'),
        label: 'Script: instantiate template',
        origin: origin,
      );
    case WebworkDomCommandKind.updateTemplate:
      document.updateTemplate(
        str('id'),
        boolOf('template'),
        label: 'Script: edit template flag',
        origin: origin,
      );
    case WebworkDomCommandKind.insertChild:
      final ref = WebworkRef(
        documentLocator: strOrNull('documentLocator'),
        sectionId: str('sectionId'),
      );
      webworkCheckReferenceBackend(
        holder: document,
        ref: ref,
        holderLocator: documentLocator,
      );
      document.insertChild(
        str('parentId'),
        intOrNull('index'),
        ref,
        embedded: boolOf('embedded'),
        alias: strOrNull('alias'),
        label: 'Script: insert child',
        origin: origin,
      );
    case WebworkDomCommandKind.removeChild:
      document.removeChild(
        str('parentId'),
        intOf('index'),
        label: 'Script: remove child',
        origin: origin,
      );
    case WebworkDomCommandKind.restructureSheet:
      final section = document.sections[str('id')];
      if (section == null) {
        throw StateError('No section ${str('id')} to restructure');
      }
      final shift = WebworkSheetShift.fromMap(mapOf('shift')!);
      webworkRestructureSheet(section, shift, label: 'Script: ${shift.label}');
    case WebworkDomCommandKind.moveChild:
      document.moveChild(
        str('fromParentId'),
        intOf('fromIndex'),
        str('toParentId'),
        intOf('toIndex'),
        label: 'Script: move child',
        origin: origin,
      );
  }
}
