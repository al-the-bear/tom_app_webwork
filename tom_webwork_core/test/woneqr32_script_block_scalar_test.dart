/// woneqr32 — `script.content.source` is the one designated block-scalar key
/// of D1 §3.4 rule 4 (D33 §2).
///
/// Four properties carry the file. The canonical emission is the literal
/// block scalar D33 §2.3 fixes — chomping, indentation, indicator, the empty
/// value — and it is byte-identical in a bundle and a KDBX entry (§2.6) and
/// stable over a second save. A reader is lenient and a writer canonical
/// (§2.3 rule 5). Every writer path normalizes (§2.4) — one function, called
/// from each. And a tab in a block scalar's indentation is a hard load error
/// for that part alone (§2.5): the rest of the document loads, and the next
/// save does not turn the broken part into a deletion.
library;

import 'dart:convert';

import 'package:test/test.dart';
import 'package:tom_basics/utilities.dart';
import 'package:tom_core_agent_tools/tom_core_agent_tools.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';

import 'support/section_fixtures.dart';

const idRoot = '00000000-0000-4000-8000-000000000001';
const idScript = '11111111-1111-4111-8111-111111111111';
const idOther = '22222222-2222-4222-8222-222222222222';
const idNew = '33333333-3333-4333-8333-333333333333';

final t0 = DateTime.utc(2026, 10, 2, 9, 0, 0);

WebworkSection scriptSection(String source, {String id = idScript}) =>
    WebworkSection(
      id: id,
      headline: 'Script',
      type: WebworkSectionType.script,
      created: t0,
      modified: t0,
      content: {'language': 'dart', 'source': source},
    );

WebworkDocument docWith(String source) {
  final doc = WebworkDocument(rootId: idRoot);
  doc.attachSection(
    WebworkSection(
      id: idRoot,
      headline: 'Root',
      type: WebworkSectionType.container,
      created: t0,
      modified: t0,
      children: [
        WebworkChild(ref: WebworkRef(sectionId: idScript)),
        WebworkChild(ref: WebworkRef(sectionId: idOther)),
      ],
    ),
  );
  doc.attachSection(scriptSection(source));
  doc.attachSection(
    WebworkSection(
      id: idOther,
      headline: 'Notes',
      type: WebworkSectionType.text,
      created: t0,
      modified: t0,
      content: {'text': 'untouched'},
    ),
  );
  doc.markClean();
  return doc;
}

const codec = WebworkSectionCodec();

/// The `content:` block of [fragment] — the last key of a script fragment
/// with no children.
String contentOf(String fragment) =>
    fragment.substring(fragment.indexOf('content:\n'));

/// One D33 §2.3 round-trip fixture: the source as the model holds it, and
/// the `content:` block it must emit.
typedef Fixture = ({String name, String source, String content});

final List<Fixture> fixtures = [
  (
    name: 'leading-space first line, trailing newline',
    source: '  indented();\nfoo();\n',
    content:
        'content:\n  language: dart\n  source: |2\n'
        '      indented();\n    foo();\n',
  ),
  (
    name: 'leading-space first line, no trailing newline',
    source: '  x\ny',
    content: 'content:\n  language: dart\n  source: |2-\n      x\n    y\n',
  ),
  (
    name: 'empty first line',
    source: '\nfoo();\n',
    content: 'content:\n  language: dart\n  source: |2\n    \n    foo();\n',
  ),
  (
    name: 'trailing newline',
    source: 'a();\nb();\n',
    content: 'content:\n  language: dart\n  source: |\n    a();\n    b();\n',
  ),
  (
    name: 'no trailing newline',
    source: 'a();',
    content: 'content:\n  language: dart\n  source: |-\n    a();\n',
  ),
  (
    name: 'empty',
    source: '',
    content: 'content:\n  language: dart\n  source: ""\n',
  ),
  (
    name: 'lines that look like YAML',
    source: '---\n...\n# x\nkey: value\n- item\n',
    content:
        'content:\n  language: dart\n  source: |\n'
        '    ---\n    ...\n    # x\n    key: value\n    - item\n',
  ),
  (
    name: 'embedded blank lines',
    source: 'a();\n\n\nb();\n',
    content:
        'content:\n  language: dart\n  source: |\n'
        '    a();\n    \n    \n    b();\n',
  ),
  (
    name: 'non-leading tabs',
    source: "var s = 'a\tb';\t// c\n",
    content:
        "content:\n  language: dart\n  source: |\n"
        "    var s = 'a\tb';\t// c\n",
  ),
];

KdbxEntry entryOf(KdbxFile file, String id) => file.body.rootGroup.entries
    .singleWhere((e) => tomCanonicalFromKdbxUuid(e.uuid) == id);

String fragmentIn(KdbxFile file, String id) =>
    entryOf(file, id).getString(WebworkKdbxStore.keyContent)!.getText()!;

String bundleFragment(TomMemoryBundleMedium medium) {
  final name = medium.files.keys.singleWhere(
    (f) => f.startsWith('script--') && f.endsWith('.webwork.yaml'),
  );
  return utf8.decode(medium.files[name]!);
}

String bundleFileOf(TomMemoryBundleMedium medium) => medium.files.keys
    .singleWhere((f) => f.startsWith('script--') && !f.contains('/'));

void main() {
  final credentials = Credentials(ProtectedValue.fromString('woneqr32'));

  group('woneqr32 the canonical emission (D33 §2.3)', () {
    for (final fixture in fixtures) {
      test(
        'WONEQR32-1 ${fixture.name}: emitted as D33 §2.3 fixes it [1002]',
        () {
          final fragment = codec.encode(scriptSection(fixture.source));
          expect(contentOf(fragment), fixture.content);
          expect(fragment, isNot(contains('|+')));
          expect(
            codec.decode(fragment).content['source'],
            fixture.source,
            reason: 'the fragment decodes to the source it was made from',
          );
          expect(
            codec.encode(codec.decode(fragment)),
            fragment,
            reason: 'a canonical fragment re-encodes byte-for-byte',
          );
        },
      );
    }

    test('WONEQR32-2: a whitespace-only source is written as "" [1002]', () {
      final fragment = codec.encode(scriptSection('   \n\t\n  '));
      expect(contentOf(fragment), 'content:\n  language: dart\n  source: ""\n');
      expect(webworkNormalizeScriptSource('   \n\t\n  '), '');
    });

    test('WONEQR32-3: a value no literal block can carry falls back to rule 4 '
        '[1002]', () {
      // Only reachable through the bare emitter: the codec normalizes first.
      expect(tomEmitLiteralBlock('a\n\n', 2), isNull, reason: 'would need |+');
      expect(tomEmitLiteralBlock('a\r\nb', 2), isNull);
      expect(tomEmitLiteralBlock('a  \nb', 2), isNull);
      expect(tomEmitLiteralBlock('\ta', 2), isNull);
      expect(tomEmitLiteralBlock('a\u0007', 2), isNull);
      expect(
        tomEmitYamlDocument({'source': 'x\ny'}),
        'source: "x\\ny"\n',
        reason: 'no designation, no block scalar',
      );
    });

    test('WONEQR32-4: only content.source of a script section is a block '
        '[1002]', () {
      final text = WebworkSection(
        id: idOther,
        headline: 'Notes',
        type: WebworkSectionType.text,
        created: t0,
        modified: t0,
        content: {'source': 'a\nb\n'},
      );
      expect(codec.encode(text), contains('source: "a\\nb\\n"'));
    });
  });

  group('woneqr32 mode symmetry and save stability (D33 §2.6)', () {
    for (final fixture in fixtures) {
      test('WONEQR32-5 ${fixture.name}: byte-identical in bundle and KDBX, '
          'and over a second save [1002]', () async {
        const store = WebworkBundleStore();
        final medium = TomMemoryBundleMedium();
        await store.save(docWith(fixture.source), medium);
        final inBundle = bundleFragment(medium);
        expect(contentOf(inBundle), fixture.content);

        final kdbx = WebworkKdbxStore();
        final file = kdbx.create(docWith(fixture.source), credentials);
        expect(fragmentIn(file, idScript), inBundle);

        // Second save of a re-read document: nothing changes.
        final reread = await store.load(medium);
        expect(reread.sections[idScript]!.content['source'], fixture.source);
        await store.save(reread, medium);
        expect(bundleFragment(medium), inBundle);
        expect(
          medium.files.keys.where((f) => f.startsWith('.history/')),
          isEmpty,
          reason: 'an unchanged section is not rewritten',
        );

        final fromKdbx = kdbx.read(file);
        kdbx.writeInto(fromKdbx, file);
        expect(fragmentIn(file, idScript), inBundle);
        expect(entryOf(file, idScript).history, isEmpty);
      });
    }
  });

  group('woneqr32 reader leniency, writer strictness (D33 §2.3 rule 5)', () {
    final lenient = {
      'double-quoted': '  source: "a();\\n\\nb();\\n"\n',
      'folded': '  source: >\n    a();\n\n\n    b();\n',
      'deeper indented': '  source: |\n        a();\n\n        b();\n',
      'explicitly kept': '  source: |+\n    a();\n\n    b();\n',
    };
    lenient.forEach((name, sourceLines) {
      test('WONEQR32-6 $name: read, and rewritten canonically on the next save '
          '[1002]', () async {
        const store = WebworkBundleStore();
        final medium = TomMemoryBundleMedium();
        await store.save(docWith('placeholder();\n'), medium);
        final file = bundleFileOf(medium);
        final canonical = utf8.decode(medium.files[file]!);
        final handWritten = canonical.replaceFirst(
          '  source: |\n    placeholder();\n',
          sourceLines,
        );
        expect(handWritten, isNot(canonical));
        medium.files[file] = utf8.encode(handWritten);

        final doc = await store.load(medium);
        expect(doc.partLoadErrors, isEmpty, reason: 'not an error (§2.5)');
        expect(doc.sections[idScript]!.content['source'], 'a();\n\nb();\n');

        await store.save(doc, medium);
        expect(
          contentOf(bundleFragment(medium)),
          'content:\n  language: dart\n  source: |\n'
          '    a();\n    \n    b();\n',
        );
      });
    });
  });

  group('woneqr32 ingest normalization (D33 §2.4)', () {
    test('WONEQR32-7: the four rules, and idempotence [1002]', () {
      const raw =
          'void main() {   \r\n'
          '\tif (x) {\t\r'
          '\t\treturn \'a\tb\';\n'
          '  \t}  \n'
          '}\n\n\n';
      const expected =
          'void main() {\n'
          '  if (x) {\n'
          "    return 'a\tb';\n"
          '    }\n'
          '}\n';
      final once = webworkNormalizeScriptSource(raw);
      expect(once, expected);
      expect(webworkNormalizeScriptSource(once), once);
      expect(webworkNormalizeScriptSource('a'), 'a');
      expect(webworkNormalizeScriptSource(''), '');
      for (final fixture in fixtures) {
        expect(
          webworkNormalizeScriptSource(fixture.source),
          fixture.source,
          reason: '${fixture.name} is already normalized',
        );
      }
    });

    test('WONEQR32-8: the codec — the editor\'s write path — normalizes '
        '[1002]', () {
      final section = scriptSection('');
      docWith('').putSection(section);
      const WebworkScriptCodec().storeScriptInSection(
        section,
        const WebworkScript(source: 'a();  \r\n\tb();\r\n\r\n'),
      );
      expect(section.content['source'], 'a();\n  b();\n');
    });

    test('WONEQR32-9: D5 extraction normalizes the part and the host '
        '[1002]', () {
      final doc = docWith('void main() {   \n\ta();\t \n\tb();\n}\n\n\n');
      final result = webworkExtractSelection(
        host: doc.sections[idScript]!,
        selection: const WebworkLineRange(2, 2),
        target: WebworkSectionType.script,
        newSectionId: idNew,
        newId: () => 'x',
      );
      expect(result.section.content['source'], 'a();\nb();');
      expect(
        doc.sections[idScript]!.content['source'],
        'void main() {\n'
        '${webworkScriptEmbedMarkerLine(const WebworkRef.section(idNew), indent: '  ')}\n'
        '}\n',
      );
    });

    test('WONEQR32-10: the D32 ScriptView and setContent normalize [1002]', () {
      final doc = docWith('a();\n');
      final dom = WebworkDom(doc, WebworkLocalDomSink(doc));
      final handle = dom.currentDocument.require(idScript);
      (handle.view as WebworkScriptContentView).source = 'b();  \r\n\r\n';
      expect(doc.sections[idScript]!.content['source'], 'b();\n');

      handle.setContent({'language': 'dart', 'source': '\tc();\r\n'});
      expect(doc.sections[idScript]!.content['source'], '  c();\n');

      dom.currentDocument.createSection(
        id: idNew,
        type: WebworkSectionType.script,
        content: {'language': 'dart', 'source': 'd();\t\n\n'},
        parentId: idRoot,
      );
      expect(doc.sections[idNew]!.content['source'], 'd();\n');

      // A non-script body is never touched.
      dom.currentDocument.require(idOther).setContent({'text': 'x  \r\n'});
      expect(doc.sections[idOther]!.content['text'], 'x  \r\n');
    });

    test('WONEQR32-11: the D35 agent tools normalize [1002]', () async {
      final doc = docWith('a();\n');
      final context = WebworkAgentToolContext(
        audit: AgentMemoryAuditLog(),
        documents: [
          WebworkAgentDocument(
            locator: 'doc.webwork',
            dom: WebworkScopedDom(doc, WebworkLocalDomSink(doc)),
            document: doc,
          ),
        ],
        invocation: webworkAgentInvocation(),
      );
      final created =
          await webworkAgentTools.require('webwork_create_script_section').call(
                context,
                const {'headline': 'S', 'source': '\tmain();  \r\n\r\n'},
              )
              as Map;
      expect(
        doc.sections[created['sectionId']]!.content['source'],
        '  main();\n',
      );

      final viaGeneric =
          await webworkAgentTools.require('webwork_create_section').call(
                context,
                {
                  'type': 'script',
                  'headline': 'T',
                  'content': {'language': 'dart', 'source': 'x();\r\n'},
                },
              )
              as Map;
      expect(
        doc.sections[viaGeneric['sectionId']]!.content['source'],
        'x();\n',
      );

      await webworkAgentTools.require('webwork_update_section').call(context, {
        'sectionId': idScript,
        'content': {'language': 'dart', 'source': 'y();\t\t\n\n\n'},
      });
      expect(doc.sections[idScript]!.content['source'], 'y();\n');
    });

    test('WONEQR32-12: applying generated text normalizes [1002]', () {
      final doc = docWith('a();\n');
      webworkApplyGeneratedText(doc.sections[idScript]!, '\tb();  \r\n\r\n');
      expect(doc.sections[idScript]!.content['source'], 'a();\n\n  b();\n');
    });

    test('WONEQR32-13: reading never normalizes [1002]', () {
      const fragment =
          'id: $idScript\n'
          'type: script\n'
          'headline: Script\n'
          'created: 2026-10-02T09:00:00.000Z\n'
          'modified: 2026-10-02T09:00:00.000Z\n'
          'content:\n'
          '  language: dart\n'
          '  source: "a();  \\n\\n\\n"\n';
      expect(codec.decode(fragment).content['source'], 'a();  \n\n\n');
    });
  });

  group('woneqr32 a tab in block-scalar indentation (D33 §2.5)', () {
    const broken = '  source: |\n    a();\n\tb();\n';

    test('WONEQR32-14: the codec names the line and the cause [1002]', () {
      final fragment = codec
          .encode(scriptSection('a();\n'))
          .replaceFirst('  source: |\n    a();\n', broken);
      final line =
          fragment.split('\n').indexWhere((l) => l.startsWith('\t')) + 1;
      expect(
        () => codec.decode(fragment),
        throwsA(
          isA<WebworkBlockScalarTabException>().having(
            (e) => e.line,
            'line',
            line,
          ),
        ),
      );
      expect(
        WebworkBlockScalarTabException.cause,
        'tab character in block-scalar indentation; Webwork writes spaces '
        'only (D33 §2.4)',
      );
      // A tab after the indentation is content, and legal.
      expect(webworkBlockScalarTabLine('a: |\n    x\n    \ty\n'), isNull);
      expect(webworkBlockScalarTabLine('a: |\n    x\n  \ty\n'), 3);
    });

    test('WONEQR32-15 bundle: the part fails, the rest loads, and a save '
        'leaves the part alone [1002]', () async {
      const store = WebworkBundleStore();
      final medium = TomMemoryBundleMedium();
      await store.save(docWith('a();\n'), medium);
      final file = bundleFileOf(medium);
      final handBroken = utf8
          .decode(medium.files[file]!)
          .replaceFirst('  source: |\n    a();\n', broken);
      medium.files[file] = utf8.encode(handBroken);
      final line =
          handBroken.split('\n').indexWhere((l) => l.startsWith('\t')) + 1;

      final doc = await store.load(medium, locator: 'mydoc.webwork');
      expect(doc.sections.containsKey(idScript), isFalse);
      expect(doc.sections[idOther]!.content['text'], 'untouched');
      final error = doc.partLoadErrors.single;
      expect(error.container, 'mydoc.webwork');
      expect(error.part, file);
      expect(error.sectionId, idScript);
      expect(error.line, line);
      expect(
        error.message,
        'mydoc.webwork: $file, line $line: ${WebworkBlockScalarTabException.cause}',
      );

      doc.updateHeadline(idOther, 'Notes, edited');
      await store.save(doc, medium);
      expect(
        utf8.decode(medium.files[file]!),
        handBroken,
        reason: 'not rewritten, not deleted',
      );
      expect(
        utf8.decode(medium.files['webwork.yaml']!),
        contains(file),
        reason: 'the manifest still binds it',
      );
      expect(
        medium.files.keys.where((f) => f.startsWith('.history/$idScript')),
        isEmpty,
      );
      expect(
        (await store.load(medium)).partLoadErrors.single.sectionId,
        idScript,
      );
    });

    test('WONEQR32-16 KDBX: the entry fails, the rest loads, and a write '
        'keeps the entry [1002]', () {
      final kdbx = WebworkKdbxStore();
      final file = kdbx.create(docWith('a();\n'), credentials);
      final handBroken = fragmentIn(
        file,
        idScript,
      ).replaceFirst('  source: |\n    a();\n', broken);
      entryOf(
        file,
        idScript,
      ).setString(WebworkKdbxStore.keyContent, PlainValue(handBroken));

      final doc = kdbx.read(file, locator: 'mydoc.webwork.kdbx');
      expect(doc.sections.containsKey(idScript), isFalse);
      expect(doc.sections[idOther]!.content['text'], 'untouched');
      final error = doc.partLoadErrors.single;
      expect(error.part, idScript, reason: 'mode b names the entry UUID');
      expect(error.container, 'mydoc.webwork.kdbx');
      expect(
        error.line,
        handBroken.split('\n').indexWhere((l) => l.startsWith('\t')) + 1,
      );

      kdbx.writeInto(doc, file);
      expect(
        fragmentIn(file, idScript),
        handBroken,
        reason: 'still a live entry in the root group, untouched',
      );
    });
  });
}
