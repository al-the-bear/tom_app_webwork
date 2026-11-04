/// woneprpc67 — the shell's end of the D2 §4.1 block anchor.
///
/// `WebworkAppState.setBlockSelection` existed and had no production caller:
/// every registered view inherited a discarding default, so the annotation
/// panel's block-anchor branch — written, tested and reachable only from a
/// test — could never be entered in the running app. What this file covers is
/// the shell half of the fix: a tab's rendering is the **one** context that
/// wires the report, and what arrives there is turned into a selection naming
/// that tab's document and section.
///
/// The two properties that are not obvious:
///
///  * the report is **deferred out of a build** (C67-32). The four reporters
///    are driven by their editors' own notifiers — a `ValueNotifier`, a
///    `PlutoGridStateManager`, a `FocusNode` — which fire whenever the editor
///    decides, including mid-layout. Marking the shell dirty then is an error,
///    and one raised from inside a third-party editor's build is not
///    attributable to the line that caused it.
///  * an **embedded** section does not report (C67-33). A §3.7 embed is drawn
///    inside another section's scope, so its selection is not the tab's
///    subject and an anchor from it would name the wrong section.
library;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const locator = 'memory:c67.webwork';
const idRoot = 'c6700000-0000-4a5b-8c6d-00000000aaaa';
const idText = 'c6700000-0000-4a5b-8c6d-00000000bbbb';

WebworkDocument _doc() => WebworkDocument.of(
  rootId: idRoot,
  sections: [
    WebworkSection(
      id: idRoot,
      headline: 'Root',
      type: WebworkSectionType.container,
      children: const [WebworkChild(ref: WebworkRef(sectionId: idText))],
    ),
    WebworkSection(
      id: idText,
      headline: 'A note',
      type: WebworkSectionType.text,
      content: {
        'blocks': [
          {
            'id': 'blk-one',
            'type': 'paragraph',
            'data': {
              'delta': [
                {'insert': 'Hello'},
              ],
            },
          },
        ],
      },
    ),
  ],
);

/// A stand-in content view that reports whatever the test tells it to.
///
/// Stub rather than a real editor, and deliberately: seam S26 forbids
/// `tom_webwork_ui` from naming a content-type package, so the shell cannot
/// reach one even in a test. The four real reporters are asserted in their own
/// packages; what the shell owes is that a report arriving from *any* of them
/// becomes a selection naming this tab.
class _ReportingBody extends StatefulWidget {
  const _ReportingBody({required this.data, this.reportDuringBuild});

  final WebworkContentViewContext data;

  /// When set, the body reports this id from inside its own `build` — the
  /// timing a notifier-driven editor produces and the one that used to throw.
  final String? reportDuringBuild;

  @override
  State<_ReportingBody> createState() => _ReportingBodyState();
}

class _ReportingBodyState extends State<_ReportingBody> {
  @override
  Widget build(BuildContext context) {
    final duringBuild = widget.reportDuringBuild;
    if (duringBuild != null) widget.data.onBlockSelected(duringBuild);
    return Column(
      children: [
        TextButton(
          key: const Key('c67-select'),
          onPressed: () => widget.data.onBlockSelected('blk-one'),
          child: const Text('select'),
        ),
        TextButton(
          key: const Key('c67-clear'),
          onPressed: () => widget.data.onBlockSelected(null),
          child: const Text('clear'),
        ),
      ],
    );
  }
}

WebworkAppState _harness({String? reportDuringBuild}) {
  final keys = WebworkKeyController(
    provider: TomKdbxKeyProvider(),
    store: TomInMemoryKeyStore(),
  );
  final app = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: const [TomLocalFileSystemStorage()],
    ),
    keys: keys,
  );
  app.registry.register(
    WebworkSectionType.text,
    (context, data) =>
        _ReportingBody(data: data, reportDuringBuild: reportDuringBuild),
  );
  app.workspace.openDocument(
    WebworkOpenDocument(locator: locator, document: _doc()),
  );
  app.workspace.openSection(locator: locator, sectionId: idText);
  return app;
}

Widget _host(WebworkAppState app) => MaterialApp(
  home: WebworkAppScope(
    state: app,
    child: Scaffold(
      body: SizedBox(
        width: 900,
        height: 600,
        child: WebworkSectionEditor(
          target: app.workspace.activePane.activeTab!.target,
          viewMode: app.workspace.activePane.activeTab!.viewMode,
          onViewMode: (mode) => app.workspace
              .setViewMode(app.workspace.activePane.activeTab!, mode),
        ),
      ),
    ),
  ),
);

void main() {
  group('woneprpc67 the tab wires the block report', () {
    testWidgets('C67-30: a report becomes a selection naming this tab [0921]', (
      tester,
    ) async {
      final app = _harness();
      await tester.pumpWidget(_host(app));
      await tester.pumpAndSettle();
      expect(app.blockSelection, isNull, reason: 'nothing selected yet');

      await tester.tap(find.byKey(const Key('c67-select')));
      await tester.pumpAndSettle();

      expect(
        app.blockSelection,
        const WebworkBlockSelection(
          documentLocator: locator,
          sectionId: idText,
          blockId: 'blk-one',
        ),
      );
      expect(
        app.blockSelection!.appliesTo(locator, idText),
        isTrue,
        reason:
            'this is the predicate the annotation panel branches on — '
            'the whole reason the report has to carry a locator and a '
            'section rather than a bare id',
      );
    });

    testWidgets('C67-31: a null report clears the selection [0921]', (
      tester,
    ) async {
      final app = _harness();
      await tester.pumpWidget(_host(app));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('c67-select')));
      await tester.pumpAndSettle();
      expect(app.blockSelection, isNotNull);

      await tester.tap(find.byKey(const Key('c67-clear')));
      await tester.pumpAndSettle();
      expect(app.blockSelection, isNull);
    });

    testWidgets('C67-32: a report from inside a build does not throw [0921]', (
      tester,
    ) async {
      final app = _harness(reportDuringBuild: 'blk-one');
      await tester.pumpWidget(_host(app));
      await tester.pumpAndSettle();

      expect(
        tester.takeException(),
        isNull,
        reason:
            'setBlockSelection notifies, and notifying while the tree '
            'is being built is an error — so the shell defers it',
      );
      expect(
        app.blockSelection?.blockId,
        'blk-one',
        reason: 'deferred, not dropped',
      );
      expect(SchedulerBinding.instance.schedulerPhase, SchedulerPhase.idle);
    });

    testWidgets('C67-33: an embedded section keeps the discarding default '
        '[0921]', (tester) async {
      final app = _harness();
      final doc = app.workspace.documentFor(
        app.workspace.activePane.activeTab!,
      )!;
      late WebworkContentViewContext embedded;
      await tester.pumpWidget(
        MaterialApp(
          home: WebworkAppScope(
            state: app,
            child: Scaffold(
              body: Builder(
                builder: (context) {
                  embedded = WebworkContentViewContext(
                    scope: app.renderScopeFor(doc),
                    section: doc.sections[idText]!,
                    onChanged: () {},
                  ).embed(doc.sections[idText]!, depth: 1);
                  return const SizedBox();
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Reporting from an embed must be a no-op rather than an anchor on the
      // host tab's section, which is not the section the embed shows.
      embedded.onBlockSelected('blk-one');
      await tester.pumpAndSettle();
      expect(app.blockSelection, isNull);
    });
  });
}
