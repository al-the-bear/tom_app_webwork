/// woneqr56 — arc S18 and the D31 scope and guard.
///
/// - (1) S18 / D1 §3.1: the section's common field 11, `source` — one
///   external anchor in an open `<scheme>:<rest>` namespace, validated only as
///   a scheme and text, never on a password section, emitted after
///   `template`, round-tripped verbatim, published in the schema — and the
///   reusable ingest group, `webworkIngestGroup`.
/// - (2) D31 §2.1: `AgentScope {allowedIds?, allowedTypes, allowWrite}` on
///   the invocation.
/// - (3) D31 §2.2: one guard, gates 1 → 5 in the fixed order on reads and
///   writes alike, each denial naming its gate in the audit; gates 3 and 4
///   raise `E_OUT_OF_SCOPE`.
/// - (4) D31 §10 / §16: the D31-16 seam — nothing under `lib/src/agents/`
///   reaches the collaboration store.
/// - (5) D35 §3.1 step 4: each plain write tool call is one D2 group, inside a
///   run and outside one.
/// - (6) `agentTools.defaultScope.allowedTypes`, and `E_TRANSACTION_FAILED`
///   naming its step.
library;

import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_build_base/seams.dart';
import 'package:tom_basics/utilities.dart';
import 'package:tom_core_agent_tools/tom_core_agent_tools.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_crypto/protected_value.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';

import '../tool/package_seams.dart';
import 'support/published_schemas.dart';

const idRoot = '00000000-0000-4000-8000-0000000056a0';
const idNote = '00000000-0000-4000-8000-0000000056a1';
const idTodo = '00000000-0000-4000-8000-0000000056a2';
const idVault = '00000000-0000-4000-8000-0000000056a3';
const idScript = '00000000-0000-4000-8000-0000000056a4';
const idFolder = '00000000-0000-4000-8000-0000000056a5';
const idInFolder = '00000000-0000-4000-8000-0000000056a6';
const idTemplate = '00000000-0000-4000-8000-0000000056a7';
const idNew1 = '00000000-0000-4000-8000-0000000056b1';
const idNew2 = '00000000-0000-4000-8000-0000000056b2';
const idMissing = '00000000-0000-4000-8000-0000000056ff';
const locator = 'handbook.webwork';
final t0 = DateTime.utc(2026, 10, 5, 9);

const codec = WebworkSectionCodec();

WebworkDocument sampleDoc() => WebworkDocument.of(
  rootId: idRoot,
  sections: [
    WebworkSection(
      id: idRoot,
      headline: 'Handbook',
      type: WebworkSectionType.container,
      children: const [
        WebworkChild(ref: WebworkRef(sectionId: idNote)),
        WebworkChild(ref: WebworkRef(sectionId: idTodo)),
        WebworkChild(ref: WebworkRef(sectionId: idVault)),
        WebworkChild(ref: WebworkRef(sectionId: idScript)),
        WebworkChild(ref: WebworkRef(sectionId: idFolder)),
      ],
    ),
    WebworkSection(
      id: idNote,
      headline: 'Release notes',
      type: WebworkSectionType.text,
    ),
    WebworkSection(
      id: idTodo,
      headline: 'Chores',
      type: WebworkSectionType.todo,
    ),
    WebworkSection(
      id: idVault,
      headline: 'Router login',
      type: WebworkSectionType.password,
      content: {
        'username': 'admin',
        'password': TomProtectedValue.of('hunter2'),
      },
    ),
    WebworkSection(
      id: idScript,
      headline: 'Tidy',
      type: WebworkSectionType.script,
      content: const {'language': 'dart', 'source': 'void main() {}'},
    ),
    WebworkSection(
      id: idFolder,
      headline: 'Archive',
      type: WebworkSectionType.container,
      children: const [WebworkChild(ref: WebworkRef(sectionId: idInFolder))],
    ),
    WebworkSection(
      id: idInFolder,
      headline: 'Old notes',
      type: WebworkSectionType.text,
    ),
  ],
);

/// A DOM sink that refuses its [failAt]th command (1-based), as a model
/// refusal mid-call would.
class _FailingSink implements WebworkDomSink {
  _FailingSink(this.inner, this.failAt);

  final WebworkDomSink inner;
  final int failAt;
  int _seen = 0;

  @override
  int get mutationCount => inner.mutationCount;

  @override
  void apply(WebworkDomCommand command) {
    if (++_seen == failAt) {
      throw const WebworkDomException('refused by the test sink');
    }
    inner.apply(command);
  }
}

({
  WebworkAgentToolContext context,
  WebworkDocument document,
  AgentMemoryAuditLog audit,
})
harness({AgentScope? scope, int? failAt, bool scripts = false}) {
  final document = sampleDoc();
  final audit = AgentMemoryAuditLog();
  final WebworkDomSink local = WebworkLocalDomSink(document);
  final sink = failAt == null ? local : _FailingSink(local, failAt);
  return (
    context: WebworkAgentToolContext(
      audit: audit,
      invocation: scripts
          ? webworkAgentInvocationWithScriptExecution(
              residualRiskShown: webworkAgentResidualRiskStatement,
              scope: scope,
            )
          : webworkAgentInvocation(scope: scope),
      documents: [
        WebworkAgentDocument(
          locator: locator,
          dom: WebworkScopedDom(document, sink),
          document: document,
        ),
      ],
    ),
    document: document,
    audit: audit,
  );
}

Future<AgentToolException> refusal(
  WebworkAgentToolContext context,
  String tool,
  Map<String, Object?> arguments,
) async {
  try {
    await webworkAgentTools.invoke(context, tool, arguments);
  } on AgentToolException catch (e) {
    return e;
  }
  fail('$tool was expected to be refused');
}

AgentAuditEntry lastEntry(AgentMemoryAuditLog audit) => audit.entries.last;

void main() {
  // ── (1) field 11 ──────────────────────────────────────────────────────────

  group('WONEQR56-1 the source anchor, §3.1 field 11 (S18)', () {
    WebworkSection sourced(
      String? source, {
      WebworkSectionType type = WebworkSectionType.text,
    }) => WebworkSection(
      id: idNote,
      headline: 'Imported',
      type: type,
      created: t0,
      modified: t0,
      template: type != WebworkSectionType.password,
      source: source,
    );

    test('WONEQR56-1a: field 11 is emitted after template and read back '
        'verbatim, whatever the scheme', () {
      expect(WebworkSectionCodec.fieldOrder.last, 'source');
      expect(
        WebworkSectionCodec.fieldOrder.sublist(
          WebworkSectionCodec.fieldOrder.length - 2,
        ),
        ['template', 'source'],
      );
      for (final anchor in [
        'mail:acct/INBOX/42#2',
        'msg:signal/+491701234567/1696500000',
        'web:https://example.org/a?b=c#d',
        'ical:040000008200E00074C5B7101A82E008@example.org',
        // A scheme no build knows yet: the namespace is open.
        'x-future.v2+ext:anything at all: even colons',
      ]) {
        final fragment = codec.encode(sourced(anchor));
        final lines = fragment.trimRight().split('\n');
        expect(lines[lines.length - 2], 'template: true');
        expect(lines.last, startsWith('source: '));
        final back = codec.decode(fragment);
        expect(back.source, anchor);
        expect(codec.encode(back), fragment, reason: 'byte-for-byte: $anchor');
        expectMatchesSchema(sectionSchema, fragment, what: anchor);
      }
    });

    test('WONEQR56-1b: it is validated only as a scheme, a colon and text — '
        'in the model, the reader and the published schema', () {
      for (final bad in ['mail', ':rest', '1mail:x', 'mail:', 'ma il:x', '']) {
        expect(() => sourced(bad), throwsArgumentError, reason: bad);
        final fragment = codec
            .encode(sourced(null))
            .replaceFirst(
              'template: true\n',
              'template: true\nsource: "$bad"\n',
            );
        expect(
          () => codec.decode(fragment),
          throwsA(isA<WebworkFormatException>()),
          reason: bad,
        );
        final instance = tomYamlToPlain(codec.decodeMap(fragment));
        expect(sectionSchema.validate(instance).isValid, isFalse, reason: bad);
      }
      final number = codec
          .encode(sourced(null))
          .replaceFirst('template: true\n', 'template: true\nsource: 42\n');
      expect(
        () => codec.decode(number),
        throwsA(isA<WebworkFormatException>()),
      );
      // Absent is the ordinary case and emits nothing.
      expect(codec.toMap(sourced(null)).containsKey('source'), isFalse);
    });

    test('WONEQR56-1c: never on a password section — the writer withholds '
        'it, the reader ignores it, updateSource refuses it, the schema '
        'rejects it', () {
      final vault = sourced('mail:a/b/1', type: WebworkSectionType.password);
      expect(codec.toMap(vault).containsKey('source'), isFalse);
      final written = codec
          .encode(vault)
          .replaceFirst(RegExp(r'$'), 'source: "mail:a/b/1"\n');
      expect(codec.decode(written).source, isNull);
      expect(
        sectionSchema
            .validate(tomYamlToPlain(codec.decodeMap(written)))
            .isValid,
        isFalse,
      );
      final doc = sampleDoc();
      expect(
        () => doc.updateSource(idVault, 'mail:a/b/1'),
        throwsArgumentError,
      );
      expect(doc.sections[idVault]!.source, isNull);
    });

    test('WONEQR56-1d: both containers carry it — a bundle and a KDBX file '
        'save and reload it unchanged', () async {
      final doc = sampleDoc()..updateSource(idNote, 'mail:acct/INBOX/7');
      final medium = TomMemoryBundleMedium();
      await const WebworkBundleStore().save(doc, medium, now: t0);
      final fromBundle = await const WebworkBundleStore().load(medium);
      expect(fromBundle.sections[idNote]!.source, 'mail:acct/INBOX/7');
      expect(fromBundle.sections[idTodo]!.source, isNull);

      final key = Credentials(ProtectedValue.fromString('woneqr56'));
      final store = WebworkKdbxStore();
      final file = await store.load(
        await store.saveBytes(store.create(doc, key)),
        key,
      );
      final fromKdbx = store.read(file);
      expect(fromKdbx.sections[idNote]!.source, 'mail:acct/INBOX/7');
      expect(
        codec.encode(fromKdbx.sections[idNote]!),
        codec.encode(fromBundle.sections[idNote]!),
        reason: 'one fragment, both containers',
      );
    });

    test('WONEQR56-1e: updateSource is an ordinary undoable metaChanged '
        'edit; null clears it', () async {
      final doc = sampleDoc();
      final undo = WebworkUndoStack(doc);
      final kinds = <WebworkChangeKind>[];
      doc.changes.listen((e) => kinds.add(e.kind));
      doc.updateSource(idNote, 'web:https://example.org/');
      await Future<void>.delayed(Duration.zero);
      expect(doc.sections[idNote]!.source, 'web:https://example.org/');
      expect(kinds, [WebworkChangeKind.metaChanged]);
      expect(
        doc.updateSource(idNote, 'web:https://example.org/'),
        isNull,
        reason: 'no change, no entry',
      );
      expect(() => doc.updateSource(idNote, 'no scheme'), throwsArgumentError);
      doc.updateSource(idNote, null);
      expect(doc.sections[idNote]!.source, isNull);
      expect(undo.undoCount, 2);
      await undo.undo();
      expect(doc.sections[idNote]!.source, 'web:https://example.org/');
      await undo.undo();
      expect(doc.sections[idNote]!.source, isNull);
    });

    test('WONEQR56-1f: webworkIngestGroup creates and anchors a batch as one '
        'Undo, nested items included', () async {
      final doc = sampleDoc();
      final undo = WebworkUndoStack(doc);
      final created = webworkIngestGroup(doc, const [
        WebworkIngestItem(
          id: idNew1,
          type: WebworkSectionType.text,
          headline: 'Re: plans',
          source: 'mail:acct/INBOX/42',
          parentId: idRoot,
        ),
        WebworkIngestItem(
          id: idNew2,
          type: WebworkSectionType.text,
          headline: 'Attachment',
          source: 'mail:acct/INBOX/42#2',
          parentId: idNew1,
        ),
      ], label: 'Import mail');
      expect([for (final s in created) s.id], [idNew1, idNew2]);
      expect(doc.sections[idNew1]!.source, 'mail:acct/INBOX/42');
      expect(doc.sections[idNew2]!.source, 'mail:acct/INBOX/42#2');
      expect(doc.sections[idNew1]!.children.single.ref.sectionId, idNew2);
      expect(undo.undoCount, 1);
      expect(undo.manager.nextUndoLabel, 'Import mail');
      await undo.undo();
      expect(doc.sections.containsKey(idNew1), isFalse);
      expect(doc.sections.containsKey(idNew2), isFalse);
      expect(doc.sections[idRoot]!.children, hasLength(5));
    });

    test('WONEQR56-1g: a batch that fails part-way leaves nothing, and one '
        'that asks for an anchored password section is refused before any '
        'write', () {
      final doc = sampleDoc();
      final undo = WebworkUndoStack(doc);
      final before = codec.encode(doc.sections[idRoot]!);
      expect(
        () => webworkIngestGroup(doc, const [
          WebworkIngestItem(
            id: idNew1,
            type: WebworkSectionType.text,
            source: 'web:https://a.example/',
            parentId: idRoot,
          ),
          WebworkIngestItem(
            id: idNew2,
            type: WebworkSectionType.text,
            source: 'web:https://b.example/',
            parentId: idMissing,
          ),
        ]),
        throwsA(anything),
      );
      expect(doc.sections.containsKey(idNew1), isFalse);
      expect(codec.encode(doc.sections[idRoot]!), before);
      expect(undo.undoCount, 0);

      for (final bad in const [
        WebworkIngestItem(
          id: idNew1,
          type: WebworkSectionType.password,
          source: 'mail:a/b/1',
        ),
        WebworkIngestItem(
          id: idNew1,
          type: WebworkSectionType.text,
          source: 'not an anchor',
        ),
      ]) {
        expect(() => webworkIngestGroup(doc, [bad]), throwsArgumentError);
        expect(doc.sections.containsKey(idNew1), isFalse);
      }
      expect(undo.undoCount, 0);
    });

    test(
      'WONEQR56-1h: inside an enclosing group the ingest is a step of it',
      () async {
        final doc = sampleDoc();
        final undo = WebworkUndoStack(doc);
        doc.runGroup('Triage', () {
          doc.updateHeadline(idNote, 'Triaged');
          webworkIngestGroup(doc, const [
            WebworkIngestItem(
              id: idNew1,
              type: WebworkSectionType.todo,
              source: 'mail:acct/INBOX/9',
              parentId: idRoot,
            ),
          ]);
        });
        expect(undo.undoCount, 1);
        await undo.undo();
        expect(doc.sections[idNote]!.headline, 'Release notes');
        expect(doc.sections.containsKey(idNew1), isFalse);
      },
    );

    test('WONEQR56-1i: a stamped template copy carries no anchor — an anchor '
        'names one external object', () {
      final doc = sampleDoc()
        ..attachSection(
          WebworkSection(
            id: idTemplate,
            headline: 'Meeting',
            type: WebworkSectionType.text,
            template: true,
            source: 'ical:meeting-uid@example.org',
          ),
        );
      final copy = webworkInstantiateTemplate(
        document: doc,
        templateId: idTemplate,
        parentId: idRoot,
        newId: () => idNew1,
      );
      expect(doc.sections[copy]!.source, isNull);
      expect(doc.sections[idTemplate]!.source, 'ical:meeting-uid@example.org');
    });
  });

  // ── (2) the scope ─────────────────────────────────────────────────────────

  group('WONEQR56-2 AgentScope on the invocation (D31 §2.1)', () {
    test('WONEQR56-2a: immutable, unbounded by default, password '
        'inexpressible', () {
      final scope = webworkScope();
      expect(scope.allowedIds, isNull);
      expect(webworkScopeTypesOf(scope), webworkScopeTypes);
      expect(scope.allowWrite, isTrue);
      expect(webworkScopeCoversWholeHandle(scope), isTrue);
      expect(webworkScopeTypes, isNot(contains(WebworkSectionType.password)));
      expect(webworkScopeTypes, contains(WebworkSectionType.unknown));
      expect(
        () => webworkScope(allowedTypes: {WebworkSectionType.password}),
        throwsArgumentError,
      );
      final ids = {idNote};
      final narrowed = webworkScope(allowedIds: ids);
      ids.add(idTodo);
      expect(narrowed.allowedIds, {idNote}, reason: 'copied when minted');
      expect(() => narrowed.allowedIds!.add(idTodo), throwsUnsupportedError);
      expect(() => narrowed.allowedKinds!.clear(), throwsUnsupportedError);
      expect(webworkScopeCoversWholeHandle(narrowed), isFalse);
    });

    test('WONEQR56-2b: the invocation carries the scope it was minted with, '
        'or the default scope with any id', () {
      final explicit = webworkScope(allowedIds: {idNote}, allowWrite: false);
      expect(webworkAgentInvocation(scope: explicit).scope, same(explicit));
      const settings = WebworkAgentToolSettings(
        defaultScope: WebworkAgentDefaultScope(
          allowWrite: false,
          allowedTypes: {WebworkSectionType.text},
        ),
      );
      final minted = webworkAgentInvocation(settings: settings).scope;
      expect(minted.allowWrite, isFalse);
      expect(webworkScopeTypesOf(minted), {WebworkSectionType.text});
      expect(minted.allowedIds, isNull);
      final granted = webworkAgentInvocationWithScriptExecution(
        residualRiskShown: webworkAgentResidualRiskStatement,
        settings: settings,
      ).scope;
      expect(webworkScopeTypesOf(granted), {WebworkSectionType.text});
    });
  });

  // ── (3) the guard ─────────────────────────────────────────────────────────

  group('WONEQR56-3 one guard, gates 1 → 5 in the fixed order (D31 §2.2)', () {
    WebworkSection section(String id) => sampleDoc().sections[id]!;

    test('WONEQR56-3a: the pure guard — each gate in its place', () {
      final vault = webworkGuardTarget(section(idVault));
      final note = webworkGuardTarget(section(idNote));
      final todo = webworkGuardTarget(section(idTodo));
      final everything = webworkScope(
        allowedIds: {idVault, idNote},
        allowWrite: false,
      );
      // Gate 1 before any grant, even one that names the id; reads too.
      expect(
        agentGuard(everything, vault, write: false),
        AgentScopeGate.excluded,
      );
      expect(
        agentGuard(everything, vault, write: true),
        AgentScopeGate.excluded,
      );
      // Gate 2 for writes only.
      expect(agentGuard(everything, note, write: true), AgentScopeGate.write);
      expect(agentGuard(everything, note, write: false), isNull);
      // Gate 3 before gate 4: a target outside both reports the type.
      final textOnly = webworkScope(
        allowedIds: {idNote},
        allowedTypes: {WebworkSectionType.text},
      );
      expect(agentGuard(textOnly, todo, write: false), AgentScopeGate.kind);
      // Gate 2 before gate 3.
      final readTextOnly = webworkScope(
        allowedTypes: {WebworkSectionType.text},
        allowWrite: false,
      );
      expect(agentGuard(readTextOnly, todo, write: true), AgentScopeGate.write);
      // Gate 4.
      final noteOnly = webworkScope(allowedIds: {idNote});
      expect(
        agentGuard(
          noteOnly,
          webworkGuardTarget(section(idInFolder)),
          write: false,
        ),
        AgentScopeGate.id,
      );
      // Gate 5.
      expect(agentGuard(noteOnly, note, write: true), isNull);
      // A new section is admitted through its parent.
      expect(
        agentGuard(
          noteOnly,
          webworkCreatingTarget(WebworkSectionType.text, parentId: idNote),
          write: true,
        ),
        isNull,
      );
      expect(
        agentGuard(
          noteOnly,
          webworkCreatingTarget(WebworkSectionType.text),
          write: true,
        ),
        AgentScopeGate.id,
      );
      expect([for (final g in AgentScopeGate.values) g.number], [1, 2, 3, 4]);
    });

    test('WONEQR56-3b: gate 1 before gate 2 — a read-only write naming a '
        'password section is refused as absent, not as read-only', () async {
      final h = harness(scope: webworkScope(allowWrite: false));
      final e = await refusal(h.context, 'webwork_delete_section', {
        'sectionId': idVault,
      });
      expect(e.code, AgentToolErrorCode.notFound);
      expect(e.toMap(), {
        'code': 'E_NOT_FOUND',
        'message': 'No such section.',
      }, reason: 'identical to an unknown id (D35 §4.3)');
      expect(lastEntry(h.audit).gate, 1);
      expect(lastEntry(h.audit).denyReason, webworkAuditPasswordExcluded);
      expect(h.document.sections.containsKey(idVault), isTrue);

      final unknown = await refusal(h.context, 'webwork_delete_section', {
        'sectionId': idMissing,
      });
      expect(unknown.toMap(), e.toMap());
      expect(
        lastEntry(h.audit).gate,
        isNull,
        reason: 'an unknown id is no gate\'s refusal',
      );
    });

    test('WONEQR56-3c: gate 1 holds for a read even when the scope names the '
        'id', () async {
      final h = harness(scope: webworkScope(allowedIds: {idVault, idRoot}));
      final e = await refusal(h.context, 'webwork_get_section', {
        'sectionId': idVault,
      });
      expect(e.code, AgentToolErrorCode.notFound);
      expect(lastEntry(h.audit).gate, 1);
    });

    test('WONEQR56-3d: gate 2 — every write tool refuses under a read-only '
        'scope, reads do not', () async {
      final h = harness(scope: webworkScope(allowWrite: false));
      for (final (tool, args) in [
        ('webwork_update_section', {'sectionId': idNote, 'headline': 'x'}),
        ('webwork_delete_section', {'sectionId': idNote}),
        (
          'webwork_create_section',
          {'type': 'text', 'headline': 'x', 'parentId': idRoot},
        ),
        ('webwork_create_section', {'type': 'text', 'headline': 'x'}),
        (
          'webwork_move_section',
          {
            'sectionId': idInFolder,
            'fromParentId': idFolder,
            'toParentId': idRoot,
            'toIndex': 0,
          },
        ),
        (
          'webwork_create_script_section',
          {'headline': 'x', 'source': 'void main() {}'},
        ),
      ]) {
        final e = await refusal(h.context, tool, args);
        expect(e.code, AgentToolErrorCode.readOnly, reason: tool);
        expect(lastEntry(h.audit).gate, 2, reason: tool);
        expect(lastEntry(h.audit).denyReason, 'read-only');
      }
      expect(h.document.sections[idNote]!.headline, 'Release notes');
      final read = await webworkAgentTools.invoke(
        h.context,
        'webwork_get_section',
        {'sectionId': idNote},
      );
      expect((read! as Map)['headline'], 'Release notes');
    });

    test('WONEQR56-3e: gate 3 — a type outside the scope is E_OUT_OF_SCOPE '
        'naming the gate and never the type, on reads and writes', () async {
      final h = harness(
        scope: webworkScope(
          allowedTypes: {WebworkSectionType.container, WebworkSectionType.text},
        ),
      );
      for (final (tool, args) in [
        ('webwork_get_section', {'sectionId': idTodo}),
        ('webwork_update_section', {'sectionId': idTodo, 'headline': 'x'}),
        ('webwork_delete_section', {'sectionId': idTodo}),
        (
          'webwork_create_section',
          {'type': 'kanban', 'headline': 'x', 'parentId': idRoot},
        ),
      ]) {
        final e = await refusal(h.context, tool, args);
        expect(e.code, AgentToolErrorCode.outOfScope, reason: tool);
        expect(e.message, contains('gate 3'));
        for (final type in WebworkSectionType.values) {
          expect(e.message, isNot(contains(type.name)), reason: '$tool §3.6');
        }
        expect(lastEntry(h.audit).gate, 3, reason: tool);
        expect(lastEntry(h.audit).denyReason, 'type-out-of-scope');
      }
      expect(h.document.sections[idTodo]!.headline, 'Chores');
      await webworkAgentTools.invoke(h.context, 'webwork_update_section', {
        'sectionId': idNote,
        'headline': 'In scope',
      });
      expect(h.document.sections[idNote]!.headline, 'In scope');
    });

    test('WONEQR56-3f: gate 4 — an id outside the scope is E_OUT_OF_SCOPE; a '
        'new section is admitted through an admitted parent only', () async {
      final h = harness(scope: webworkScope(allowedIds: {idNote, idFolder}));
      for (final (tool, args) in [
        ('webwork_get_section', {'sectionId': idTodo}),
        ('webwork_update_section', {'sectionId': idTodo, 'headline': 'x'}),
        ('webwork_create_section', {'type': 'text', 'headline': 'x'}),
        (
          'webwork_create_section',
          {'type': 'text', 'headline': 'x', 'parentId': idRoot},
        ),
        // A move writes three targets: the section and both child lists.
        (
          'webwork_move_section',
          {
            'sectionId': idInFolder,
            'fromParentId': idFolder,
            'toParentId': idNote,
            'toIndex': 0,
          },
        ),
      ]) {
        final e = await refusal(h.context, tool, args);
        expect(e.code, AgentToolErrorCode.outOfScope, reason: tool);
        expect(e.message, contains('gate 4'));
        expect(lastEntry(h.audit).gate, 4, reason: tool);
        expect(lastEntry(h.audit).denyReason, 'id-out-of-scope');
      }
      final made = await webworkAgentTools.invoke(
        h.context,
        'webwork_create_section',
        {'type': 'text', 'headline': 'Under the folder', 'parentId': idFolder},
      );
      final id = (made! as Map)['sectionId'] as String;
      expect(h.document.sections[idFolder]!.children.last.ref.sectionId, id);
    });

    test('WONEQR56-3g: enumerating reads leave out what the guard refuses — '
        'search and the table of contents', () async {
      final h = harness(
        scope: webworkScope(allowedIds: {idRoot, idFolder, idInFolder}),
      );
      final found = await webworkAgentTools.invoke(
        h.context,
        'webwork_find_sections',
        {'query': 'notes'},
      );
      expect(
        [for (final e in found! as List) (e as Map)['sectionId']],
        [idInFolder],
        reason: '"Release notes" is out of scope; "Old notes" is not',
      );
      final toc = await webworkAgentTools.invoke(
        h.context,
        'webwork_get_toc',
        const <String, Object?>{},
      );
      expect(
        {for (final e in toc! as List) (e as Map)['sectionId']},
        {idRoot, idFolder, idInFolder},
      );
      final e = await refusal(h.context, 'webwork_get_toc', {'rootId': idNote});
      expect(e.code, AgentToolErrorCode.outOfScope);
      expect(lastEntry(h.audit).gate, 4);

      final typed = harness(
        scope: webworkScope(allowedTypes: {WebworkSectionType.container}),
      );
      final none = await webworkAgentTools.invoke(
        typed.context,
        'webwork_find_sections',
        {'query': 'notes'},
      );
      expect(none, isEmpty);
    });

    test('WONEQR56-3h: a script run reaches the whole handle, so a narrowed '
        'scope refuses it at the gate it narrows — before consent', () async {
      final byType = harness(
        scope: webworkScope(allowedTypes: {WebworkSectionType.script}),
      );
      var e = await refusal(byType.context, 'webwork_run_script', {
        'sectionId': idScript,
      });
      expect(e.code, AgentToolErrorCode.outOfScope);
      expect(lastEntry(byType.audit).gate, 3);
      e = await refusal(byType.context, 'webwork_create_script_section', {
        'headline': 'x',
        'source': 'void main() {}',
        'run': true,
      });
      expect(
        e.code,
        AgentToolErrorCode.outOfScope,
        reason: 'not E_SCRIPT_EXECUTION_DISABLED: the scope is asked first',
      );
      expect(lastEntry(byType.audit).gate, 3);

      final byId = harness(
        scope: webworkScope(allowedIds: {idScript}),
        scripts: true,
      );
      e = await refusal(byId.context, 'webwork_run_script', {
        'sectionId': idScript,
      });
      expect(e.code, AgentToolErrorCode.outOfScope);
      expect(lastEntry(byId.audit).gate, 4);
      expect(byId.document.sections.length, sampleDoc().sections.length);
    });
  });

  // ── (4) the D31-16 seam ───────────────────────────────────────────────────

  group('WONEQR56-4 the D31-16 seam: agents never reach the collaboration '
      'store', () {
    final webworkRoot = resolveWebworkRoot(Directory.current.path);

    test('WONEQR56-4a: the real tree holds, and the check looked at '
        'something', () {
      expect(auditAgentCollaborationReach(webworkRoot), isEmpty);
      expect(
        auditAllSeams(
          webworkRoot: webworkRoot,
          workspaceRoot: resolveWorkspaceRoot(webworkRoot),
        ).where((v) => v.seam == 'D31-16'),
        isEmpty,
      );
      final store = File(
        p.join(
          webworkRoot,
          'tom_webwork_core',
          collaborationTree,
          'annotation_store.dart',
        ),
      ).readAsStringSync();
      expect(store, contains('class WebworkAnnotationStore'));
    });

    test('WONEQR56-4b: and it would notice — an agents file importing or '
        'naming the store is a D31-16 violation', () {
      final workspaceRoot = resolveWorkspaceRoot(webworkRoot);
      final root = Directory(p.join(workspaceRoot, 'ztmp', 'woneqr56', 'tree'));
      if (root.existsSync()) root.deleteSync(recursive: true);
      addTearDown(() {
        if (root.existsSync()) root.deleteSync(recursive: true);
      });
      final agents = p.join(root.path, 'agents');
      final collaboration = p.join(root.path, 'collaboration');
      File(p.join(collaboration, 'store.dart'))
        ..createSync(recursive: true)
        ..writeAsStringSync(
          'abstract class WebworkAnnotationStore {}\n'
          'void webworkWriteAnnotation(Object a) {}\n',
        );
      File(p.join(agents, 'clean.dart'))
        ..createSync(recursive: true)
        ..writeAsStringSync(
          "import '../model/section.dart';\n"
          '// WebworkAnnotationStore is named in a comment only.\n'
          'final x = 1;\n',
        );
      expect(
        agentCollaborationViolations(
          agentsDirectory: agents,
          collaborationDirectory: collaboration,
        ),
        isEmpty,
      );
      File(p.join(agents, 'crossing.dart')).writeAsStringSync(
        "import '../collaboration/store.dart';\n"
        "import 'package:tom_webwork_core/tom_webwork_core.dart';\n"
        'void f(WebworkAnnotationStore s) => webworkWriteAnnotation(s);\n',
      );
      final violations = agentCollaborationViolations(
        agentsDirectory: agents,
        collaborationDirectory: collaboration,
      );
      expect({for (final v in violations) v.seam}, {'D31-16'});
      expect(
        violations,
        hasLength(4),
        reason: 'two imports and two names, each reported',
      );
      expect(
        violations.every((v) => v.message.contains('crossing.dart')),
        isTrue,
      );
    });
  });

  // ── (5) a group per write call ────────────────────────────────────────────

  group('WONEQR56-5 each plain write tool call is one D2 group (D35 §3.1 '
      'step 4)', () {
    test('WONEQR56-5a: outside a run, a call that writes three fields is one '
        'undo entry', () async {
      final h = harness();
      final undo = WebworkUndoStack(h.document);
      await webworkAgentTools.invoke(h.context, 'webwork_update_section', {
        'sectionId': idNote,
        'headline': 'New',
        'content': {'format': 'appflowy-doc/1', 'blocks': <Object?>[]},
        'categories': ['+release'],
      });
      expect(undo.undoCount, 1);
      expect(undo.manager.nextUndoLabel, 'Agent: update section');
      await undo.undo();
      final note = h.document.sections[idNote]!;
      expect(note.headline, 'Release notes');
      expect(note.content, isEmpty);
      expect(note.categories, isEmpty);
    });

    test('WONEQR56-5b: inside a run the calls\' groups nest into the run\'s '
        'one entry', () async {
      final h = harness();
      final undo = WebworkUndoStack(h.document);
      await h.context.runAtomically('Agent run', () async {
        await webworkAgentTools.invoke(h.context, 'webwork_update_section', {
          'sectionId': idNote,
          'headline': 'A',
          'categories': ['+a'],
        });
        await webworkAgentTools.invoke(h.context, 'webwork_create_section', {
          'type': 'todo',
          'headline': 'B',
          'parentId': idRoot,
        });
      });
      expect(undo.undoCount, 1);
      expect(undo.manager.nextUndoLabel, 'Agent run');
      await undo.undo();
      expect(h.document.sections[idNote]!.headline, 'Release notes');
      expect(h.document.sections.length, sampleDoc().sections.length);
    });

    test('WONEQR56-5c: a call over a replica opens no group — its writes are '
        'the owner\'s run group\'s to roll back', () async {
      final replica = sampleDoc();
      final forwarded = <WebworkDomCommand>[];
      final context = WebworkAgentToolContext(
        audit: AgentMemoryAuditLog(),
        invocation: webworkAgentInvocation(),
        documents: [
          WebworkAgentDocument(
            locator: locator,
            dom: WebworkScopedDom(
              replica,
              WebworkReplicaDomSink(replica, forwarded.add),
            ),
            document: replica,
            replica: true,
          ),
        ],
      );
      final undo = WebworkUndoStack(replica);
      await webworkAgentTools.invoke(context, 'webwork_update_section', {
        'sectionId': idNote,
        'headline': 'A',
        'categories': ['+a'],
      });
      expect(forwarded, hasLength(2));
      expect(
        undo.undoCount,
        2,
        reason: 'no call group on a replica: each write stands alone there',
      );
    });
  });

  // ── (6) defaultScope.allowedTypes, and E_TRANSACTION_FAILED's step ────────

  group('WONEQR56-6 agentTools.defaultScope.allowedTypes and the failed '
      'step of E_TRANSACTION_FAILED', () {
    test('WONEQR56-6a: allowedTypes round-trips in the format\'s order and '
        'refuses what a scope cannot name', () {
      const narrowed = WebworkAgentToolSettings(
        defaultScope: WebworkAgentDefaultScope(
          allowedTypes: {WebworkSectionType.todo, WebworkSectionType.text},
        ),
      );
      expect(
        narrowed.encode(),
        'defaultScope:\n  allowedTypes:\n    - text\n    - todo\n',
      );
      expect(WebworkAgentToolSettings.decode(narrowed.encode()), narrowed);
      expect(WebworkAgentToolSettings.defaults.toMap(), isEmpty);
      for (final bad in [
        'defaultScope: {allowedTypes: [password]}',
        'defaultScope: {allowedTypes: [unknown]}',
        'defaultScope: {allowedTypes: [spreadsheets]}',
        'defaultScope: {allowedTypes: text}',
        'defaultScope: {allowedTypes: [1]}',
      ]) {
        expect(
          () => WebworkAgentToolSettings.decode(bad),
          throwsA(isA<WebworkFormatException>()),
          reason: bad,
        );
      }
      expect(
        WebworkAgentDefaultScope.nameableTypes,
        isNot(contains(WebworkSectionType.password)),
      );
      expect(
        WebworkAgentDefaultScope.nameableTypes,
        isNot(contains(WebworkSectionType.unknown)),
      );
    });

    test('WONEQR56-6b: the setting reaches gate 3 through a minted '
        'invocation', () async {
      final document = sampleDoc();
      final context = WebworkAgentToolContext(
        audit: AgentMemoryAuditLog(),
        invocation: webworkAgentInvocation(
          settings: const WebworkAgentToolSettings(
            defaultScope: WebworkAgentDefaultScope(
              allowedTypes: {WebworkSectionType.text},
            ),
          ),
        ),
        documents: [
          WebworkAgentDocument(
            locator: locator,
            dom: WebworkScopedDom(document, WebworkLocalDomSink(document)),
            document: document,
          ),
        ],
      );
      final e = await refusal(context, 'webwork_update_section', {
        'sectionId': idTodo,
        'headline': 'x',
      });
      expect(e.code, AgentToolErrorCode.outOfScope);
      await webworkAgentTools.invoke(context, 'webwork_update_section', {
        'sectionId': idNote,
        'headline': 'ok',
      });
      expect(document.sections[idNote]!.headline, 'ok');
    });

    test('WONEQR56-6c: E_TRANSACTION_FAILED names the failed step, and the '
        'call\'s earlier steps are rolled back with it', () async {
      final h = harness(failAt: 2);
      final undo = WebworkUndoStack(h.document);
      final e = await refusal(h.context, 'webwork_update_section', {
        'sectionId': idNote,
        'headline': 'Half',
        'categories': ['+half'],
      });
      expect(e.code, AgentToolErrorCode.transactionFailed);
      expect(e.step, 2);
      expect(e.message, contains('Step 2'));
      expect(e.toMap()['step'], 2);
      expect(
        h.document.sections[idNote]!.headline,
        'Release notes',
        reason: 'step 1 was rolled back with the call',
      );
      expect(undo.undoCount, 0);
      final entries = h.audit.entries;
      expect(entries.first.op, 'updateHeadline');
      expect(entries.first.outcome, AgentAuditOutcome.rolledBack);
      expect(entries.last.outcome, AgentAuditOutcome.failed);
    });
  });
}
