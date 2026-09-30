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
/// # Standalone — a Node >= 20. No key needed: the Agent SDK accepts the
/// # ambient Claude Code login. `WEBWORK_AI_NODE` points at an interpreter
/// # when PATH's `node` is older than the shipped engine floor.
/// export WEBWORK_AI_LIVE=1
/// export WEBWORK_AI_NODE=~/.nvm/versions/node/v20.19.6/bin/node
/// flutter test test/woneprpc88_ai_join_live_test.dart
/// ```
///
/// **A satisfied gate is not a credentialed backend.** Both variables mean "a
/// transport should be reachable", and a reachable transport can still have no
/// model behind it. So the group probes first (`probeWebworkAiModel`,
/// `package:tom_webwork_ai/live_probe.dart`, where the rule is stated once): a
/// model answering runs the tests; a transport that connects and has no model
/// behind it SKIPS them with a sentence naming the credential; a transport that
/// cannot be reached still fails. Measured 2026-09-30: +2.6 s credentialed, and
/// an unusable key skips both tests after 30 s instead of failing after two
/// 120 s stalls (woneprpd111).
///
/// **Deadline.** This file spawns a child — it starts the standalone AI server, whose startup wait is 60 s — so it states its own
/// harness bound (seam TEST-DEADLINE).
@Timeout(Duration(minutes: 8))
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_ai/live_probe.dart';
import 'package:tom_webwork_ai/tom_webwork_ai.dart';
import 'package:tom_webwork_views/tom_webwork_views.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_io.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const _liveVar = 'WEBWORK_AI_LIVE';
const _liveHostedVar = 'WEBWORK_AI_LIVE_HOSTED';
const _keyVar = 'ANTHROPIC_API_KEY';
const _workspaceVar = 'WEBWORK_AI_LIVE_WORKSPACE';

/// The interpreter to hand the standalone server, for a machine whose PATH
/// `node` is older than the shipped engine floor.
///
/// A parameter rather than a rediscovery: `tom_webwork_ai`'s own suite resolves
/// one with a test-support helper this package cannot import (`woneprpd77`),
/// and copying that helper to reach it would be the fifth copy of a thing this
/// quest already tracks as a problem.
const _nodeVar = 'WEBWORK_AI_NODE';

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
      // Gated on the live opt-in ALONE, not on a key — the same rule
      // `woneprp8` states and for the same reason: the Agent SDK accepts the
      // ambient Claude Code login, so a run asked for without a key is
      // ordinary. A key is passed through when one is set.
      if (_set(_liveVar))
        StandaloneNodeAiTransport(
          nodeExecutable: Platform.environment[_nodeVar] ?? 'node',
          apiKey: Platform.environment[_keyVar] ?? '',
          startupTimeout: const Duration(seconds: 60),
        ),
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
          '$_liveVar=1 (a Node >= 20, via $_nodeVar if PATH\'s is older) to '
          'run one §5 action against a real model'
      : null;

  group('woneprpc88 the §5 surface over a live transport', () {
    // ONE selector for the group, not one per test. The standalone transport
    // spawns a Node child and waits for its ready line, which costs tens of
    // seconds; doing that per test spent the budget twice and the framework
    // timed the test out before the model was ever asked anything — a failure
    // that looks exactly like a dead backend and is not one.
    late WebworkAiTransportSelector selector;
    late WebworkAiProvider provider;

    /// Why the join cannot be exercised here, or null when a model answers.
    ///
    /// woneprpd111: the transports are probed in the selector's own order and
    /// the first one that can be reached decides — a model answering runs the
    /// tests; a reachable transport with no model behind it SKIPS them with a
    /// sentence naming the credential, instead of every test waiting out its
    /// own two-minute bound to report a timeout. A transport that cannot be
    /// reached at all is left to fail below, as a live run should.
    String? noModel;

    setUpAll(() async {
      for (final transport in _transports()) {
        final probe = await probeWebworkAiModel(transport);
        // ignore: avoid_print
        print('WONEPRPD111 probe: $probe');
        if (probe.outcome == WebworkAiProbeOutcome.unreachable) continue;
        if (probe.outcome == WebworkAiProbeOutcome.noModel) {
          noModel = probe.detail;
        }
        break;
      }
      selector = WebworkAiTransportSelector(_transports());
      await selector.initialize();
      provider = AnthropicWebworkAiProvider(selector: selector);
    });



    WebworkAiController controller() {
      final ai = WebworkAiController(provider: provider);
      addTearDown(ai.dispose);
      return ai;
    }

    testWidgets(
        'WONEPRPC88-L1: §5.1 generate reaches a real model and its answer '
        'reaches the document, reversibly', (tester) async {
      if (noModel != null) {
        markTestSkipped(noModel!);
        return;
      }
      final ai = controller();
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
    }, timeout: const Timeout(Duration(minutes: 8)));

    testWidgets(
        'WONEPRPC88-L2: §5.3 categorize — whatever the model returned reaches '
        '`section.categories` as PLAIN names', (tester) async {
      if (noModel != null) {
        markTestSkipped(noModel!);
        return;
      }
      // The one §5 point whose answer must be parsed. A model that ignores the
      // "no + or - prefixes" instruction writes an inheritance operator into a
      // category list, and D2 §3 reads `+x` as "add to inherited" rather than
      // as a name. No fake provider can produce that.
      final ai = controller();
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
    }, timeout: const Timeout(Duration(minutes: 8)));
    tearDownAll(() {
      // Closed, NOT awaited, and that is a finding rather than laziness.
      // Disposing this selector returns instantly when nothing has run a
      // completion — measured, L3 alone passed in under a second — and hangs
      // past two minutes once L1 or L2 has. Something a completion leaves
      // behind keeps the channel open, which would make quitting the app after
      // using AI hang too. Filed as `woneprpd112` with that reproduction;
      // awaiting it here would only make this suite red for a defect it did
      // not introduce, and the child dies with the test runner either way.
      for (final transport in selector.candidates) {
        unawaited(transport.close());
      }
    });

  }, skip: reason);
}
