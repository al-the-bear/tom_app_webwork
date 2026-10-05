/// The D32 §2 DOM, as a D4rt bridge corpus, plus the §4.3.1 gated registration
/// of the dcli corpus.
///
/// Two registrations, one function ([registerWebworkScriptBridges]), because
/// they are one decision: what a run may reach is the resolved
/// [ScriptPermissions], and the only honest place to read it is the moment the
/// interpreter is being furnished. A host that registered the DOM here and the
/// bridges elsewhere would have two answers to one question.
library;

import 'dart:async';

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

/// The import URI the D35 agent tools are registered under.
///
/// A second library rather than a member of [webworkScriptLibrary], for the
/// reason the dcli corpus is a second library: a gate that shows up as an
/// **unresolvable import** fails at load, names itself in the error, and cannot
/// be reached at all. A getter on the DOM library would resolve and then answer
/// null, which is a gate a script discovers at first use and a reader discovers
/// never.
const webworkAgentsLibrary = 'package:webwork/agents.dart';

/// The per-run values the registered getters read.
///
/// One object rather than two suppliers because they are one run: the DOM and
/// the tool context are built together, from the same replica, and a
/// registration that took them separately would let a later edit repoint one
/// and not the other — which is the shape of the bug residency already produced
/// once, when the DOM was captured instead of supplied.
class WebworkScriptRunScope {
  WebworkScriptRunScope({
    required this.context,
    required this.agents,
    required this.output,
  });

  /// D32 §4.2's context for this run — the DOM, the invoking section, the
  /// sheet a sheet-scoped run is bound to, and the arguments.
  final WebworkScriptContext context;

  /// Where a line the script writes goes (D33 §5.4).
  ///
  /// Per run, like everything else here: the interpreter is resident and the
  /// transcript is not, so a sink captured at registration would send every
  /// later run's output to the first run's panel.
  final void Function(WebworkScriptStream stream, String text) output;

  /// The D35 §3 context this run's tool calls execute against. Built even when
  /// `agentsApi` is withheld — the *registration* is what the flag gates, and
  /// a context nobody can reach costs nothing.
  final WebworkAgentToolContext agents;
}

/// Grants [interpreter] what `dart:io`'s bridges ask for, under every profile.
///
/// The interpreter refuses `dart:io` unless the host grants it — measured:
/// "Access to dart:io requires FilesystemPermission" — and D-D32-5 decides
/// that scripts are unrestricted **by policy**, so the host grants it rather
/// than letting an interpreter default stand in for a decision nobody made.
/// The four permissions are the four the `dart:io` bridges check: the files
/// and directories, `Process`, sockets, and `Platform` (which the interpreter
/// files under `DangerousPermission`, alongside its code-evaluation and
/// native-plugin paths — a script that can start a process reaches those
/// anyway). `dart:isolate` is not `dart:io` and is not granted.
///
/// Every profile gets the same grant. What distinguishes `full` from `agent`
/// is which **bridge corpora** are registered (dcli, the agents API) — an
/// ergonomic and recursion-guard difference, not a capability one.
void webworkGrantScriptPermissions(D4rt interpreter) {
  interpreter
    ..grant(FilesystemPermission.any)
    ..grant(ProcessRunPermission.any)
    ..grant(NetworkPermission.any)
    ..grant(DangerousPermission.any);
}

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
/// script under any resolved set still reaches `dart:io`, because
/// [webworkGrantScriptPermissions] grants it to every interpreter. Nothing
/// here is a sandbox and no message derived from it may say otherwise.
void registerWebworkScriptBridges(
  D4rt interpreter,
  WebworkScriptRunScope Function() scope,
  ScriptPermissions permissions,
) {
  for (final bridge in webworkDomBridges()) {
    interpreter.registerBridgedClass(bridge, webworkScriptLibrary);
  }
  for (final global in webworkScriptGlobals) {
    interpreter.registerGlobalGetter(
      global.name,
      () => global.read(scope),
      webworkScriptLibrary,
    );
  }

  if (permissions.dcliBridges) {
    DcliBridge.registerBridges(interpreter, webworkDcliLibrary);
  }

  // D35 §2 / D32 §4.3.1 — the agents corpus, gated exactly as dcli is. The
  // `agent` profile withholds it **solely** as the agent → script → agent
  // recursion guard, and withholding it removes no capability: a `full`-profile
  // script reaches the same document through `document`, and reaches nothing
  // through `agents` that it could not reach otherwise. What the corpus adds is
  // the cross-document, index-backed and TOC-backed half of the surface, in the
  // same words an agent uses.
  if (permissions.agentsApi) {
    for (final bridge in webworkAgentBridges()) {
      interpreter.registerBridgedClass(bridge, webworkAgentsLibrary);
    }
    for (final global in webworkAgentGlobals) {
      interpreter.registerGlobalGetter(
        global.name,
        () => global.read(scope),
        webworkAgentsLibrary,
      );
    }
  }
}

/// A top-level name a script library provides, and how it is read.
///
/// Declared as data so that one list serves both the interpreter's
/// registration and the D33 §3.2 analysis stub (`webworkScriptApiStub`): a
/// global registered here and missing from the stub would be reported as
/// undefined in the editor while the run resolves it, which is the one
/// direction of drift a reader cannot see.
final class WebworkScriptGlobal {
  const WebworkScriptGlobal(this.name, this.type, this.read);

  final String name;

  /// The bridged class name a script sees the value as.
  final String type;

  /// Read at use time, from the run's scope: the interpreter is resident
  /// (D32 §6.1), so a value captured at registration would be the first run's.
  final Object? Function(WebworkScriptRunScope Function() scope) read;
}

/// The globals of `package:webwork/webwork.dart`.
///
/// `document` is the run's document, and `dom` the D32 §2.1 entry point over
/// it. `section`, `currentSheet` and `args` are the rest of D32 §4.2's
/// `ScriptContext`, read from the run in flight. `formula` is D34 §5.4's namespace over
/// the **same** catalog the grid dispatches through — read-only, so nothing in
/// it is gated — built per access over the run's document so a D7 §2.3
/// reference resolves against the replica this run is reading. `stdout` and
/// `stderr` are D32 §4.1's sinks and D33 §5.4's two streams, so a script that
/// imports only `package:webwork` can write to both. `dart:io`'s own `stdout`
/// and `stderr` land in the same transcript: the worker redirects them with
/// `IOOverrides` (see `WebworkTranscriptStdout`). `print` is not here; the
/// worker's zone captures it.
final List<WebworkScriptGlobal> webworkScriptGlobals = [
  WebworkScriptGlobal(
    'document',
    'Document',
    (scope) => scope().context.document,
  ),
  // D32 §2.1's entry point: the open-document list, cross-document lookup and
  // the one reference parser. Inside a run it reaches the run's own document
  // only, and says so rather than answering null for another.
  WebworkScriptGlobal('dom', 'Dom', (scope) => scope().context.dom),
  // D32 §4.2 — the invoking section, the sheet a sheet-scoped run is bound
  // to, and the arguments. The first two are null when the run has none.
  WebworkScriptGlobal('section', 'Section?', (scope) => scope().context.section),
  WebworkScriptGlobal(
    'currentSheet',
    'SheetView?',
    (scope) => scope().context.currentSheet,
  ),
  WebworkScriptGlobal(
    'args',
    'List<Object?>',
    (scope) => scope().context.args,
  ),
  WebworkScriptGlobal(
    'formula',
    'Formula',
    (scope) => WebworkFormulaNamespace(
      // The root is never a password section, so its model section is the
      // live one and names the run's replica.
      document: scope().context.document.root.rawSection.document,
      // D34 §5.4: a sheet reference resolves from the run's document through
      // the run's resolver — inside a worker, the replica and nothing else.
      resolver: scope().context.dom.resolver,
    ),
  ),
  WebworkScriptGlobal(
    'stdout',
    'OutputSink',
    (scope) => WebworkScriptOutputSink(WebworkScriptStream.stdout, scope),
  ),
  WebworkScriptGlobal(
    'stderr',
    'OutputSink',
    (scope) => WebworkScriptOutputSink(WebworkScriptStream.stderr, scope),
  ),
];

/// The globals of `package:webwork/agents.dart` — registered only under
/// `agentsApi`, like the library's classes.
final List<WebworkScriptGlobal> webworkAgentGlobals = [
  WebworkScriptGlobal(
    'agents',
    'AgentTools',
    (scope) => WebworkScriptAgentToolbox(scope),
  ),
];

/// The D35 tool surface a script sees: a toolbox and the refusal type.
///
/// Two classes and no per-tool members. The registry is the surface, so a
/// bridge with one method per tool would be a second enumeration of it — and
/// the day the two disagreed, the bridge's would be the one nobody checked
/// against D35 §3.
List<BridgedClass> webworkAgentBridges() => [
      _agentToolboxBridge(),
      _agentToolExceptionBridge(),
    ];

/// The `agents` global — a rendering of the D35 registry, nothing more.
///
/// It holds the **supplier**, not the context, for the reason the DOM getter
/// does: one interpreter serves every later run.
class WebworkScriptAgentToolbox {
  WebworkScriptAgentToolbox(this._scope);

  final WebworkScriptRunScope Function() _scope;

  /// The tool names this presentation offers, in registry order.
  ///
  /// Shorter than the full registry by exactly the tools that run a program —
  /// which is the recursion guard, read back.
  List<String> get tools => webworkScriptAgentTools.names;

  /// Calls [name] with [arguments].
  ///
  /// Named `invoke` rather than `call` so it cannot be confused with Dart's
  /// callable-object sugar in a bridged surface.
  ///
  /// Synchronous, because `D4rt.execute` is. Every tool this presentation
  /// offers answers synchronously under a context that grants no execution
  /// consent, which a script context never does — `tom_webwork_core`'s own
  /// suite is where that is asserted, because that is where the declarations
  /// live.
  ///
  /// Through [WebworkAgentToolRegistry.invoke], so a call naming a tool this
  /// presentation does not offer is recorded as well as refused (D35 §6.3).
  Object? invoke(String name, [Object? arguments]) =>
      webworkScriptAgentTools.invoke(
        _scope().agents,
        name,
        _plainMap(arguments) ?? const {},
      );
}

BridgedClass _agentToolboxBridge() => BridgedClass(
      nativeType: WebworkScriptAgentToolbox,
      name: 'AgentTools',
      getters: {
        'tools': (_, target) => (target as WebworkScriptAgentToolbox).tools,
      },
      methods: {
        'invoke': (_, target, positional, named, typeArgs) =>
            (target as WebworkScriptAgentToolbox).invoke(
          positional[0]! as String,
          positional.length > 1 ? positional[1] : null,
        ),
      },
    );

/// The refusal, as something a script can catch and read.
///
/// Registered because D35 §3.6 makes the error set part of the contract: a
/// surface whose refusals are only a string is one a caller can react to only
/// by matching prose.
BridgedClass _agentToolExceptionBridge() => BridgedClass(
      nativeType: WebworkAgentToolException,
      name: 'AgentToolError',
      getters: {
        'code': (_, target) =>
            (target as WebworkAgentToolException).code.wire,
        'message': (_, target) =>
            (target as WebworkAgentToolException).message,
        'argument': (_, target) =>
            (target as WebworkAgentToolException).argument,
      },
      methods: {
        'toString': (_, target, positional, named, typeArgs) =>
            (target as WebworkAgentToolException).toString(),
      },
    );

/// The §2 DOM bridge set: the four structural classes plus the §2.4 typed
/// content views.
///
/// Hand-written rather than generated because the surface is small, closed, and
/// deliberately **not** a mirror of the Dart API — `type` is a string here, a
/// todo's `status` is the wire string the document stores, and a view's
/// per-type shape follows D32 §2.4 rather than the Dart class's member list. A
/// generated bridge would track the Dart shape; this one tracks the spec's.
///
/// Every view class is registered, including the ones whose surface is thin
/// (`password`) or absent (`container`). An unregistered class is one a script
/// cannot name at all, and `section.view` would then return a value whose type
/// does not resolve — which is a worse answer than a view that truthfully
/// offers nothing.
List<BridgedClass> webworkDomBridges() => [
      _domBridge(),
      _documentBridge(),
      _documentMetadataBridge(),
      _sectionBridge(),
      _sectionPathBridge(),
      _childListBridge(),
      _childSlotBridge(),
      _refBridge(),
      // §2.4 — one per section type, plus the two cell handles the sheet view
      // hands out and the read-only text block.
      _contentViewBridge(),
      _textViewBridge(),
      _textBlockBridge(),
      _sheetViewBridge(),
      _cellHandleBridge(),
      _rangeHandleBridge(),
      _todoViewBridge(),
      _todoItemBridge(),
      _kanbanViewBridge(),
      _calendarViewBridge(),
      _appointmentBridge(),
      _passwordViewBridge(),
      _scriptViewBridge(),
      _datasetViewBridge(),
      _bodylessViewBridge(),
      // D34 §5.4 — the formula namespace, and the two things it hands a
      // script that are not plain values.
      _formulaNamespaceBridge(),
      _formulaErrorBridge(),
      _formulaSheetBridge(),
      // D33 §5.4 — the two output sinks.
      _outputSinkBridge(),
    ];

/// The `stdout` / `stderr` a script writes to (D32 §4.1, D33 §5.4).
///
/// A `StringSink`-shaped surface and no more: `write`, `writeln` and
/// `writeAll` are what a script uses to say something, and a wider one would
/// be a second place to keep in step with `dart:io`'s for no gain — a script
/// that wants the full `IOSink` imports `dart:io`, whose `stdout` and `stderr`
/// the worker redirects to the same transcript.
///
/// It holds the **supplier**, not the scope, for the reason every other
/// registered global does: one interpreter serves every later run.
class WebworkScriptOutputSink {
  WebworkScriptOutputSink(this.stream, this._scope);

  final WebworkScriptStream stream;
  final WebworkScriptRunScope Function() _scope;

  /// Writes [object] as one line.
  ///
  /// `write` and `writeln` are the same act here, which is a deliberate
  /// narrowing: a transcript is a list of lines (§5.4 interleaves *lines*), and
  /// honouring `write`'s no-terminator contract would mean buffering a partial
  /// line whose interleaving with the other stream nobody could then state.
  void write(Object? object) =>
      _scope().output(stream, object == null ? 'null' : '$object');

  void writeln([Object? object = '']) => write(object);

  void writeAll(Iterable<Object?> objects, [String separator = '']) =>
      write(objects.map((o) => '$o').join(separator));
}

BridgedClass _outputSinkBridge() => BridgedClass(
      nativeType: WebworkScriptOutputSink,
      name: 'OutputSink',
      getters: {
        'stream': (_, target) =>
            (target as WebworkScriptOutputSink).stream.name,
      },
      methods: {
        'write': (_, target, positional, named, typeArgs) =>
            (target as WebworkScriptOutputSink).write(positional[0]),
        'writeln': (_, target, positional, named, typeArgs) =>
            (target as WebworkScriptOutputSink)
                .writeln(positional.isEmpty ? '' : positional[0]),
        'writeAll': (_, target, positional, named, typeArgs) =>
            (target as WebworkScriptOutputSink).writeAll(
          (positional[0]! as Iterable).cast<Object?>(),
          positional.length > 1 ? positional[1]! as String : '',
        ),
      },
    );

/// D32 §2.1 — the entry point. Inside a run it lists what the owner said is
/// open and reaches the run's own document only (`document(other)` refuses);
/// `parseRef` is the one reference parser.
BridgedClass _domBridge() => BridgedClass(
      nativeType: WebworkDom,
      name: 'Dom',
      getters: {
        'documents': (_, target) => (target as WebworkDom).documents,
        'currentDocument': (_, target) => (target as WebworkDom).currentDocument,
      },
      methods: {
        'document': (_, target, positional, named, typeArgs) =>
            (target as WebworkDom).document(
          positional[0]! as String,
          openIfNeeded: named['openIfNeeded'] as bool? ?? false,
        ),
        'parseRef': (_, target, positional, named, typeArgs) =>
            (target as WebworkDom).parseRef(positional[0]! as String),
      },
    );

BridgedClass _documentBridge() => BridgedClass(
      nativeType: WebworkDocumentHandle,
      name: 'Document',
      getters: {
        'locator': (_, target) => (target as WebworkDocumentHandle).locator,
        'version': (_, target) => (target as WebworkDocumentHandle).version,
        'metadata': (_, target) => (target as WebworkDocumentHandle).metadata,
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
            (target as WebworkDocumentHandle).find(
          _plainMap(positional[0]) ?? const {},
          sort: _plainStringList(named['sort']),
        ),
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
        'deleteSection': (_, target, positional, named, typeArgs) =>
            (target as WebworkDocumentHandle)
                .deleteSection(positional[0]! as String),
        // D32 §2.2. Inside a run the save is the owner's, performed once the
        // run has kept its writes, so there is no outcome to hand back here —
        // it is on the run's result. Refused unless `allowSave`.
        'save': (_, target, positional, named, typeArgs) {
          unawaited((target as WebworkDocumentHandle).save());
          return null;
        },
        'instantiateTemplate': (_, target, positional, named, typeArgs) =>
            (target as WebworkDocumentHandle).instantiateTemplate(
          _requiredString(named, positional, 'templateId', 0),
          parentId: named['parentId']! as String,
          index: named['index'] as int?,
          clearTemplateFlag: named['clearTemplateFlag'] as bool? ?? true,
        ),
      },
    );

/// D32 §2.2's read-only metadata. The container form is its D1 name
/// (`folderBundle`, `zipBundle`, `kdbx`) or null, as `type` is a string.
BridgedClass _documentMetadataBridge() => BridgedClass(
      nativeType: WebworkDocumentMetadata,
      name: 'DocumentMetadata',
      getters: {
        'formatVersion': (_, target) =>
            (target as WebworkDocumentMetadata).formatVersion,
        'rootId': (_, target) => (target as WebworkDocumentMetadata).rootId,
        'containerForm': (_, target) =>
            (target as WebworkDocumentMetadata).containerForm?.name,
        'dirty': (_, target) => (target as WebworkDocumentMetadata).dirty,
        'lifecycleState': (_, target) =>
            (target as WebworkDocumentMetadata).lifecycleState,
        'migratedFrom': (_, target) =>
            (target as WebworkDocumentMetadata).migratedFrom,
      },
    );

/// D32 §2.3's `path` — a start section and its `(parent, index)` hops, each
/// hop as `{parentId, index}`.
BridgedClass _sectionPathBridge() => BridgedClass(
      nativeType: WebworkTreePath,
      name: 'SectionPath',
      getters: {
        'startId': (_, target) => (target as WebworkTreePath).startId,
        'depth': (_, target) => (target as WebworkTreePath).depth,
        'hops': (_, target) => [
              for (final hop in (target as WebworkTreePath).hops)
                {'parentId': hop.parentId, 'index': hop.index},
            ],
      },
      methods: {
        'toString': (_, target, positional, named, typeArgs) =>
            target.toString(),
      },
    );

/// A section reference (format §4.1) — what `dom.parseRef` returns and a
/// child slot's `ref` is. `encode()` gives back the string the document
/// stores.
BridgedClass _refBridge() => BridgedClass(
      nativeType: WebworkRef,
      name: 'Ref',
      getters: {
        'documentLocator': (_, target) => (target as WebworkRef).documentLocator,
        'sectionId': (_, target) => (target as WebworkRef).sectionId,
        'isInternal': (_, target) => (target as WebworkRef).isInternal,
      },
      methods: {
        'encode': (_, target, positional, named, typeArgs) =>
            (target as WebworkRef).encode(),
        'toString': (_, target, positional, named, typeArgs) =>
            (target as WebworkRef).encode(),
      },
    );

/// The bridged names of the §2.4 views `contentAs<T>()` accepts, each with the
/// test that says whether a view is one.
final Map<String, bool Function(WebworkContentView)> _viewTypes = {
  'ContentView': (v) => true,
  'TextView': (v) => v is WebworkTextContentView,
  'SheetView': (v) => v is WebworkSheetContentView,
  'TodoView': (v) => v is WebworkTodoContentView,
  'KanbanView': (v) => v is WebworkKanbanContentView,
  'CalendarView': (v) => v is WebworkCalendarContentView,
  'PasswordView': (v) => v is WebworkPasswordContentView,
  'ScriptView': (v) => v is WebworkScriptContentView,
  'DatasetView': (v) => v is WebworkDatasetContentView,
  'BodylessView': (v) => v is WebworkBodylessContentView,
};

/// `section.contentAs<SheetView>()` — the view, or an `ArgumentError` naming
/// both types, as the host's `contentAs` does.
WebworkContentView _contentAs(
  WebworkSectionHandle section,
  List<RuntimeType>? typeArgs,
) {
  final wanted = typeArgs == null || typeArgs.isEmpty
      ? null
      : typeArgs.first.name;
  final test = wanted == null ? null : _viewTypes[wanted];
  if (test == null) {
    throw ArgumentError(
      'contentAs needs a view type argument, one of '
      '${_viewTypes.keys.join(', ')}; got ${wanted ?? 'none'}.',
    );
  }
  final view = section.view;
  if (test(view)) return view;
  throw ArgumentError(
    'Section ${section.id} is a ${section.type.name} section; its view is not '
    'a $wanted.',
  );
}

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
        // D32 §2.3 — resolved for the path this handle was reached by.
        'effectiveCategories': (_, target) =>
            (target as WebworkSectionHandle).effectiveCategories,
        'path': (_, target) => (target as WebworkSectionHandle).path,
        'parent': (_, target) => (target as WebworkSectionHandle).parent,
        'content': (_, target) =>
            Map<String, Object?>.of((target as WebworkSectionHandle).content),
        'template': (_, target) => (target as WebworkSectionHandle).template,
        'created': (_, target) => (target as WebworkSectionHandle).created,
        'modified': (_, target) => (target as WebworkSectionHandle).modified,
        'children': (_, target) => (target as WebworkSectionHandle).children,
        // §2.4 — the typed reading of this section's body. One getter rather
        // than a per-type family, because a script that has a section has not
        // yet chosen a type, and `section.view` is where it finds out.
        'view': (_, target) => (target as WebworkSectionHandle).view,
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
        'contentAs': (_, target, positional, named, typeArgs) =>
            _contentAs(target as WebworkSectionHandle, typeArgs),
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
        // D35 §4.2: a slot holding what the handle does not carry. Its other
        // members refuse; its index is true.
        'isOpaque': (_, target) => (target as WebworkChildSlot).isOpaque,
        'embedded': (_, target) => (target as WebworkChildSlot).embedded,
        'alias': (_, target) => (target as WebworkChildSlot).alias,
        'target': (_, target) => (target as WebworkChildSlot).target,
        // The reference as stored — kept intact when it resolves to nothing.
        'ref': (_, target) => (target as WebworkChildSlot).ref,
        'sectionId': (_, target) => (target as WebworkChildSlot).ref.sectionId,
        'documentLocator': (_, target) =>
            (target as WebworkChildSlot).ref.documentLocator,
      },
      methods: {
        'remove': (_, target, positional, named, typeArgs) =>
            (target as WebworkChildSlot).remove(),
      },
    );


// ── §2.4 typed content views ────────────────────────────────────────────────

/// The common base. Registered so `plainText` resolves on a view a script has
/// not narrowed to a type — which is the one thing every view can answer.
BridgedClass _contentViewBridge() => BridgedClass(
      nativeType: WebworkContentView,
      name: 'ContentView',
      getters: {
        'section': (_, target) => (target as WebworkContentView).section,
        'plainText': (_, target) => (target as WebworkContentView).plainText,
      },
      methods: {
        'toString': (_, target, positional, named, typeArgs) =>
            target.toString(),
      },
    );

/// `container`, and `dataset`'s absent write half. It answers the base surface
/// and nothing else, which is the truthful shape for a body a script has no
/// typed way to edit.
BridgedClass _bodylessViewBridge() => BridgedClass(
      nativeType: WebworkBodylessContentView,
      name: 'BodylessView',
      getters: {
        'section': (_, target) => (target as WebworkContentView).section,
        'plainText': (_, target) => (target as WebworkContentView).plainText,
      },
    );

BridgedClass _textViewBridge() => BridgedClass(
      nativeType: WebworkTextContentView,
      name: 'TextView',
      getters: {
        'section': (_, target) => (target as WebworkTextContentView).section,
        'plainText': (_, target) => (target as WebworkTextContentView).plainText,
        'blocks': (_, target) => (target as WebworkTextContentView).blocks,
        // The D32 §2.5 read: the words, one entry per block, and the two
        // joined. Both come from the D5 §7 projection, so a script reads the
        // body the same way a print does.
        'lines': (_, target) => (target as WebworkTextContentView).lines,
        'text': (_, target) => (target as WebworkTextContentView).text,
        'expandedLines': (_, target) =>
            (target as WebworkTextContentView).expandedLines,
        'expandedText': (_, target) =>
            (target as WebworkTextContentView).expandedText,
      },
      methods: {
        'appendParagraph': (_, target, positional, named, typeArgs) =>
            (target as WebworkTextContentView)
                .appendParagraph(positional[0]! as String),
        'setBlockText': (_, target, positional, named, typeArgs) =>
            (target as WebworkTextContentView).setBlockText(
          positional[0]! as int,
          positional[1]! as String,
        ),
        'insertBlock': (_, target, positional, named, typeArgs) =>
            (target as WebworkTextContentView).insertBlock(
          (named['index'] ?? positional[0])! as int,
          _requiredString(named, positional, 'type', 1),
          attributes: _plainMap(named['attributes']),
          text: named['text'] as String?,
        ),
        'removeBlock': (_, target, positional, named, typeArgs) =>
            (target as WebworkTextContentView).removeBlock(positional[0]! as int),
        'embedSection': (_, target, positional, named, typeArgs) =>
            (target as WebworkTextContentView).embedSection(
          positional[0]! as int,
          WebworkRef.parse(positional[1]! as String),
        ),
      },
    );

BridgedClass _textBlockBridge() => BridgedClass(
      nativeType: WebworkTextBlock,
      name: 'TextBlock',
      getters: {
        'index': (_, target) => (target as WebworkTextBlock).index,
        'type': (_, target) => (target as WebworkTextBlock).type,
        'id': (_, target) => (target as WebworkTextBlock).id,
        'text': (_, target) => (target as WebworkTextBlock).text,
        'attributes': (_, target) =>
            Map<String, Object?>.of((target as WebworkTextBlock).attributes),
      },
    );

BridgedClass _sheetViewBridge() => BridgedClass(
      nativeType: WebworkSheetContentView,
      name: 'SheetView',
      getters: {
        'section': (_, target) => (target as WebworkSheetContentView).section,
        'plainText': (_, target) => (target as WebworkSheetContentView).plainText,
        'rowCount': (_, target) => (target as WebworkSheetContentView).rowCount,
        'columnCount': (_, target) => (target as WebworkSheetContentView).columnCount,
        'addresses': (_, target) => (target as WebworkSheetContentView).addresses,
      },
      methods: {
        'cell': (_, target, positional, named, typeArgs) =>
            (target as WebworkSheetContentView).cell(positional[0]! as String),
        'cellAt': (_, target, positional, named, typeArgs) =>
            (target as WebworkSheetContentView)
                .cellAt(positional[0]! as int, positional[1]! as int),
        'range': (_, target, positional, named, typeArgs) =>
            (target as WebworkSheetContentView).range(
          positional[0]! as int,
          positional[1]! as int,
          positional[2]! as int,
          positional[3]! as int,
        ),
        'valueOf': (_, target, positional, named, typeArgs) =>
            (target as WebworkSheetContentView).valueOf(positional[0]! as String),
        'setValue': (_, target, positional, named, typeArgs) =>
            (target as WebworkSheetContentView)
                .setValue(positional[0]! as String, positional[1]),
        'setFormula': (_, target, positional, named, typeArgs) =>
            (target as WebworkSheetContentView).setFormula(
          positional[0]! as String,
          positional[1]! as String,
        ),
        'embedSection': (_, target, positional, named, typeArgs) =>
            (target as WebworkSheetContentView).embedSection(
          positional[0]! as String,
          WebworkRef.parse(positional[1]! as String),
        ),
        'clearCell': (_, target, positional, named, typeArgs) =>
            (target as WebworkSheetContentView).clearCell(positional[0]! as String),
        'insertRow': (_, target, positional, named, typeArgs) =>
            (target as WebworkSheetContentView).insertRow(positional[0]! as int),
        'deleteRow': (_, target, positional, named, typeArgs) =>
            (target as WebworkSheetContentView).deleteRow(positional[0]! as int),
        'insertColumn': (_, target, positional, named, typeArgs) =>
            (target as WebworkSheetContentView)
                .insertColumn(positional[0]! as int),
        'deleteColumn': (_, target, positional, named, typeArgs) =>
            (target as WebworkSheetContentView)
                .deleteColumn(positional[0]! as int),
      },
    );

BridgedClass _cellHandleBridge() => BridgedClass(
      nativeType: WebworkCellHandle,
      name: 'CellHandle',
      getters: {
        'address': (_, target) => (target as WebworkCellHandle).address,
        'raw': (_, target) => (target as WebworkCellHandle).raw,
        'value': (_, target) => (target as WebworkCellHandle).value,
        'formula': (_, target) => (target as WebworkCellHandle).formula,
        // The encoded reference rather than a bridged `WebworkRef`: a script
        // passes a ref back as the string it read, and `#uuid` is the form the
        // document itself stores.
        'ref': (_, target) => (target as WebworkCellHandle).ref?.encode(),
        'error': (_, target) => (target as WebworkCellHandle).error,
      },
      methods: {
        'toString': (_, target, positional, named, typeArgs) =>
            target.toString(),
      },
    );

BridgedClass _rangeHandleBridge() => BridgedClass(
      nativeType: WebworkRangeHandle,
      name: 'RangeHandle',
      getters: {
        'rowCount': (_, target) => (target as WebworkRangeHandle).rowCount,
        'columnCount': (_, target) =>
            (target as WebworkRangeHandle).columnCount,
        'values': (_, target) => (target as WebworkRangeHandle).values,
        'length': (_, target) => (target as WebworkRangeHandle).length,
      },
      methods: {
        'toList': (_, target, positional, named, typeArgs) =>
            (target as WebworkRangeHandle).toList(),
      },
    );

BridgedClass _todoViewBridge() => BridgedClass(
      nativeType: WebworkTodoContentView,
      name: 'TodoView',
      getters: {
        'section': (_, target) => (target as WebworkTodoContentView).section,
        'plainText': (_, target) => (target as WebworkTodoContentView).plainText,
        'items': (_, target) => (target as WebworkTodoContentView).items,
      },
      methods: {
        'item': (_, target, positional, named, typeArgs) =>
            (target as WebworkTodoContentView).item(positional[0]! as String),
        'add': (_, target, positional, named, typeArgs) =>
            (target as WebworkTodoContentView).add(
          id: _requiredString(named, positional, 'id', 0),
          title: _requiredString(named, positional, 'title', 1),
          description: named['description'] as String?,
          status: named['status'] as String? ?? 'not-started',
          priority: named['priority'] as String?,
          due: named['due'] as DateTime?,
          estimate: named['estimate'] as String?,
          tags: _plainStringList(named['tags']) ?? const [],
          index: named['index'] as int?,
        ),
        'complete': (_, target, positional, named, typeArgs) =>
            (target as WebworkTodoContentView).complete(positional[0]! as String),
        'setStatus': (_, target, positional, named, typeArgs) =>
            (target as WebworkTodoContentView).setStatus(
          positional[0]! as String,
          positional[1]! as String,
        ),
        'update': (_, target, positional, named, typeArgs) =>
            (target as WebworkTodoContentView).update(
          _requiredString(named, positional, 'id', 0),
          title: named['title'] as String?,
          description: named['description'] as String?,
          status: named['status'] as String?,
          priority: named['priority'] as String?,
          due: named['due'] as DateTime?,
          estimate: named['estimate'] as String?,
          tags: _plainStringList(named['tags']),
        ),
        'remove': (_, target, positional, named, typeArgs) =>
            (target as WebworkTodoContentView).remove(positional[0]! as String),
        'reorder': (_, target, positional, named, typeArgs) =>
            (target as WebworkTodoContentView)
                .reorder(positional[0]! as int, positional[1]! as int),
      },
    );

/// A todo item, read-only through the bridge.
///
/// Read-only because a `WebworkTodo` handed out by [WebworkTodoContentView.items] is a
/// **detached copy** — writing to it would change nothing and would look like
/// it had. Edits go through `view.update(id, …)`, which is the one path that
/// reaches the body.
BridgedClass _todoItemBridge() => BridgedClass(
      nativeType: WebworkTodo,
      name: 'TodoItem',
      getters: {
        'id': (_, target) => (target as WebworkTodo).id,
        'title': (_, target) => (target as WebworkTodo).title,
        'description': (_, target) => (target as WebworkTodo).description,
        // The wire string the document stores, for the reason `Section.type` is
        // one: bridging the enum would add a second name for every status.
        'status': (_, target) => (target as WebworkTodo).status.wire,
        'priority': (_, target) => (target as WebworkTodo).priority?.wire,
        'due': (_, target) => (target as WebworkTodo).due,
        'estimate': (_, target) => (target as WebworkTodo).estimate,
        'tags': (_, target) => List<String>.of((target as WebworkTodo).tags),
        'dependencies': (_, target) =>
            List<String>.of((target as WebworkTodo).dependencies),
        'isDone': (_, target) => (target as WebworkTodo).isDone,
      },
    );

BridgedClass _kanbanViewBridge() => BridgedClass(
      nativeType: WebworkKanbanContentView,
      name: 'KanbanView',
      getters: {
        'section': (_, target) => (target as WebworkKanbanContentView).section,
        'plainText': (_, target) => (target as WebworkKanbanContentView).plainText,
        'columnNames': (_, target) =>
            (target as WebworkKanbanContentView).columnNames,
        'columnCount': (_, target) =>
            (target as WebworkKanbanContentView).columnCount,
      },
      methods: {
        'isManualColumn': (_, target, positional, named, typeArgs) =>
            (target as WebworkKanbanContentView)
                .isManualColumn(positional[0]! as int),
        'matchOf': (_, target, positional, named, typeArgs) =>
            (target as WebworkKanbanContentView).matchOf(positional[0]! as int),
        'orderOf': (_, target, positional, named, typeArgs) =>
            (target as WebworkKanbanContentView).orderOf(positional[0]! as int),
        'renameColumn': (_, target, positional, named, typeArgs) =>
            (target as WebworkKanbanContentView).renameColumn(
          positional[0]! as int,
          positional[1]! as String,
        ),
        'moveCard': (_, target, positional, named, typeArgs) =>
            (target as WebworkKanbanContentView).moveCard(
          fromColumn: (named['fromColumn'] ?? positional[0])! as int,
          fromIndex: (named['fromIndex'] ?? positional[1])! as int,
          toColumn: (named['toColumn'] ?? positional[2])! as int,
          toIndex: (named['toIndex'] ?? positional[3])! as int,
        ),
      },
    );

BridgedClass _calendarViewBridge() => BridgedClass(
      nativeType: WebworkCalendarContentView,
      name: 'CalendarView',
      getters: {
        'section': (_, target) => (target as WebworkCalendarContentView).section,
        'plainText': (_, target) => (target as WebworkCalendarContentView).plainText,
        'appointments': (_, target) =>
            (target as WebworkCalendarContentView).appointments,
      },
      methods: {
        'appointment': (_, target, positional, named, typeArgs) =>
            (target as WebworkCalendarContentView)
                .appointment(positional[0]! as String),
        'add': (_, target, positional, named, typeArgs) =>
            (target as WebworkCalendarContentView).add(
          id: _requiredString(named, positional, 'id', 0),
          title: _requiredString(named, positional, 'title', 1),
          start: (named['start'] ?? positional[2])! as DateTime,
          end: (named['end'] ?? positional[3])! as DateTime,
          allDay: named['allDay'] as bool? ?? false,
          description: named['description'] as String?,
          location: named['location'] as String?,
        ),
        'update': (_, target, positional, named, typeArgs) =>
            (target as WebworkCalendarContentView).update(
          _requiredString(named, positional, 'id', 0),
          title: named['title'] as String?,
          description: named['description'] as String?,
          location: named['location'] as String?,
          start: named['start'] as DateTime?,
          end: named['end'] as DateTime?,
        ),
        'remove': (_, target, positional, named, typeArgs) =>
            (target as WebworkCalendarContentView).remove(positional[0]! as String),
      },
    );

BridgedClass _appointmentBridge() => BridgedClass(
      nativeType: WebworkAppointment,
      name: 'Appointment',
      getters: {
        'id': (_, target) => (target as WebworkAppointment).id,
        'title': (_, target) => (target as WebworkAppointment).title,
        'description': (_, target) => (target as WebworkAppointment).description,
        'location': (_, target) => (target as WebworkAppointment).location,
        // UTC, as stored (D9 §3.2). The local-display conversion is a UI
        // boundary and is not one a script crosses.
        'start': (_, target) => (target as WebworkAppointment).start,
        'end': (_, target) => (target as WebworkAppointment).end,
        'allDay': (_, target) => (target as WebworkAppointment).allDay,
        'recurrence': (_, target) => (target as WebworkAppointment).recurrence,
      },
    );

/// `password` — the one view whose shape is the point.
///
/// No member returns a field value, and none could: the isolate snapshot a run
/// reads withholds a password body entirely (format §7.6), so `fieldNames` is
/// empty inside a run. Registered rather than omitted so that a script asking
/// gets the honest thin answer instead of an unresolvable type.
BridgedClass _passwordViewBridge() => BridgedClass(
      nativeType: WebworkPasswordContentView,
      name: 'PasswordView',
      getters: {
        'section': (_, target) => (target as WebworkPasswordContentView).section,
        'plainText': (_, target) => (target as WebworkPasswordContentView).plainText,
        'title': (_, target) => (target as WebworkPasswordContentView).title,
        'fieldNames': (_, target) =>
            (target as WebworkPasswordContentView).fieldNames.toList()..sort(),
        'isProtected': (_, target) =>
            (target as WebworkPasswordContentView).isProtected,
      },
    );

BridgedClass _scriptViewBridge() => BridgedClass(
      nativeType: WebworkScriptContentView,
      name: 'ScriptView',
      getters: {
        'section': (_, target) => (target as WebworkScriptContentView).section,
        'plainText': (_, target) => (target as WebworkScriptContentView).plainText,
        'source': (_, target) => (target as WebworkScriptContentView).source,
        'language': (_, target) => (target as WebworkScriptContentView).language,
      },
      setters: {
        'source': (_, target, value) =>
            (target as WebworkScriptContentView).source = value! as String,
      },
    );

BridgedClass _datasetViewBridge() => BridgedClass(
      nativeType: WebworkDatasetContentView,
      name: 'DatasetView',
      getters: {
        'section': (_, target) => (target as WebworkDatasetContentView).section,
        'plainText': (_, target) => (target as WebworkDatasetContentView).plainText,
        'columnNames': (_, target) =>
            (target as WebworkDatasetContentView).columnNames,
        'rows': (_, target) => (target as WebworkDatasetContentView).rows,
        'wellFormed': (_, target) => (target as WebworkDatasetContentView).wellFormed,
        'sectionBacked': (_, target) =>
            (target as WebworkDatasetContentView).sectionBacked,
      },
    );


// ── D34 §5.4 the `formula` namespace ────────────────────────────────────────

/// The `formula` namespace, built **from the tables** rather than by hand.
///
/// Every member comes from `webworkFormulaScriptNames` or
/// `webworkFormulaRangeAliases` in core, so this bridge holds no per-function
/// code at all — which is what makes "one library, three callers" true of the
/// bridge as well as of the library. A catalog function added tomorrow appears
/// here with no edit, and no function can appear here that the grid does not
/// also have.
///
/// Arguments are normalized once, on the way in: an interpreted list becomes a
/// plain list, and a §2.4 [WebworkRangeHandle] becomes the list of its computed
/// values — which is exactly what an aggregate expects and what the grid hands
/// its own functions for a range argument.
BridgedClass _formulaNamespaceBridge() => BridgedClass(
      nativeType: WebworkFormulaNamespace,
      name: 'Formula',
      methods: {
        for (final member in WebworkFormulaNamespace.memberNames)
          member: (_, target, positional, named, typeArgs) =>
              formulaValueToDart(
            (target as WebworkFormulaNamespace).invoke(
              member,
              [for (final value in positional) _formulaArgument(value)],
            ),
          ),
        'sheet': (_, target, positional, named, typeArgs) =>
            (target as WebworkFormulaNamespace)
                .sheet(positional[0]! as String),
      },
    );

/// A `#REF!` and its siblings, as a script holds them (D7 §4.3).
///
/// An error is the one result of the `formula` namespace that is not plain
/// Dart: flattened to its token it would be text, and `CONCAT` over it would
/// succeed where it must propagate. So a script holds the value itself, can
/// ask for its token, and can hand it back as an argument.
BridgedClass _formulaErrorBridge() => BridgedClass(
      nativeType: FormulaError,
      name: 'FormulaError',
      getters: {
        'token': (_, target) => (target as FormulaError).token,
        'code': (_, target) => (target as FormulaError).code.name,
      },
      methods: {
        'toString': (_, target, positional, named, typeArgs) =>
            (target as FormulaError).token,
      },
    );

/// The D34 §5.2 cross-section sheet — `formula.sheet(ref)`. Its cells come back
/// as plain Dart, its ranges as lists, the same as every other result.
BridgedClass _formulaSheetBridge() => BridgedClass(
      nativeType: WebworkFormulaSheetReference,
      name: 'FormulaSheet',
      methods: {
        'cell': (_, target, positional, named, typeArgs) => formulaValueToDart(
              (target as WebworkFormulaSheetReference)
                  .cell(positional[0]! as int, positional[1]! as int),
            ),
        'range': (_, target, positional, named, typeArgs) =>
            formulaValueToDart(
              (target as WebworkFormulaSheetReference).range(
                positional[0]! as int,
                positional[1]! as int,
                positional[2]! as int,
                positional[3]! as int,
              ),
            ),
      },
    );

/// One formula argument, as the library expects it.
///
/// A §2.4 cell handle is its **formula value**, so a cell holding an error or a
/// section stays one rather than being flattened to null; a range handle is a
/// range of those; an interpreted list is a range of its entries. Anything else
/// is a plain value, or a [FormulaError] the script got back earlier.
Object? _formulaArgument(Object? value) {
  if (value is WebworkRangeHandle) {
    return FormulaRange([for (final cell in value) cell.formulaValue]);
  }
  if (value is WebworkCellHandle) return value.formulaValue;
  if (value is List) {
    return FormulaRange([
      for (final entry in value) formulaValueFromDart(_formulaArgument(entry)),
    ]);
  }
  return value;
}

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
