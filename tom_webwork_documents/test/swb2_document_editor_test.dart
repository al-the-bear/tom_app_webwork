/// swb2 — SP-DOC validation experiment (strategy §2.3 C1, §3.7, §9 item 2).
///
/// Confirms the "reuse `appflowy_editor`, own persistence" trial decision:
///
/// 1. JSON↔YAML on save — the editor's block JSON round-trips losslessly
///    through the YAML encoding stored in `content.blocks` (§5.3);
/// 2. a custom `webwork-embed` block (BlockComponentBuilder +
///    SelectionMenuItem) whose payload is a `$ref` renders another section
///    inline — a text section and a non-text (todo) section — scope-aware
///    per §3.7 (headline levels/indentation rebased to the host);
/// 3. nested embeds compose through the referenced sections' own content —
///    an embed node carries no children (D6 §3.1);
/// 4. no hidden Rust/cloud coupling surfaces.
library;

import 'dart:convert';
import 'dart:io';

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_documents/tom_webwork_documents.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

// Fixed UUIDs so refs are deterministic.
const idHost = '11111111-1111-4111-8111-111111111111';
const idText = '22222222-2222-4222-8222-222222222222';
const idTodo = '33333333-3333-4333-8333-333333333333';

final fixedCreated = DateTime.utc(2026, 7, 20, 10);

/// Host `text` section: heading, styled paragraph, an embed of the text
/// section [idText], and an embed of the (non-text) todo section [idTodo].
WebworkSection hostSection() => WebworkSection(
      id: idHost,
      type: WebworkSectionType.text,
      headline: 'Host Document',
      created: fixedCreated,
      modified: fixedCreated,
      content: {
        'format': webworkDocFormat,
        'blocks': [
          {
            'type': 'heading',
            'data': {
              'level': 1,
              'delta': [
                {'insert': 'Intro'},
              ],
            },
          },
          {
            'type': 'paragraph',
            'data': {
              'delta': [
                {'insert': 'Hello '},
                {
                  'insert': 'world',
                  'attributes': {'bold': true},
                },
                {'insert': '! 100% "quoted: yes"'},
              ],
            },
          },
          {
            'type': 'webwork_embed',
            'data': {'ref': '#$idText'},
          },
          {
            'type': 'webwork_embed',
            'data': {'ref': '#$idTodo'},
          },
        ],
      },
      children: [
        WebworkChild(ref: WebworkRef.parse('#$idText'), embedded: true),
        WebworkChild(ref: WebworkRef.parse('#$idTodo'), embedded: true),
      ],
    );

/// Embedded `text` section, itself embedding the todo section (nesting).
WebworkSection embeddedTextSection() => WebworkSection(
      id: idText,
      type: WebworkSectionType.text,
      headline: 'Embedded Text',
      created: fixedCreated,
      modified: fixedCreated,
      content: {
        'format': webworkDocFormat,
        'blocks': [
          {
            'type': 'heading',
            'data': {
              'level': 1,
              'delta': [
                {'insert': 'B Head'},
              ],
            },
          },
          {
            'type': 'paragraph',
            'data': {
              'delta': [
                {'insert': 'B body'},
              ],
            },
          },
          {
            'type': 'webwork_embed',
            'data': {'ref': '#$idTodo'},
          },
        ],
      },
      children: [
        WebworkChild(ref: WebworkRef.parse('#$idTodo'), embedded: true),
      ],
    );

/// Embedded non-text (todo) section.
WebworkSection todoSection() => WebworkSection(
      id: idTodo,
      type: WebworkSectionType.todo,
      headline: 'Tasks',
      created: fixedCreated,
      modified: fixedCreated,
      content: {
        'items': [
          {'id': 't1', 'title': 'Draft spec', 'status': 'not-started'},
          {'id': 't2', 'title': 'Review spec', 'status': 'completed'},
        ],
      },
    );

WebworkDocument sampleDoc() {
  final doc = WebworkDocument.of(rootId: idHost, sections: [
    hostSection(),
    embeddedTextSection(),
    todoSection(),
  ]);
  return doc;
}

/// The scope an embed renders through — and, unlike the sibling content
/// packages' stubs, this one registers the **real** `text` body, because this
/// is the package that owns it. An embedded text section's heading levels are
/// what these tests assert, so a stub would assert the stub.
WebworkRenderScope scopeFor(WebworkDocument doc) => WebworkRenderScope(
      document: doc,
      registry: WebworkContentViewRegistry()
        ..register(
          WebworkSectionType.text,
          (context, data) => WebworkTextSectionBody(data: data),
        )
        // A *stub* for the non-text embed, because seam ARC5-CT forbids this
        // package depending on `tom_webwork_todos` even in a test. That is the
        // property SWB2-07 now proves: an embed of another type reaches the
        // registry and is drawn by whatever body is registered there, rather
        // than by a switch inside the renderer that knew two types and
        // answered `[spreadsheet section <uuid>]` for the other seven.
        ..register(
          WebworkSectionType.todo,
          (context, data) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final item in const WebworkTodoCodec()
                  .listFromContent(data.section.content)
                  .items)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(item.isDone
                        ? Icons.check_box
                        : Icons.check_box_outline_blank),
                    Flexible(child: Text(item.headline)),
                  ],
                ),
            ],
          ),
        ),
      resolver: (ref) => doc.resolveRef(ref),
    );

Widget editorApp(EditorState editorState, WebworkRenderScope scope) {
  return MaterialApp(
    localizationsDelegates: const [AppFlowyEditorLocalizations.delegate],
    home: Scaffold(
      body: AppFlowyEditor(
        editorState: editorState,
        blockComponentBuilders: {
          ...standardBlockComponentBuilderMap,
          webworkEmbedBlockType: WebworkEmbedBlockComponentBuilder(
            scope: scope,
            hostDepth: 1,
          ),
        },
      ),
    ),
  );
}

void main() {
  const codec = WebworkBlocksCodec();
  const sectionCodec = WebworkSectionCodec();

  group('swb2 SP-DOC — JSON<->YAML persistence (assertion 1)', () {
    test('SWB2-01: editor Document loads from a text section [2026-07-20]',
        () {
      final document = codec.documentFromSection(hostSection());
      expect(document.root.type, 'page');
      expect(document.root.children.length, 4);
      expect(document.root.children[0].type, 'heading');
      expect(document.root.children[1].type, 'paragraph');
      expect(document.root.children[2].type, webworkEmbedBlockType);
      expect(
        document.root.children[2].attributes[webworkEmbedRefKey],
        '#$idText',
      );
    });

    test('SWB2-02: block JSON -> YAML -> block JSON is lossless [2026-07-20]',
        () {
      final section = hostSection();
      final document = codec.documentFromSection(section);

      // Store back and run through the full section YAML codec.
      codec.storeDocumentInSection(section, document);
      final yamlText = sectionCodec.encode(section);
      final decoded = sectionCodec.decode(yamlText);

      expect(webworkDeepEquals(decoded.content, section.content), isTrue,
          reason: 'content map must survive the YAML round-trip unchanged');

      // And the editor document rebuilt from the decoded YAML is identical.
      final reloaded = codec.documentFromSection(decoded);
      expect(
        webworkDeepEquals(reloaded.root.toJson(), document.root.toJson()),
        isTrue,
        reason: 'editor document JSON must survive the YAML round-trip',
      );
    });

    test('SWB2-03: YAML encoding is deterministic across saves [2026-07-20]',
        () {
      final section = hostSection();
      final first = sectionCodec.encode(section);
      final second = sectionCodec.encode(sectionCodec.decode(first));
      expect(second, first,
          reason: 'byte-identical YAML is required for .history comparison');
    });

    test('SWB2-04: edit -> save -> reload round-trips the edit [2026-07-20]',
        () async {
      final section = hostSection();
      final editorState = EditorState(
        document: codec.documentFromSection(section),
      );

      // Edit: append a paragraph block at the end of the document.
      final transaction = editorState.transaction
        ..insertNode(
          [editorState.document.root.children.length],
          paragraphNode(text: 'Added line'),
        );
      await editorState.apply(transaction);

      codec.storeDocumentInSection(section, editorState.document);
      final decoded = sectionCodec.decode(sectionCodec.encode(section));
      final reloaded = codec.documentFromSection(decoded);

      expect(reloaded.root.children.length, 5);
      expect(
        webworkDeepEquals(
          reloaded.root.toJson(),
          editorState.document.root.toJson(),
        ),
        isTrue,
      );
    });

    test(
        'SWB2-05: bundle store save/load keeps the blocks content intact '
        '[2026-07-20]', () async {
      final doc = sampleDoc();
      final store = WebworkBundleStore();
      final medium = TomMemoryBundleMedium();
      await store.save(doc, medium);
      final loaded = await store.load(medium);

      final reloaded =
          codec.documentFromSection(loaded.sections[idHost]!);
      final original = codec.documentFromSection(hostSection());
      expect(
        webworkDeepEquals(reloaded.root.toJson(), original.root.toJson()),
        isTrue,
      );
    });
  });

  group('swb2 SP-DOC — webwork-embed rendering (assertions 2+3)', () {
    testWidgets(
        'SWB2-06: embedded text section renders inline in the editor '
        '[2026-07-20]', (tester) async {
      final doc = sampleDoc();
      final editorState = EditorState(
        document: const WebworkBlocksCodec()
            .documentFromSection(doc.sections[idHost]!),
      );
      await tester.pumpWidget(editorApp(editorState, scopeFor(doc)));
      await tester.pumpAndSettle();

      expect(find.text('B body'), findsOneWidget,
          reason: 'embedded text section body must render inline');
      expect(find.text('Embedded Text'), findsOneWidget,
          reason: 'embedded section headline must render');
    });

    testWidgets(
        'SWB2-07: an embedded non-text section is drawn by the registry, '
        'not by the frame [2026-07-20]', (tester) async {
      final doc = sampleDoc();
      final editorState = EditorState(
        document: const WebworkBlocksCodec()
            .documentFromSection(doc.sections[idHost]!),
      );
      await tester.pumpWidget(editorApp(editorState, scopeFor(doc)));
      await tester.pumpAndSettle();

      // Direct todo embed from the host (and once more via the nested
      // embed inside the embedded text section).
      expect(find.text('Draft spec'), findsWidgets);
      expect(find.byIcon(Icons.check_box), findsWidgets,
          reason: 'done item renders with checked box');
      expect(find.byIcon(Icons.check_box_outline_blank), findsWidgets,
          reason: 'open item renders with unchecked box');
    });

    testWidgets(
        'SWB2-08: scope-aware rebasing — headline levels rebased to host '
        '(§3.7) [2026-07-20]', (tester) async {
      final doc = sampleDoc();
      final editorState = EditorState(
        document: const WebworkBlocksCodec()
            .documentFromSection(doc.sections[idHost]!),
      );
      await tester.pumpWidget(editorApp(editorState, scopeFor(doc)));
      await tester.pumpAndSettle();

      final headlines = tester
          .widgetList<WebworkHeadline>(find.byType(WebworkHeadline))
          .toList();
      WebworkHeadline byText(String text) =>
          headlines.singleWhere((h) => h.text == text);

      // Host depth is 1 -> embedded section headline renders at level 2,
      // its stored H1 body heading at level 3 (stored data unchanged).
      expect(byText('Embedded Text').level, 2);
      expect(byText('B Head').level, 3);
      final storedLevel = (embeddedTextSection().content['blocks']
          as List)[0] as Map;
      expect((storedLevel['data'] as Map)['level'], 1,
          reason: 'stored section keeps its own H1 — only rendering rebases');
    });

    testWidgets(
        'SWB2-09: nested embeds compose — todo section embedded via the '
        'embedded text section renders one level deeper [2026-07-20]',
        (tester) async {
      final doc = sampleDoc();
      final editorState = EditorState(
        document: const WebworkBlocksCodec()
            .documentFromSection(doc.sections[idHost]!),
      );
      await tester.pumpWidget(editorApp(editorState, scopeFor(doc)));
      await tester.pumpAndSettle();

      final taskHeadlines = tester
          .widgetList<WebworkHeadline>(find.byType(WebworkHeadline))
          .where((h) => h.text == 'Tasks')
          .map((h) => h.level)
          .toList()
        ..sort();
      // 'Tasks' renders twice: directly under the host (level 2) and nested
      // inside the embedded text section (level 3).
      expect(taskHeadlines, [2, 3]);
    });

    testWidgets(
        'SWB2-10: a webwork-embed node carries no children — the codec drops '
        'them on write, and neither the projection nor the editor draws them '
        '[2026-10-04]', (tester) async {
      // D6 §3.1 (woneqr44): nesting comes from the referenced section's own
      // content, never from nodes stored under the embed. This test used to
      // assert the opposite — that the children survived the round trip.
      final content = {
        'format': webworkDocFormat,
        'blocks': [
          {
            'type': 'webwork_embed',
            'data': {'ref': '#$idText'},
            'children': [
              {
                'type': 'paragraph',
                'data': {
                  'delta': [
                    {'insert': 'stored under the embed'},
                  ],
                },
              },
              {
                'type': 'webwork_embed',
                'data': {'ref': '#$idTodo'},
              },
            ],
          },
        ],
      };

      // Written back without them.
      final stored = codec.contentFromDocument(codec.documentFromContent(content));
      final embed = (stored['blocks'] as List).single as Map;
      expect(embed['type'], webworkEmbedBlockType);
      expect(embed.containsKey('children'), isFalse);

      // Never walked: not by the projection, not by the reference list.
      final projected = const WebworkRichTextCodec().project(content);
      expect(projected.single, isA<WebworkEmbedBlock>());
      expect(
        webworkBodyRefs(WebworkSection(
          id: idHost,
          headline: 'Host',
          type: WebworkSectionType.text,
          content: content,
        )),
        [WebworkRef.section(idText)],
      );

      // Never drawn: the embed draws the section it names, whose own content
      // is all that nests.
      final doc = sampleDoc();
      final editorState = EditorState(document: codec.documentFromContent(content));
      await tester.pumpWidget(editorApp(editorState, scopeFor(doc)));
      await tester.pumpAndSettle();
      expect(find.text('stored under the embed'), findsNothing);
      expect(find.text('B body'), findsOneWidget);
    });
  });

  group('swb2 SP-DOC — selection menu insertion (assertion 2)', () {
    test('SWB2-11: SelectionMenuItem is registrable and named [2026-07-20]',
        () {
      final item = webworkEmbedMenuItem(onEmbed: (_) async {});
      expect(item.name, 'Embed section…');
      expect(item.allKeywords, containsAll(['embed', 'webwork', 'section']));
    });

    test('SWB2-12: an embed core inserted is read by the editor at its '
        'place, and survives the YAML round-trip [2026-07-20]', () async {
      final doc = sampleDoc();
      final section = doc.sections[idHost]!;
      var minted = 0;
      webworkInsertReference(
        host: section,
        ref: WebworkRef.section(idTodo),
        newId: () => 'swb2-embed-${minted++}',
        blockIndex: 1,
      );

      const codec = WebworkBlocksCodec();
      final node = codec.documentFromSection(section).nodeAtPath([1]);
      expect(node, isNotNull);
      expect(node!.type, webworkEmbedBlockType);
      expect(node.attributes[webworkEmbedRefKey], '#$idTodo');

      const sectionCodec = WebworkSectionCodec();
      final decoded = sectionCodec.decode(sectionCodec.encode(section));
      final reloaded = codec.documentFromSection(decoded);
      expect(reloaded.nodeAtPath([1])!.type, webworkEmbedBlockType);
    });
  });

  group('swb2 SP-DOC — no hidden Rust/cloud coupling (assertion 4)', () {
    test('SWB2-13: appflowy_editor has no Rust/FFI/collab/cloud deps '
        '[2026-07-20]', () {
      final packageConfig = File('.dart_tool/package_config.json');
      expect(packageConfig.existsSync(), isTrue);
      final config =
          jsonDecode(packageConfig.readAsStringSync()) as Map<String, dynamic>;
      final packages = (config['packages'] as List).cast<Map<String, dynamic>>();
      final editor = packages.singleWhere((p) => p['name'] == 'appflowy_editor');
      final rootUri = Uri.parse(editor['rootUri'] as String);
      final rootDir = rootUri.isScheme('file')
          ? Directory.fromUri(rootUri)
          : Directory.fromUri(
              File('.dart_tool/package_config.json').absolute.parent.uri
                  .resolveUri(rootUri),
            );
      final pubspec =
          File('${rootDir.path}${Platform.pathSeparator}pubspec.yaml')
              .readAsStringSync();

      const forbidden = [
        'flutter_rust_bridge',
        'appflowy_backend',
        'appflowy_editor_sync',
        'dart_ffi',
        'grpc',
        'web_socket_channel',
        'supabase',
        'amplify',
        'firebase',
      ];
      for (final dep in forbidden) {
        expect(pubspec.contains('$dep:'), isFalse,
            reason: 'appflowy_editor must not depend on $dep');
      }
      // And no native build hookups shipped with the package.
      for (final native in ['android', 'ios', 'macos', 'linux', 'windows']) {
        expect(
          Directory('${rootDir.path}${Platform.pathSeparator}$native')
              .existsSync(),
          isFalse,
          reason: 'appflowy_editor ships no native platform code ($native)',
        );
      }
    });
  });
}
