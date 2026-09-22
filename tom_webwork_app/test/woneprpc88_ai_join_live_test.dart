/// woneprpc88 — one §5 action end to end, through a **real** transport.
///
/// `woneprpb25`'s twelve widget tests all run against a fake provider, which is
/// right for what they assert: the interesting cases are what the surface does
/// when nothing is reachable, and a fake is the only way to make "nothing is
/// reachable" reproducible. `woneprp8`'s live suites prove the transport. So
/// the transport is proved and the surface is proved, and **nothing proves the
/// join** — the assembler's prompt reaching a model, and the model's answer
/// reaching a write.
///
/// This is the join, and it lives in `tom_webwork_app` because that is the one
/// package allowed to name both halves: seam S26 keeps `tom_webwork_ui` off
/// `tom_webwork_ai`, so a live AI test cannot be written in the shell's own
/// package. The composition root is also where the join genuinely is.
///
/// **§5.3 is the valuable one, and the reason is parsing.** Generation appends
/// whatever prose arrives; categorization has to *read* the answer, and the
/// prompt asks the model not to use D2's `+`/`-` inheritance prefixes. A model
/// that ignores that instruction writes a category named `+api-docs`, which is
/// not a category but an inheritance operator — a class of failure a fake
/// provider returning a canned string can never produce.
///
/// ```bash
/// # Hosted — VS Code running, with the Tom extension's CLI server started.
/// # The credential is the editor's; Webwork never sees one.
/// export WEBWORK_AI_LIVE_HOSTED=1
/// flutter test test/woneprpc88_ai_join_live_test.dart
///
/// # Standalone — a Node >= 20 and an Anthropic key of your own.
/// export WEBWORK_AI_LIVE=1 ANTHROPIC_API_KEY=sk-...
/// flutter test test/woneprpc88_ai_join_live_test.dart
/// ```
///
/// **A satisfied gate is not a credentialed backend.** Both variables mean "a
/// transport should be reachable", and a reachable transport can still have no
/// model behind it: measured on 2026-09-22 with the CLI server running and no
/// Anthropic credential available to it, the server accepted the query and sent
/// nothing for 60 s — `woneprpb39`'s stall bound firing exactly as designed,
/// and reported as `timeout` rather than as a missing credential. So a failure
/// here is not automatically a defect in Webwork; read the message before
/// believing it. `woneprpd111` covers making that distinction cheap.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_ai/tom_webwork_ai.dart';
import 'package:tom_webwork_app/src/content_views.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_io.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const _liveVar = 'WEBWORK_AI_LIVE';
const _liveHostedVar = 'WEBWORK_AI_LIVE_HOSTED';
const _keyVar = 'ANTHROPIC_API_KEY';
const _workspaceVar = 'WEBWORK_AI_LIVE_WORKSPACE';

const locator = 'c88.webwork';
const idRoot = 'c8800000-0000-4000-8000-000000000001';
const idText = 'c8800000-0000-4000-8000-000000000002';

bool _set(String name) {
  final value = Platform.environment[name];
  return value != null && value.isNotEmpty;
}

/// The transports this environment has asked for, in the selector's own order.
///
/// Built from the same variables `woneprp8` uses rather than from a second
/// convention: a developer who has exported one of them expects every live AI
/// suite to wake up, not a subset that depends on which file they ran.
List<WebworkAiTransport> _transports() => [
      if (_set(_liveHostedVar))
        HostedCliServerAiTransport(
          workspaceName: Platform.environment[_workspaceVar],
        ),
      if (_set(_liveVar) && _set(_keyVar))
        StandaloneNodeAiTransport(apiKey: Platform.environment[_keyVar]!),
    ];

/// A document with one text section carrying enough prose to categorize.
///
/// Real sentences rather than lorem ipsum, because §5.3's whole risk is what a
/// model does with the *content* — a section that says nothing gives it nothing
/// to be wrong about.
WebworkDocument _doc() {
  final d = WebworkDocument(rootId: idRoot)
    ..adoptSection(
      WebworkSection(
        id: idRoot,
        headline: 'Root',
        type: WebworkSectionType.container,
        children: const [WebworkChild(ref: WebworkRef(sectionId: idText))],
      ),
    )
    ..adoptSection(
      WebworkSection(
        id: idText,
        headline: 'Deploying the API gateway',
        type: WebworkSectionType.text,
        content: {
          'format': webworkDocFormat,
          'blocks': <Object?>[
            {
              'id': 'c88-block-1',
              'type': 'paragraph',
              'data': {
                'delta': [
                  {
                    'insert': 'The gateway is deployed with Terraform to the '
                        'staging account first. Rollbacks are performed by '
                        'reverting the module version and re-applying.',
                  },
                ],
              },
            },
          ],
        },
      ),
    );
  return d;
}

WebworkAppState _buildState(WebworkAiController ai) {
  final keys = WebworkKeyController(
    provider: WebworkKeyProvider(),
    store: InMemoryWebworkKeyStore(),
  );
  final state = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: const [LocalFileSystemStorage()],
    ),
    keys: keys,
    ai: ai,
  );
  registerWebworkContentViews(state);
  return state;
}

/// Waits for [finder] to appear, alternating real time with frames.
///
/// Two things here are not style. **`pump` must not be called inside
/// `runAsync`** — the binding asserts `_parentZone != null` and the failure
/// arrives as an assertion from inside the framework, which says nothing about
/// the test. And the wait is **bounded, with its own message**: a far end that
/// accepts a query and never answers is the documented shape of an Agent SDK
/// with no usable credential (`woneprpb39`), and letting the framework's
/// five-minute timeout fire instead reports "test timed out", which sends a
/// reader to look at the test rather than at the backend.
Future<void> _waitFor(
  WidgetTester tester,
  Finder finder, {
  Duration limit = const Duration(minutes: 2),
  required String what,
}) async {
  final deadline = DateTime.now().add(limit);
  while (finder.evaluate().isEmpty) {
    if (DateTime.now().isAfter(deadline)) {
      fail('Waited ${limit.inSeconds}s for $what and it never arrived. The '
          'transport was reachable — the gate opened — so this is the far end '
          'accepting the query and going quiet, which is what an Agent SDK '
          'with no usable Anthropic credential does. Check that the editor (or '
          'the standalone server) can actually reach a model before reading '
          'this as a defect in Webwork.');
    }
    // Real time passes here and frames are pumped outside it, never together.
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 250)),
    );
    await tester.pump();
  }
}

Widget _host(WebworkAppState state) => MaterialApp(
      home: WebworkAppScope(
        state: state,
        child: const Scaffold(body: SafeArea(child: WebworkShell())),
      ),
    );

void main() {
  final transports = _transports();
  final reason = transports.isEmpty
      ? 'set $_liveHostedVar=1 (VS Code running, CLI server started) or '
          '$_liveVar=1 with $_keyVar to run one §5 action against a real model'
      : null;

  group('woneprpc88 the §5 surface over a live transport', () {
    late WebworkAiTransportSelector selector;
    late WebworkAiController ai;

    setUp(() async {
      selector = WebworkAiTransportSelector(_transports());
      await selector.initialize();
      ai = WebworkAiController(
        provider: AnthropicWebworkAiProvider(selector: selector),
      );
    });

    tearDown(() async {
      ai.dispose();
      await selector.dispose();
    });

    testWidgets(
        'WONEPRPC88-L1: §5.1 generate reaches a real model and its answer '
        'reaches the document, reversibly', (tester) async {
      expect(ai.isAvailable, isTrue,
          reason: 'the gate must be open before the surface can be asked '
              'anything — if this fails the transport is the subject, not the '
              'join');

      final state = _buildState(ai);
      addTearDown(state.dispose);
      await tester.pumpWidget(_host(state));
      state.workspace.openDocument(
        WebworkOpenDocument(locator: locator, document: _doc()),
      );
      state.workspace.openSection(locator: locator, sectionId: idText);
      await tester.pumpAndSettle();

      final document = state.workspace.documents[locator]!;
      final before =
          (document.sections[idText]!.content['blocks'] as List).length;

      await tester.tap(find.byKey(const Key('webwork-action-ai')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('webwork-ai-generate')));
      // The model, not the framework: a real completion takes seconds, and
      // `pumpAndSettle` would give up long before one arrives.
      await _waitFor(
        tester,
        find.byKey(const Key('webwork-ai-result')),
        what: "the model's generated text",
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('webwork-ai-apply')));
      await tester.pumpAndSettle();

      final after =
          (document.sections[idText]!.content['blocks'] as List).length;
      expect(after, greaterThan(before),
          reason: 'the model answered and the answer became blocks');

      state.undoFor(locator)!.manager.undo();
      await tester.pumpAndSettle();
      expect((document.sections[idText]!.content['blocks'] as List).length,
          before,
          reason: '§7: an applied result is one undo unit, and the recorded '
              'inverse restores the document exactly');
    }, timeout: const Timeout(Duration(minutes: 5)));

    testWidgets(
        'WONEPRPC88-L2: §5.3 categorize — whatever the model returned reaches '
        '`section.categories` as PLAIN names', (tester) async {
      // The one §5 point whose answer must be parsed. A model that ignores the
      // "no + or - prefixes" instruction writes an inheritance operator into a
      // category list, and D2 §3 reads `+x` as "add to inherited" rather than
      // as a name. No fake provider can produce that.
      final state = _buildState(ai);
      addTearDown(state.dispose);
      await tester.pumpWidget(_host(state));
      state.workspace.openDocument(
        WebworkOpenDocument(locator: locator, document: _doc()),
      );
      state.workspace.openSection(locator: locator, sectionId: idText);
      await tester.pumpAndSettle();

      final document = state.workspace.documents[locator]!;
      final before = [...document.sections[idText]!.categories];

      await tester.tap(find.byKey(const Key('webwork-action-ai')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('webwork-ai-categorize')));
      await _waitFor(
        tester,
        find.byKey(const Key('webwork-ai-apply')),
        what: "the model's suggested categories",
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('webwork-ai-apply')));
      await tester.pumpAndSettle();

      final after = document.sections[idText]!.categories;
      expect(after.length, greaterThan(before.length),
          reason: 'the model proposed at least one category and it landed');

      for (final name in after) {
        expect(name, isNotEmpty);
        expect(name.startsWith('+'), isFalse,
            reason: 'THE POINT: "$name" carries D2 §3\'s additive prefix, so '
                'the model ignored the prompt and the surface passed an '
                'inheritance operator off as a category name');
        expect(name.startsWith('-'), isFalse,
            reason: '"$name" carries the subtractive prefix');
        expect(name.trim(), name,
            reason: '"$name" was not trimmed, so the split left whitespace in '
                'a name that will not match anything');
      }

      state.undoFor(locator)!.manager.undo();
      await tester.pumpAndSettle();
      expect(document.sections[idText]!.categories, before);
    }, timeout: const Timeout(Duration(minutes: 5)));
  }, skip: reason);
}
