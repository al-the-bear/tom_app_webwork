/// woneprpd117 — the `preferences` group's default categories are the D2 §3.3
/// root context the shell resolves against.
///
/// A section with no explicit categories inherits them in the Search panel, on
/// a board and in the Boards area. The case a straightforward implementation
/// gets wrong is **changing the setting**: `WebworkSearch.follow` holds its
/// defaults for the life of its subscription, so asking the index again
/// answers with the old resolution. Every open document has to be re-followed,
/// and the proof is an edit made *after* the change resolving against the new
/// set — an implementation that merely re-indexed once would pass the first
/// assertion and fail that one.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const idRoot = '00000000-0000-4000-8000-000000001171';
const idChild = '00000000-0000-4000-8000-000000001172';
const idLater = '00000000-0000-4000-8000-000000001173';
const idOwn = '00000000-0000-4000-8000-000000001174';
const locator = 'a.webwork';

WebworkAppState buildState(WebworkPreferencesController preferences) {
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
    preferences: preferences,
  );
}

/// A root, a child with no categories, and a child that overrides with its
/// own — the override must not pick the defaults up.
WebworkDocument doc() {
  final d = WebworkDocument.of(rootId: idRoot, sections: [
    WebworkSection(
      id: idRoot,
      headline: 'Root',
      type: WebworkSectionType.container,
    ),
  ]);
  d.createSection(
    id: idChild,
    type: WebworkSectionType.text,
    headline: 'Plain',
  );
  d.createSection(
    id: idOwn,
    type: WebworkSectionType.text,
    headline: 'Own',
    categories: const ['private'],
  );
  d.markClean();
  return d;
}

Set<String> hits(WebworkAppState state, String category) => state.search
    .query(WebworkSearchQuery(category: category))
    .map((e) => e.sectionId)
    .toSet();

WebworkRoamingPreferences withDefaults(List<String> categories) =>
    WebworkRoamingPreferences.defaults.copyWith(defaultCategories: categories);

void main() {
  group('WONEPRPD117 default categories are the shell\'s root context', () {
    test('WONEPRPD117-1: a section with no categories is found under the '
        'defaults [0930]', () {
      final preferences = WebworkPreferencesController()
        ..adopt(withDefaults(['team']));
      final state = buildState(preferences);
      addTearDown(state.dispose);
      state.workspace.openDocument(
        WebworkOpenDocument(locator: locator, document: doc()),
      );

      expect(
        hits(state, 'team'),
        {idRoot, idChild},
        reason:
            'the root and the child that states nothing inherit the '
            'configured defaults (D2 §3.3); an overriding child does not',
      );
      expect(hits(state, 'private'), {idOwn});
    });

    test('WONEPRPD117-2: changing the setting re-resolves every open document, '
        'including edits made afterwards [0930]', () async {
      final preferences = WebworkPreferencesController();
      final state = buildState(preferences);
      addTearDown(state.dispose);
      final document = doc();
      state.workspace.openDocument(
        WebworkOpenDocument(locator: locator, document: document),
      );
      expect(hits(state, 'team'), isEmpty);

      await preferences.apply(withDefaults(['team']));
      expect(
        hits(state, 'team'),
        {idRoot, idChild},
        reason:
            'no close and reopen: the setting change must reach the '
            'index of a document that is already open',
      );

      await preferences.apply(withDefaults(['other']));
      expect(
        hits(state, 'team'),
        isEmpty,
        reason: 'the old defaults must stop resolving',
      );

      // The half that separates re-following from re-indexing once: the
      // subscription itself resolves later edits, so it must hold the new set.
      document.createSection(
        id: idLater,
        type: WebworkSectionType.text,
        headline: 'Later',
      );
      expect(
        hits(state, 'other'),
        {idRoot, idChild, idLater},
        reason:
            'a section created after the change inherits the NEW '
            'defaults; a subscription still holding the old set resolves it '
            'against those',
      );
      expect(hits(state, 'team'), isEmpty);
    });

    test('WONEPRPD117-3: a board and the Boards area see the same defaults '
        '[0930]', () async {
      final preferences = WebworkPreferencesController();
      final state = buildState(preferences);
      addTearDown(state.dispose);
      final document = doc();
      state.workspace.openDocument(
        WebworkOpenDocument(locator: locator, document: document),
      );

      expect(state.renderScopeFor(document).categoryDefaults, isEmpty);
      await preferences.apply(withDefaults(['team']));
      expect(
        state.renderScopeFor(document).categoryDefaults,
        {'team'},
        reason:
            'a board in a tab projects through the render scope, so the '
            'scope carries the defaults',
      );

      document.createSection(
        id: idLater,
        type: WebworkSectionType.todo,
        headline: 'Tasks',
        content: const {
          'items': [
            {'id': 'task-1', 'title': 'Write it', 'status': 'not-started'},
          ],
        },
      );
      final overview = WebworkBoardsOverview.build(
        documents: state.workspace.documents,
        documentDefaults: state.categoryDefaults,
      );
      expect(
        overview.todos.single.categories,
        {'team'},
        reason:
            'the Boards area resolves a row against the defaults the '
            'board resolves its card against, so the two agree',
      );
    });

    test(
      'WONEPRPD117-4: the setting change repaints the shell [0930]',
      () async {
        final preferences = WebworkPreferencesController();
        final state = buildState(preferences);
        addTearDown(state.dispose);
        var notified = 0;
        state.addListener(() => notified++);

        await preferences.apply(withDefaults(['team']));
        expect(
          notified,
          greaterThan(0),
          reason: 'a board projects in build, so it needs the rebuild',
        );
      },
    );

    test('WONEPRPD117-5: a disposed shell stops listening [0930]', () async {
      final preferences = WebworkPreferencesController();
      final state = buildState(preferences);
      state.workspace.openDocument(
        WebworkOpenDocument(locator: locator, document: doc()),
      );
      state.dispose();

      // A listener left behind would notify a disposed ChangeNotifier, which
      // throws.
      await preferences.apply(withDefaults(['team']));
    });
  });
}
