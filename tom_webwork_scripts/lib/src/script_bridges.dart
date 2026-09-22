/// The D32 §2 DOM, as a D4rt bridge corpus, plus the §4.3.1 gated registration
/// of the dcli corpus.
///
/// Two registrations, one function ([registerWebworkScriptBridges]), because
/// they are one decision: what a run may reach is the resolved
/// [ScriptPermissions], and the only honest place to read it is the moment the
/// interpreter is being furnished. A host that registered the DOM here and the
/// bridges elsewhere would have two answers to one question.
library;

import 'package:tom_d4rt/d4rt.dart';
import 'package:tom_d4rt_dcli/d4rt_bridges.b.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

/// The import URI a script uses to reach the DOM.
///
/// `package:webwork/webwork.dart` rather than the Dart package's own name: the
/// script author is writing against the *product*, not against the Dart package
/// that happens to host the bridge. D33 sources are stored in documents and
/// read by people, so the import line is part of the user-facing surface.
const webworkScriptLibrary = 'package:webwork/webwork.dart';

/// The import URI the dcli corpus is registered under — the one `full`-profile
/// scripts use and `agent`-profile ones cannot resolve.
const webworkDcliLibrary = 'package:dcli/dcli.dart';

/// Furnishes [interpreter] for every run it will serve.
///
/// Called **once per resident interpreter**, not once per run: the worker keeps
/// one interpreter per [ScriptPermissions.dcliBridges] value and re-executes
/// against it, which is what lets d4rt's own cross-run caches (the warm parent
/// and the bound bridged-module environments) survive between runs. Measured on
/// a 6.4 kB script that is about half the cost of a run.
///
/// [dom] is therefore a **supplier**, read at each access, rather than the DOM
/// of one run.
///
/// The DOM is registered unconditionally: it is the document the script was
/// invoked on, and a run that could not see it would have no purpose. The dcli
/// corpus is registered **only** when [permissions] says so, which is what makes
/// `dcliBridges: false` a fact about a program rather than about a data
/// structure — an unregistered library does not resolve, so
/// `import 'package:dcli/dcli.dart'` fails at load with d4rt's own
/// "Package module source not preloaded" error rather than at first use.
///
/// Withholding it removes an ergonomic path, not a capability (D-D32-5): a
/// script under any resolved set still reaches `dart:io`. Nothing here is a
/// sandbox and no message derived from it may say otherwise.
void registerWebworkScriptBridges(
  D4rt interpreter,
  WebworkDom Function() dom,
  ScriptPermissions permissions,
) {
  for (final bridge in webworkDomBridges()) {
    interpreter.registerBridgedClass(bridge, webworkScriptLibrary);
  }
  // A getter rather than a variable so the handle is read at use time, and a
  // **supplier** rather than an instance so registration outlives one run.
  // The interpreter is resident (D32 §6.1): it is furnished once and executes
  // many scripts, each against its own replica, so a `WebworkDom` captured here
  // would be the first run's — and every later script would read a document
  // nobody is editing. The laziness was always the point; the supplier is what
  // makes it true across runs rather than only within one.
  interpreter.registerGlobalGetter(
    'document',
    () => dom().document,
    webworkScriptLibrary,
  );

  if (permissions.dcliBridges) {
    DcliBridge.registerBridges(interpreter, webworkDcliLibrary);
  }
}

/// The §2 DOM bridge set: five classes, matching the five core types.
///
/// Hand-written rather than generated because the surface is small, closed, and
/// deliberately **not** a mirror of the Dart API — `type` is a string here
/// (below), and the section-content views of §2.4 are not in this set at all.
/// A generated bridge would track the Dart shape; this one tracks the spec's.
List<BridgedClass> webworkDomBridges() => [
      _documentBridge(),
      _sectionBridge(),
      _childListBridge(),
      _childSlotBridge(),
    ];

BridgedClass _documentBridge() => BridgedClass(
      nativeType: WebworkDocumentHandle,
      name: 'Document',
      getters: {
        'rootId': (_, target) => (target as WebworkDocumentHandle).rootId,
        'root': (_, target) => (target as WebworkDocumentHandle).root,
        'sections': (_, target) => (target as WebworkDocumentHandle).sections,
      },
      methods: {
        'section': (_, target, positional, named, typeArgs) =>
            (target as WebworkDocumentHandle).section(positional[0]! as String),
        'require': (_, target, positional, named, typeArgs) =>
            (target as WebworkDocumentHandle).require(positional[0]! as String),
        'find': (_, target, positional, named, typeArgs) =>
            (target as WebworkDocumentHandle)
                .find(_plainMap(positional[0]) ?? const {}),
        'createSection': (_, target, positional, named, typeArgs) =>
            (target as WebworkDocumentHandle).createSection(
          id: _requiredString(named, positional, 'id', 0),
          type: WebworkSectionType.parse(
            _requiredString(named, positional, 'type', 1),
          ),
          headline: named['headline'] as String? ?? '',
          categories: _plainStringList(named['categories']),
          content: _plainMap(named['content']),
          parentId: named['parentId'] as String?,
          index: named['index'] as int?,
          embedded: named['embedded'] as bool? ?? false,
          alias: named['alias'] as String?,
        ),
      },
    );

BridgedClass _sectionBridge() => BridgedClass(
      nativeType: WebworkSectionHandle,
      name: 'Section',
      getters: {
        'id': (_, target) => (target as WebworkSectionHandle).id,
        'headline': (_, target) => (target as WebworkSectionHandle).headline,
        // A **string**, not a bridged enum. `WebworkSectionType` is a closed
        // core enum, and bridging it would put a second name for every section
        // type into the script surface — one the D1 §3.1 `type:` key already
        // names. `section.type == 'todo'` reads the way the document does.
        'type': (_, target) => (target as WebworkSectionHandle).type.name,
        'categories': (_, target) =>
            List<String>.of((target as WebworkSectionHandle).categories),
        'content': (_, target) =>
            Map<String, Object?>.of((target as WebworkSectionHandle).content),
        'template': (_, target) => (target as WebworkSectionHandle).template,
        'created': (_, target) => (target as WebworkSectionHandle).created,
        'modified': (_, target) => (target as WebworkSectionHandle).modified,
        'children': (_, target) => (target as WebworkSectionHandle).children,
      },
      setters: {
        'headline': (_, target, value) =>
            (target as WebworkSectionHandle).headline = value! as String,
        'type': (_, target, value) => (target as WebworkSectionHandle).type =
            WebworkSectionType.parse(value! as String),
        'template': (_, target, value) =>
            (target as WebworkSectionHandle).template = value! as bool,
      },
      methods: {
        'setContent': (_, target, positional, named, typeArgs) =>
            (target as WebworkSectionHandle)
                .setContent(_plainMap(positional[0]) ?? const {}),
        'setCategories': (_, target, positional, named, typeArgs) =>
            (target as WebworkSectionHandle)
                .setCategories(_plainStringList(positional[0]) ?? const []),
        'delete': (_, target, positional, named, typeArgs) =>
            (target as WebworkSectionHandle).delete(),
        'toString': (_, target, positional, named, typeArgs) =>
            target.toString(),
      },
    );

BridgedClass _childListBridge() => BridgedClass(
      nativeType: WebworkChildList,
      name: 'ChildList',
      getters: {
        'length': (_, target) => (target as WebworkChildList).length,
        'isEmpty': (_, target) => (target as WebworkChildList).isEmpty,
        'isNotEmpty': (_, target) => (target as WebworkChildList).isNotEmpty,
      },
      methods: {
        // Both spellings of the same access. `[]` is what a script author
        // writes; `at` is what survives a context where the operator does not
        // resolve. They share one implementation, so they cannot disagree.
        '[]': (_, target, positional, named, typeArgs) =>
            (target as WebworkChildList)[positional[0]! as int],
        'at': (_, target, positional, named, typeArgs) =>
            (target as WebworkChildList)[positional[0]! as int],
        'toList': (_, target, positional, named, typeArgs) =>
            (target as WebworkChildList).toList(),
        'insert': (_, target, positional, named, typeArgs) =>
            (target as WebworkChildList).insert(
          _requiredString(named, positional, 'sectionId', 0),
          index: named['index'] as int?,
          documentLocator: named['documentLocator'] as String?,
          embedded: named['embedded'] as bool? ?? false,
          alias: named['alias'] as String?,
        ),
        'removeAt': (_, target, positional, named, typeArgs) =>
            (target as WebworkChildList).removeAt(positional[0]! as int),
        'move': (_, target, positional, named, typeArgs) =>
            (target as WebworkChildList).move(
          positional[0]! as int,
          positional[1]! as int,
          toParentId: named['toParentId'] as String?,
        ),
      },
    );

BridgedClass _childSlotBridge() => BridgedClass(
      nativeType: WebworkChildSlot,
      name: 'ChildSlot',
      getters: {
        'index': (_, target) => (target as WebworkChildSlot).index,
        'embedded': (_, target) => (target as WebworkChildSlot).embedded,
        'alias': (_, target) => (target as WebworkChildSlot).alias,
        'target': (_, target) => (target as WebworkChildSlot).target,
        'sectionId': (_, target) => (target as WebworkChildSlot).ref.sectionId,
        'documentLocator': (_, target) =>
            (target as WebworkChildSlot).ref.documentLocator,
      },
      methods: {
        'remove': (_, target, positional, named, typeArgs) =>
            (target as WebworkChildSlot).remove(),
      },
    );

// ── argument normalization ──────────────────────────────────────────────────
//
// Interpreted collections arrive as `List<Object?>` / `Map<Object?, Object?>`.
// Everything they feed — a `WebworkDomCommand`'s args, a section body, a YAML
// write — needs plain, string-keyed, sendable data, so the conversion happens
// once here at the boundary rather than at each of those three places.

String _requiredString(
  Map<String, Object?> named,
  List<Object?> positional,
  String name,
  int index,
) {
  final value = named[name] ?? (positional.length > index ? positional[index] : null);
  if (value is String) return value;
  throw ArgumentError.value(value, name, 'must be a String');
}

List<String>? _plainStringList(Object? value) {
  if (value == null) return null;
  if (value is! List) {
    throw ArgumentError.value(value, 'categories', 'must be a List<String>');
  }
  return [for (final entry in value) entry! as String];
}

Map<String, Object?>? _plainMap(Object? value) {
  if (value == null) return null;
  if (value is! Map) {
    throw ArgumentError.value(value, 'content', 'must be a Map');
  }
  return {
    for (final entry in value.entries)
      entry.key.toString(): _plainValue(entry.value),
  };
}

Object? _plainValue(Object? value) {
  if (value is Map) {
    return {
      for (final entry in value.entries)
        entry.key.toString(): _plainValue(entry.value),
    };
  }
  if (value is List) return [for (final entry in value) _plainValue(entry)];
  return value;
}
