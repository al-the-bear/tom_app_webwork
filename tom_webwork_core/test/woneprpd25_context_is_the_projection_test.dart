/// woneprpd25 — a model is given what a reader is shown.
///
/// D13 §3: the context assembler reuses the D5 §7 visitor. Two projections of
/// one document had been in use — §7's for print and copy, the §5.2 search
/// one for the model — and they differ where it matters: search indexes a
/// sheet's formula *sources* and a task's bare title, because that is what a
/// search is for.
library;

import 'package:test/test.dart';
import 'package:tom_crypto/protected_value.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

const idRoot = '00000000-0000-4000-8000-000000000001';
const idSheet = '00000000-0000-4000-8000-000000000002';
const idTodos = '00000000-0000-4000-8000-000000000003';
const idScript = '00000000-0000-4000-8000-000000000004';
const idSecret = '00000000-0000-4000-8000-000000000005';
const idText = '00000000-0000-4000-8000-000000000006';

WebworkDocument document({List<WebworkChild>? rootChildren}) {
  final d = WebworkDocument(rootId: idRoot);
  d.attachSection(WebworkSection(
    id: idRoot,
    headline: 'Plan',
    type: WebworkSectionType.container,
    children: rootChildren ??
        const [
          WebworkChild(ref: WebworkRef.section(idSheet)),
          WebworkChild(ref: WebworkRef.section(idTodos)),
          WebworkChild(ref: WebworkRef.section(idScript)),
          WebworkChild(ref: WebworkRef.section(idSecret)),
          WebworkChild(ref: WebworkRef.section(idText)),
        ],
  ));
  d.attachSection(WebworkSection(
    id: idSheet,
    headline: 'Budget',
    type: WebworkSectionType.spreadsheet,
    content: {
      'columns': const [],
      'cells': {
        'A1': {'value': 'Rent'},
        'B1': {'value': 2},
        'A2': {'value': 'Food'},
        'B2': {'value': 4},
        'B3': {'formula': '=SUM(B1:B2)'},
      },
    },
  ));
  d.attachSection(WebworkSection(
    id: idTodos,
    headline: 'Tasks',
    type: WebworkSectionType.todo,
    content: {
      'items': [
        {
          'id': 't1',
          'title': 'Ship it',
          'status': 'not-started',
          'priority': 'high',
          'due': '2026-08-03',
        },
        {'id': 't2', 'title': 'Celebrate', 'status': 'completed'},
      ],
    },
  ));
  d.attachSection(WebworkSection(
    id: idScript,
    headline: 'Tidy',
    type: WebworkSectionType.script,
    content: {'language': 'dart', 'source': 'int main() => 1;'},
  ));
  d.attachSection(WebworkSection(
    id: idSecret,
    headline: 'Bank login',
    type: WebworkSectionType.password,
    content: {'username': 'admin', 'password': TomProtectedValue.of('hunter2')},
  ));
  d.attachSection(WebworkSection(
    id: idText,
    headline: 'Notes',
    type: WebworkSectionType.text,
    content: {
      'format': webworkDocFormat,
      'blocks': [
        {
          'id': 'b1',
          'type': 'paragraph',
          'data': {
            'delta': [
              {'insert': 'x' * 600},
            ],
          },
        },
      ],
    },
  ));
  return d;
}

String contextOf(String focus, {WebworkDocument? of}) =>
    const WebworkAiContextAssembler().assemble(of ?? document(), focus).text;

void main() {
  group('WONEPRPD25 — what each type tells a model', () {
    test('WONEPRPD25-1: a sheet gives its computed values, not its formulas',
        () {
      final context = contextOf(idSheet);
      expect(context, contains('| 6 |'),
          reason: 'B3 is =SUM(B1:B2), and a reader is shown 6');
      expect(context, isNot(contains('SUM')));
      expect(context, contains('Rent'));
    });

    test('WONEPRPD25-2: a task gives its status, priority and due date', () {
      final context = contextOf(idTodos);
      expect(context, contains('- [ ] Ship it'));
      expect(context, contains('high'));
      expect(context, contains('2026-08-03'));
      expect(context, contains('- [x] Celebrate'));
    });

    test('WONEPRPD25-3: a script is a fenced region', () {
      expect(contextOf(idScript),
          '# Tidy\n\n```dart\nint main() => 1;\n```');
    });

    test('WONEPRPD25-4: it is the text copy-with-formatting copies, framed',
        () {
      // One walk. What differs between the two is the blank line after a
      // heading, which is the framing, and nothing a projection decided.
      for (final focus in [idSheet, idTodos, idScript, idText]) {
        final copied =
            webworkRenderClipboard(document: document(), rootId: focus).text;
        expect(contextOf(focus).replaceAll('\n\n', '\n'), copied,
            reason: focus);
      }
    });
  });

  group('WONEPRPD25 — passwords', () {
    test('WONEPRPD25-5: one reached by the walk gives its title and no field',
        () {
      final context = contextOf(idRoot);
      expect(context, contains('## Bank login'));
      for (final secret in ['hunter2', 'admin']) {
        expect(context, isNot(contains(secret)));
      }
    });

    test('WONEPRPD25-6: print and copy still leave it out altogether', () {
      // The context target differs from the others in this one place, and in
      // no other.
      final copied =
          webworkRenderClipboard(document: document(), rootId: idRoot).text;
      expect(copied, isNot(contains('Bank login')));
      expect(copied, contains('[password section excluded]'));
    });
  });

  group('WONEPRPD25 — what is not there is said', () {
    test('WONEPRPD25-7: a reference that does not resolve is a marker line',
        () {
      final context = contextOf(
        idRoot,
        of: document(rootChildren: const [
          WebworkChild(ref: WebworkRef.section(idScript)),
          WebworkChild(ref: WebworkRef.section('no-such-section')),
        ]),
      );
      expect(context, contains('unresolved'));
      expect(context, contains('no-such-section'));
    });

    test('WONEPRPD25-8: a cycle is a marker line, and the walk ends', () {
      final d = document(rootChildren: const [
        WebworkChild(ref: WebworkRef.section(idScript)),
      ]);
      d.setChildren(idScript, const [WebworkChild(ref: WebworkRef.section(idRoot))]);
      final context = contextOf(idRoot, of: d);
      expect('# Plan'.allMatches(context), hasLength(1));
      expect(context, contains('[cycle: Plan]'));
    });
  });

  group('WONEPRPD25 — the budget', () {
    test('WONEPRPD25-9: sections are dropped from the end of the walk, and '
        'named', () {
      final result = const WebworkAiContextAssembler()
          .assemble(document(), idRoot, maxContextTokens: 60);
      expect(result.metadata.truncated, isTrue);
      expect(result.metadata.elidedSectionIds.first, idText,
          reason: 'the last page of the walk goes first');
      expect(result.text, startsWith('# Plan'));
      expect(result.text, isNot(contains('xxxx')));
      expect(result.metadata.approxTokens, lessThanOrEqualTo(60));
    });

    test('WONEPRPD25-10: the focus is kept even when it alone is over', () {
      final result = const WebworkAiContextAssembler()
          .assemble(document(), idText, maxContextTokens: 5);
      expect(result.text, startsWith('# Notes'));
      expect(result.metadata.elidedSectionIds, isEmpty);
    });

    test('WONEPRPD25-11: a marker that was dropped is named by the id its '
        'reference names', () {
      final d = document(rootChildren: const [
        WebworkChild(ref: WebworkRef.section(idText)),
        WebworkChild(ref: WebworkRef.section('no-such-section')),
      ]);
      final result = const WebworkAiContextAssembler()
          .assemble(d, idRoot, maxContextTokens: 8);
      expect(result.metadata.elidedSectionIds,
          ['no-such-section', idText]);
    });
  });
}
