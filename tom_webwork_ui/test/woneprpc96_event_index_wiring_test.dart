/// woneprpc96 — the shell holds one converged event index per open document.
///
/// The mirror of `woneprpc96_todo_index_wiring`'s subject one index over: the
/// core suite proves convergence, this proves the shell holds one, feeds it
/// from the subscription it already has, drops it on close, and rebuilds it
/// when the folder's D11 store arrives or is replaced.
///
/// **Which consumer reads the held index is still not observable**, and I
/// expected otherwise. The D9 §6.2 aggregate export now reads it, and an
/// export is a file a test can diff — but pointing that export back at a fresh
/// build leaves every assertion green, because a fresh build is *correct*. The
/// two differ only when convergence is broken, and that is what the core suite
/// tests directly. So this file asserts the holding, the feeding, the dropping
/// and the rebinding; the *reading* is a performance obligation documented
/// where the parameter is declared, exactly as in `woneprpc95`.
///
/// The index held here is the **document-scoped** half of D9 §5. A calendar
/// *section*'s editor gets its own index over that one body plus the folder's
/// sidecar — a different scope, not a filter of this one — which is why the
/// content-view registration still builds its own and this does not change it.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const idRoot = '00000000-0000-4000-8000-000000000601';
const idCal = '00000000-0000-4000-8000-000000000602';

WebworkAppState buildState() {
  final keys = WebworkKeyController(
    provider: WebworkKeyProvider(),
    store: TomInMemoryKeyStore(),
  );
  return WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: const [TomLocalFileSystemStorage()],
    ),
    keys: keys,
  );
}

Map<String, Object?> appointment(String id, String title, String day) => {
      'id': id,
      'title': title,
      'start': '2026-03-${day}T09:00:00Z',
      'end': '2026-03-${day}T10:00:00Z',
    };

WebworkDocument doc() {
  final d = WebworkDocument.of(rootId: idRoot, sections: [
    WebworkSection(
    id: idRoot, headline: 'Root', type: WebworkSectionType.container),
    WebworkSection(
      id: idCal,
      headline: 'Calendar',
      type: WebworkSectionType.calendar,
      content: {
        'appointments': [appointment('a1', 'Standup', '02')],
      },
    ),
  ]);
  d.markClean();
  return d;
}

List<String> titlesOf(WebworkEventIndex? index) =>
    (index?.entries ?? const []).map((e) => e.payload.title).toList();

void main() {
  group('WONEPRPC96 the shell holds a converged event index', () {
    test('WONEPRPC96-7: an edit converges the held index, with nothing asked '
        '[0922]', () {
      final state = buildState();
      addTearDown(state.dispose);

      final document = doc();
      state.workspace.openDocument(
          WebworkOpenDocument(locator: 'a.webwork', document: document));
      expect(titlesOf(state.eventIndexFor('a.webwork')), ['Standup']);

      document.updateContent(idCal, {
        'appointments': [
          appointment('a1', 'Renamed', '02'),
          appointment('a2', 'Added', '03'),
        ],
      });

      expect(titlesOf(state.eventIndexFor('a.webwork')), ['Renamed', 'Added']);
    });

    test('WONEPRPC96-8: the held index is the same object across edits [0922]',
        () {
      final state = buildState();
      addTearDown(state.dispose);

      final document = doc();
      state.workspace.openDocument(
          WebworkOpenDocument(locator: 'a.webwork', document: document));
      final first = state.eventIndexFor('a.webwork');

      document.updateHeadline(idCal, 'Renamed section');

      expect(identical(state.eventIndexFor('a.webwork'), first), isTrue,
          reason: 'a shell that replaced it per change would be doing a full '
              'rebuild wearing an update\'s clothes');
    });

    test('WONEPRPC96-9: closing drops the index and stops converging it '
        '[0922]', () {
      final state = buildState();
      addTearDown(state.dispose);

      final document = doc();
      state.workspace.openDocument(
          WebworkOpenDocument(locator: 'a.webwork', document: document));
      final held = state.eventIndexFor('a.webwork')!;

      state.workspace.closeDocument('a.webwork');
      expect(state.eventIndexFor('a.webwork'), isNull);

      document.updateContent(idCal, {
        'appointments': [appointment('a1', 'After the close', '02')],
      });
      expect(titlesOf(held), ['Standup'],
          reason: 'a dropped index that keeps converging is work done for a '
              'document nobody has open');
    });

    test('WONEPRPC96-10: a replaced model is indexed instead of as well '
        '[0922]', () {
      final state = buildState();
      addTearDown(state.dispose);

      final first = doc();
      state.workspace.openDocument(
          WebworkOpenDocument(locator: 'a.webwork', document: first));

      final merged = doc();
      merged.updateContent(idCal, {
        'appointments': [appointment('a9', 'Converged', '04')],
      });
      state.workspace.openDocument(
          WebworkOpenDocument(locator: 'a.webwork', document: merged));
      expect(titlesOf(state.eventIndexFor('a.webwork')), ['Converged']);

      first.updateContent(idCal, {
        'appointments': [appointment('a1', 'From the old model', '02')],
      });
      expect(titlesOf(state.eventIndexFor('a.webwork')), ['Converged'],
          reason: 'the superseded model must not reach the locator that moved '
              'on — the §8.3 merge case');
    });

  });
}
