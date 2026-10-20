/// woneprpd139 — the D35 §6 audit trail.
///
/// Every tool call leaves an entry, applied or denied; the entry is the D31 §4
/// shape; a denial records its true reason even where the caller was told
/// `E_NOT_FOUND`; no entry carries document content; and the trail persists
/// through a device-local stream with retention.
library;

import 'dart:convert';

import 'package:test/test.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

const idRoot = '00000000-0000-4000-8000-000000001390';
const idNote = '00000000-0000-4000-8000-000000001391';
const idSecret = '00000000-0000-4000-8000-000000001392';
const idFolder = '00000000-0000-4000-8000-000000001393';
const idInnerSecret = '00000000-0000-4000-8000-000000001394';
const idNever = '00000000-0000-4000-8000-00000000139f';

/// Text that must never reach the trail.
const bodySentinel = 'SENTINEL-BODY-d139';
const headlineSentinel = 'SENTINEL-HEADLINE-d139';

WebworkDocument sampleDoc() => WebworkDocument(rootId: idRoot)
  ..attachSection(
    WebworkSection(
      id: idRoot,
      headline: 'Handbook',
      type: WebworkSectionType.container,
      children: const [
        WebworkChild(ref: WebworkRef.section(idNote)),
        WebworkChild(ref: WebworkRef.section(idSecret)),
        WebworkChild(ref: WebworkRef.section(idFolder)),
      ],
    ),
  )
  ..attachSection(
    WebworkSection(
      id: idNote,
      headline: 'Release notes',
      type: WebworkSectionType.text,
    ),
  )
  ..attachSection(
    WebworkSection(
      id: idSecret,
      headline: 'Bank login',
      type: WebworkSectionType.password,
      content: {'UserName': 'alexis', 'Password': 'hunter2'},
    ),
  )
  ..attachSection(
    WebworkSection(
      id: idFolder,
      headline: 'Accounts',
      type: WebworkSectionType.container,
      children: const [WebworkChild(ref: WebworkRef.section(idInnerSecret))],
    ),
  )
  ..attachSection(
    WebworkSection(
      id: idInnerSecret,
      headline: 'Mail login',
      type: WebworkSectionType.password,
      content: {'UserName': 'alexis', 'Password': 'hunter3'},
    ),
  );

({
  WebworkAgentToolContext context,
  WebworkDocument document,
  WebworkMemoryAuditLog audit,
})
harness({bool readOnly = false}) {
  final document = sampleDoc();
  final audit = WebworkMemoryAuditLog();
  return (
    context: WebworkAgentToolContext(
      audit: audit,
      invocation: WebworkAgentInvocation.mint(
          scope: WebworkScope(allowWrite: !readOnly)),
      documents: [
        WebworkAgentDocument(
          locator: 'handbook.webwork',
          dom: WebworkScopedDom(document, WebworkLocalDomSink(document)),
          document: document,
        ),
      ],
    ),
    document: document,
    audit: audit,
  );
}

Object? call(
  WebworkAgentToolContext context,
  String name, [
  Map<String, Object?> arguments = const {},
]) => webworkAgentTools.invoke(context, name, arguments);

WebworkAgentToolException refusal(void Function() body) {
  try {
    body();
  } on WebworkAgentToolException catch (e) {
    return e;
  }
  fail('expected a refusal');
}

void main() {
  group(
    'WONEPRPD139 an applied call and a denied call both leave an entry',
    () {
      test(
        'WONEPRPD139-1: a read is one applied entry, in the D31 §4 shape',
        () {
          final h = harness();
          call(h.context, 'webwork_get_section', {'sectionId': idNote});

          final entry = h.audit.entries.single;
          expect(entry.toolName, 'webwork_get_section');
          expect(
            entry.op,
            'webwork_get_section',
            reason: 'a non-mutating call is named by its tool',
          );
          expect(entry.targetId, idNote);
          expect(entry.documentLocator, 'handbook.webwork');
          expect(entry.entry, WebworkAuditEntryPoint.agent);
          expect(entry.scopeId, h.context.invocation.invocationId);
          expect(entry.allowed, isTrue);
          expect(entry.denyReason, isNull);
          expect(entry.undoRef, -1);
          expect(entry.outcome, WebworkAuditOutcome.applied);
          expect(entry.opId, 1);
          // The D31 §4 fields, each present by name.
          expect(
            entry.toMap().keys,
            containsAll([
              'opId',
              'op',
              'targetId',
              'entry',
              'scopeId',
              'allowed',
              'undoRef',
              'appliedAt',
              'toolName',
              'outcome',
            ]),
          );
        },
      );

      test(
        'WONEPRPD139-2: a write is one entry per D2 operation, each with its '
        'place in the undo chain',
        () {
          final h = harness();
          call(h.context, 'webwork_update_section', {
            'sectionId': idNote,
            'headline': 'Renamed',
            'content': {'blocks': []},
          });
          call(h.context, 'webwork_update_section', {
            'sectionId': idNote,
            'headline': 'Renamed again',
          });

          final entries = h.audit.entries;
          expect(
            [for (final e in entries) e.op],
            ['updateHeadline', 'updateContent', 'updateHeadline'],
          );
          expect([for (final e in entries) e.undoRef], [0, 1, 2]);
          expect([for (final e in entries) e.opId], [1, 2, 3]);
          expect(entries.every((e) => e.targetId == idNote), isTrue);
          expect(
            entries.every((e) => e.toolName == 'webwork_update_section'),
            isTrue,
          );
        },
      );

      test(
        'WONEPRPD139-3: a denied write leaves a denied entry with its reason',
        () {
          final h = harness(readOnly: true);
          final e = refusal(
            () => call(h.context, 'webwork_delete_section', {
              'sectionId': idNote,
            }),
          );
          expect(e.code, WebworkAgentErrorCode.readOnly);

          final entry = h.audit.entries.single;
          expect(entry.allowed, isFalse);
          expect(entry.outcome, WebworkAuditOutcome.denied);
          expect(entry.denyReason, 'read-only');
          expect(entry.undoRef, -1);
          expect(entry.targetId, idNote);
          expect(h.document.sections[idNote], isNotNull);
        },
      );

      test('WONEPRPD139-4: a call refused by its own schema, and one naming no '
          'tool at all, are recorded too', () {
        final h = harness();
        refusal(() => call(h.context, 'webwork_get_section', {'nope': 1}));
        refusal(() => call(h.context, 'webwork_drop_database', {}));

        expect(
          [for (final e in h.audit.entries) e.denyReason],
          ['invalid-argument', 'invalid-argument'],
        );
        expect(h.audit.entries.last.toolName, 'webwork_drop_database');
      });
    },
  );

  group('WONEPRPD139 the true reason (§4.3)', () {
    test('WONEPRPD139-5: a password section is not-found to the caller and '
        'password-excluded to the trail', () {
      final h = harness();
      final hidden = refusal(
        () => call(h.context, 'webwork_get_section', {'sectionId': idSecret}),
      );
      final unknown = refusal(
        () => call(h.context, 'webwork_get_section', {'sectionId': idNever}),
      );

      // The surface is identical…
      expect(hidden.toMap(), unknown.toMap());
      expect(hidden.toString(), unknown.toString());
      // …and the trail is not.
      expect(
        [for (final e in h.audit.entries) e.denyReason],
        [webworkAuditPasswordExcluded, 'not-found'],
      );
    });

    test('WONEPRPD139-6: a write reaching a password section says visibility '
        'to the caller and password-excluded to the trail', () {
      final h = harness();
      final e = refusal(
        () =>
            call(h.context, 'webwork_delete_section', {'sectionId': idFolder}),
      );
      expect(e.code, WebworkAgentErrorCode.subtreeNotFullyVisible);
      expect(e.message.toLowerCase(), isNot(contains('password')));

      expect(h.audit.entries.single.denyReason, webworkAuditPasswordExcluded);
      expect(h.document.sections[idFolder], isNotNull);
    });
  });

  group('WONEPRPD139 completeness (§6.3)', () {
    test('WONEPRPD139-7: every tool in the registry leaves exactly one entry '
        'per call, whatever the call', () {
      for (final tool in webworkAgentTools.tools) {
        final h = harness();
        final before = h.audit.entries.length;
        try {
          // Malformed for every tool: an argument no schema declares.
          call(h.context, tool.name, {'__undeclared': true});
        } on WebworkAgentToolException {
          // expected
        }
        expect(h.audit.entries.length, before + 1, reason: tool.name);
        expect(h.audit.entries.last.toolName, tool.name);
      }
    });

    test('WONEPRPD139-8: opIds are monotonic across calls and batches', () {
      final h = harness();
      call(h.context, 'webwork_list_documents');
      call(h.context, 'webwork_update_section', {
        'sectionId': idNote,
        'headline': 'A',
        'content': {'blocks': []},
      });
      refusal(
        () => call(h.context, 'webwork_get_section', {'sectionId': idNever}),
      );
      final ids = [for (final e in h.audit.entries) e.opId];
      expect(ids, [1, 2, 3, 4]);
    });

    test('WONEPRPD139-9: a call that fails part-way keeps what it applied, '
        'then says it failed — as a failure, not a denial', () {
      final h = harness();
      final brittle = WebworkAgentTool(
        name: 'webwork_brittle',
        summary: 'Writes, then fails.',
        result: '{}',
        isWrite: true,
        invoke: (context, _) {
          context.resolve(null).dom.currentDocument.require(idNote).headline = 'W';
          throw StateError('after one write');
        },
      );
      expect(() => brittle.call(h.context, const {}), throwsStateError);

      final entries = h.audit.entries;
      expect(
        [for (final e in entries) e.op],
        ['updateHeadline', 'webwork_brittle'],
      );
      expect(entries.first.outcome, WebworkAuditOutcome.applied);
      expect(entries.first.undoRef, 0);
      expect(entries.last.outcome, WebworkAuditOutcome.failed);
      expect(
        entries.last.allowed,
        isTrue,
        reason: 'a failure passed every gate — it is not a denial',
      );
    });

    test(
      'WONEPRPD139-9b: a non-string category is refused before any write',
      () {
        final h = harness();
        final e = refusal(
          () => call(h.context, 'webwork_update_section', {
            'sectionId': idNote,
            'headline': 'Must not land',
            'categories': [5],
          }),
        );
        expect(e.argument, 'categories');
        expect(h.document.sections[idNote]!.headline, 'Release notes');
        expect(h.audit.entries.single.denyReason, 'invalid-argument');
      },
    );
  });

  group('WONEPRPD139 privacy (D13 §4 rule 3)', () {
    test('WONEPRPD139-10: no entry carries what a call wrote or read', () {
      final h = harness();
      final created =
          call(h.context, 'webwork_create_section', {
                'type': 'text',
                'headline': headlineSentinel,
                'parentId': idRoot,
                'content': {
                  'blocks': [
                    {
                      'type': 'paragraph',
                      'data': {
                        'delta': [
                          {'insert': bodySentinel},
                        ],
                      },
                    },
                  ],
                },
              })!
              as Map;
      call(h.context, 'webwork_get_section', {
        'sectionId': created['sectionId'],
      });
      call(h.context, 'webwork_find_sections', {'query': bodySentinel});
      refusal(
        () => call(h.context, 'webwork_get_section', {'sectionId': idSecret}),
      );

      final trail = jsonEncode([for (final e in h.audit.entries) e.toMap()]);
      for (final secret in [
        bodySentinel,
        headlineSentinel,
        'hunter2',
        'Bank login',
      ]) {
        expect(trail, isNot(contains(secret)), reason: secret);
      }
    });
  });

  group('WONEPRPD139 the device-local stream (§6.1)', () {
    WebworkAuditEntry entryAt(DateTime at, String op) => WebworkAuditEntry(
      op: op,
      targetId: idNote,
      entry: WebworkAuditEntryPoint.agent,
      scopeId: 'scope',
      allowed: true,
      appliedAt: at,
      toolName: 'webwork_get_section',
      outcome: WebworkAuditOutcome.applied,
    );

    test(
      'WONEPRPD139-11: survives a reopen, numbering on from where it was',
      () async {
        final medium = TomMemoryBundleMedium();
        var now = DateTime.utc(2026, 9, 30, 12);
        DateTime clock() => now;

        final first = await WebworkMediumAuditLog.open(medium, clock: clock);
        first.append([entryAt(now, 'one'), entryAt(now, 'two')]);
        first.append([entryAt(now, 'three')]);
        await first.flush();
        expect(
          await medium.listFiles(),
          hasLength(2),
          reason: 'one file per batch — an append never rewrites',
        );

        now = now.add(const Duration(minutes: 5));
        final second = await WebworkMediumAuditLog.open(medium, clock: clock);
        expect([for (final e in second.entries) e.op], ['one', 'two', 'three']);
        final added = second.append([entryAt(now, 'four')]);
        expect(added.single.opId, 4);
      },
    );

    test(
      'WONEPRPD139-12: retention deletes whole days, and only old ones',
      () async {
        final medium = TomMemoryBundleMedium();
        var now = DateTime.utc(2026, 7, 1, 12);
        DateTime clock() => now;
        final log = await WebworkMediumAuditLog.open(
          medium,
          clock: clock,
          retention: const Duration(days: 30),
        );
        log.append([entryAt(now, 'old')]);
        await log.flush();

        now = DateTime.utc(2026, 9, 30, 12);
        final later = await WebworkMediumAuditLog.open(
          medium,
          clock: clock,
          retention: const Duration(days: 30),
        );
        later.append([entryAt(now, 'new')]);
        await later.flush();
        expect([for (final e in later.entries) e.op], ['new']);
        final files = await medium.listFiles();
        expect(files, hasLength(1));
        expect(files.single, startsWith('2026-09-30/'));
      },
    );

    test('WONEPRPD139-13: an unreadable file is skipped, not fatal', () async {
      final medium = TomMemoryBundleMedium();
      await medium.writeString('2026-09-30/torn.json', '{"version": 1, "ent');
      final log = await WebworkMediumAuditLog.open(
        medium,
        clock: () => DateTime.utc(2026, 9, 30, 12),
      );
      expect(log.entries, isEmpty);
    });

    test('WONEPRPD139-14: an entry round-trips through its map', () {
      final entry = WebworkAuditEntry(
        opId: 7,
        op: 'webwork_run_script',
        targetId: idNote,
        documentLocator: 'handbook.webwork',
        entry: WebworkAuditEntryPoint.mcp,
        scopeId: 'inv',
        allowed: true,
        appliedAt: DateTime.utc(2026, 9, 30),
        toolName: 'webwork_run_script',
        scriptSectionId: idNote,
        scriptSourceSha256: 'ab' * 32,
        outcome: WebworkAuditOutcome.rolledBack,
        mutationCount: 3,
        logBytes: 12,
      );
      final back = WebworkAuditEntry.fromMap(
        jsonDecode(jsonEncode(entry.toMap())) as Map,
      );
      expect(back.toMap(), entry.toMap());
    });
  });

  group('WONEPRPD139 retention is a setting (§10)', () {
    test('WONEPRPD139-15: auditRetention round-trips and must be positive', () {
      const settings = WebworkAgentToolSettings(
        auditRetention: Duration(days: 14),
      );
      expect(WebworkAgentToolSettings.decode(settings.encode()), settings);
      expect(settings.toMap(), {'auditRetentionDays': 14});
      expect(
        () => WebworkAgentToolSettings.decode('auditRetentionDays: 0\n'),
        throwsA(isA<WebworkFormatException>()),
      );
    });
  });
}
