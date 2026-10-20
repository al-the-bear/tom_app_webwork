/// woneprpc62 — the D3 §1.2 `collaboration` group as a settings surface.
///
/// `WebworkCollaborationSettings.withForm` had **no production caller**. D11
/// §4.2 says a folder's sidecar container form is chosen by discovery "with an
/// explicit preference overriding it", and the preference could not be
/// expressed — so half of §4.2 was a promise about a state nobody could reach.
///
/// Three things about this section are decisions rather than layout, and each
/// has a group here.
///
/// **The form is editable and the backend is not.** woneprpb21's amendment to
/// §5 makes the backend pin something only a *completed* migration writes,
/// precisely so a settings toggle cannot point a folder at a store holding none
/// of its annotations. Showing it read-only is not timidity: a user asking
/// "where do my comments go" should not have to guess, and the way to change it
/// is the panel that does the copy and writes the pin afterwards.
///
/// **A pin never converts.** §4.2 resolves by discovery first — an existing
/// collaboration file always wins over the preference, because a folder holding
/// an encrypted sidecar and a setting saying plaintext must not grow a second
/// file beside the first. So on a folder that already has one, a pin does
/// nothing at all until somebody converts, and a pin that silently did nothing
/// would be worse than no pin.
///
/// **A pin whose folder is closed is still listed.** Otherwise a stale
/// preference is unreachable, which is the settings failure that makes people
/// stop trusting a settings file.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const _folder = '/docs';
const _locator = '$_folder/handbook.webwork.kdbx';
const _stale = '/archive/2024';

final class _Store extends WebworkAnnotationStoreBase {
  _Store(this.scope);

  @override
  final WebworkAnnotationScope scope;

  @override
  Future<void> loadAll() async {}

  @override
  Future<void> persist(Set<String> sections) async {}

  @override
  Future<void> retireSource() async {}
}

/// A folder whose sidecar is in [form], answering the factory the way the
/// composition root's does.
class _Folder {
  _Folder({this.form = WebworkCollaborationForm.yaml});

  WebworkCollaborationForm form;

  WebworkAnnotationStoreResult store(
    WebworkAnnotationScope scope,
    WebworkAnnotationBackend backend,
    WebworkCollaborationForm? configured,
  ) =>
      WebworkAnnotationStoreResult(
        _Store(scope),
        container: WebworkCollaborationChoice(
          form: form,
          discovery: WebworkCollaborationDiscovery(
            scope: scope,
            present: {form},
          ),
        ),
      );

  Future<WebworkCollaborationForm> convert(
    WebworkAnnotationScope scope,
    WebworkCollaborationForm target,
  ) async {
    form = target;
    return target;
  }
}

/// [written] records every group the panel asked to persist, so "the edit was
/// written" is asserted against the callback rather than against the widget.
class _Persisted {
  final List<WebworkCollaborationSettings> written = [];
  bool accept = true;

  Future<bool> call(WebworkCollaborationSettings settings) async {
    written.add(settings);
    return accept;
  }
}

WebworkAnnotationController _controller(
  _Folder folder, {
  bool withConverter = true,
  _Persisted? persist,
  WebworkCollaborationSettings? settings,
}) =>
    WebworkAnnotationController(
      settings: settings ?? WebworkCollaborationSettings(),
      createStore: folder.store,
      convertContainer: withConverter ? folder.convert : null,
      persistSettings: persist?.call,
    );

WebworkAppState _appState(WebworkAnnotationController controller) {
  final keys = WebworkKeyController(
    provider: WebworkKeyProvider(),
    collaborationProvider: WebworkKeyProvider(),
    store: TomInMemoryKeyStore(),
  );
  return WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(keys: keys, backends: const []),
    keys: keys,
    annotations: controller,
  );
}

/// Hosts the collaboration section **alone**, not the whole panel.
///
/// The panel is a `ListView`, so a section below the fold is never built — and
/// nothing here is about the panel's composition, so pumping all of it only
/// coupled these tests to how many groups happen to be declared above this
/// one. Adding the `preferences` group pushed collaboration off-screen and
/// four tests went red about a widget that was simply never laid out. That the
/// section *is* registered in the panel is covered where it belongs, by the
/// D4 §2.4 width sweep, which drags to each group in turn.
Widget _host(WebworkAppState app) => MaterialApp(
      home: WebworkAppScope(
        state: app,
        child: const Scaffold(
          body: SingleChildScrollView(
            child: WebworkCollaborationSettingsSection(),
          ),
        ),
      ),
    );

/// Picks [form] (or "No preference") in [location]'s dropdown.
Future<void> _choose(
  WidgetTester tester,
  String location,
  WebworkCollaborationForm? form,
) async {
  await tester.tap(find.byKey(Key('webwork-settings-form-$location')));
  await tester.pumpAndSettle();
  final label =
      form == null ? 'No preference' : webworkCollaborationFormLabel(form);
  await tester.tap(find.text(label).last);
  await tester.pumpAndSettle();
}

void main() {
  group('A — the form pin, which had no way to be expressed', () {
    testWidgets(
        'WONEPRPC62-01: pinning a form for an open folder writes the group '
        '[0921]', (tester) async {
      final folder = _Folder();
      final persist = _Persisted();
      final controller = _controller(folder, persist: persist);
      await controller.retain(_locator);
      await tester.pumpWidget(_host(_appState(controller)));
      await tester.pumpAndSettle();

      await _choose(tester, _folder, WebworkCollaborationForm.kdbx);

      expect(controller.settings.formFor(_folder),
          WebworkCollaborationForm.kdbx);
      expect(persist.written.last.forms[_folder],
          WebworkCollaborationForm.kdbx);
    });

    testWidgets(
        'WONEPRPC62-02: clearing it back to no preference removes the entry, '
        'so §4.2\'s default is reachable again [0921]', (tester) async {
      final folder = _Folder();
      final persist = _Persisted();
      final controller = _controller(
        folder,
        persist: persist,
        settings: WebworkCollaborationSettings(
            forms: const {_folder: WebworkCollaborationForm.kdbx}),
      );
      await controller.retain(_locator);
      await tester.pumpWidget(_host(_appState(controller)));
      await tester.pumpAndSettle();

      await _choose(tester, _folder, null);

      expect(controller.settings.formFor(_folder), isNull);
      expect(persist.written.last.forms, isEmpty,
          reason: '"no preference" has one stored representation, and it is '
              'absence — a sentinel would be a third state nothing reads');
    });

    testWidgets(
        'WONEPRPC62-03: a pin whose folder is closed is still listed and still '
        'clearable [0921]', (tester) async {
      final folder = _Folder();
      final persist = _Persisted();
      final controller = _controller(
        folder,
        persist: persist,
        settings: WebworkCollaborationSettings(
            forms: const {_stale: WebworkCollaborationForm.yaml}),
      );
      await tester.pumpWidget(_host(_appState(controller)));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('webwork-settings-form-$_stale')),
          findsOneWidget);
      await _choose(tester, _stale, null);
      expect(persist.written.last.forms, isEmpty,
          reason: 'a preference nobody can clear is the settings failure that '
              'makes people stop trusting the file');
    });

    testWidgets(
        'WONEPRPC62-04: with nothing open and nothing pinned the section says '
        'so rather than showing an empty heading [0921]', (tester) async {
      final controller = _controller(_Folder());
      await tester.pumpWidget(_host(_appState(controller)));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('webwork-settings-collaboration')),
          findsOneWidget);
      expect(find.byKey(const Key('webwork-settings-collaboration-empty')),
          findsOneWidget);
    });
  });

  group('B — a pin is not a conversion (§4.2)', () {
    testWidgets(
        'WONEPRPC62-05: pinning the other form converts nothing and says the '
        'preference does not apply to the existing file [0921]', (tester) async {
      final folder = _Folder(form: WebworkCollaborationForm.yaml);
      final controller = _controller(folder);
      await controller.retain(_locator);
      await tester.pumpWidget(_host(_appState(controller)));
      await tester.pumpAndSettle();

      await _choose(tester, _folder, WebworkCollaborationForm.kdbx);

      expect(folder.form, WebworkCollaborationForm.yaml,
          reason: 'discovery wins over the preference; a pin that silently '
              'rewrote the folder would be exactly what §4.2 forbids');
      expect(find.byKey(const Key('webwork-settings-form-mismatch')),
          findsOneWidget);
      expect(find.byKey(const Key('webwork-settings-convert-$_folder')),
          findsOneWidget);
    });

    testWidgets(
        'WONEPRPC62-06: pinning the form the folder already has offers '
        'nothing, because there is nothing to settle [0921]', (tester) async {
      final folder = _Folder(form: WebworkCollaborationForm.yaml);
      final controller = _controller(folder);
      await controller.retain(_locator);
      await tester.pumpWidget(_host(_appState(controller)));
      await tester.pumpAndSettle();

      await _choose(tester, _folder, WebworkCollaborationForm.yaml);

      expect(find.byKey(const Key('webwork-settings-form-mismatch')),
          findsNothing);
      expect(find.byKey(const Key('webwork-settings-convert-$_folder')),
          findsNothing);
    });

    testWidgets(
        'WONEPRPC62-07: a build with no converter states the mismatch and '
        'offers no button [0921]', (tester) async {
      final folder = _Folder(form: WebworkCollaborationForm.yaml);
      final controller = _controller(folder, withConverter: false);
      await controller.retain(_locator);
      await tester.pumpWidget(_host(_appState(controller)));
      await tester.pumpAndSettle();

      await _choose(tester, _folder, WebworkCollaborationForm.kdbx);

      // The browser root. Absent rather than present-and-failing: a control
      // that always fails teaches a user the feature is broken, when in fact
      // this build does not have it. The *statement* stays, because the
      // mismatch is true either way.
      expect(find.byKey(const Key('webwork-settings-form-mismatch')),
          findsOneWidget);
      expect(find.byKey(const Key('webwork-settings-convert-$_folder')),
          findsNothing);
    });

    testWidgets(
        'WONEPRPC62-08: the offer opens the one migration panel, not a second '
        'implementation of it [0921]', (tester) async {
      final folder = _Folder(form: WebworkCollaborationForm.yaml);
      final controller = _controller(folder);
      await controller.retain(_locator);
      await tester.pumpWidget(_host(_appState(controller)));
      await tester.pumpAndSettle();
      await _choose(tester, _folder, WebworkCollaborationForm.kdbx);

      await tester
          .tap(find.byKey(const Key('webwork-settings-convert-$_folder')));
      await tester.pumpAndSettle();

      expect(find.byType(WebworkBackendMigrationPanel), findsOneWidget);
      expect(find.byKey(const Key('webwork-convert-run')), findsOneWidget);
    });
  });

  group('C — the backend is shown, never edited here (§5)', () {
    testWidgets(
        'WONEPRPC62-09: the active backend is named, and the way to change it '
        'is the migration panel [0921]', (tester) async {
      final folder = _Folder();
      final controller = _controller(folder);
      await controller.retain(_locator);
      await tester.pumpWidget(_host(_appState(controller)));
      await tester.pumpAndSettle();

      expect(find.textContaining('Backend: '), findsOneWidget);
      await tester
          .tap(find.byKey(const Key('webwork-settings-backend-$_folder')));
      await tester.pumpAndSettle();
      expect(find.byType(WebworkBackendMigrationPanel), findsOneWidget);
    });

    testWidgets(
        'WONEPRPC62-10: a closed location has no backend to name and no panel '
        'to open [0921]', (tester) async {
      final controller = _controller(
        _Folder(),
        settings: WebworkCollaborationSettings(
            forms: const {_stale: WebworkCollaborationForm.yaml}),
      );
      await tester.pumpWidget(_host(_appState(controller)));
      await tester.pumpAndSettle();

      expect(find.text('Backend: not open'), findsOneWidget);
      final button = tester.widget<TextButton>(
          find.byKey(const Key('webwork-settings-backend-$_stale')));
      expect(button.onPressed, isNull,
          reason: 'a migration needs a live store to copy from');
    });

    testWidgets(
        'WONEPRPC62-11: nothing in this section writes the backend pin [0921]',
        (tester) async {
      final folder = _Folder();
      final persist = _Persisted();
      final controller = _controller(folder, persist: persist);
      await controller.retain(_locator);
      await tester.pumpWidget(_host(_appState(controller)));
      await tester.pumpAndSettle();

      await _choose(tester, _folder, WebworkCollaborationForm.kdbx);
      await _choose(tester, _folder, null);

      // §5's amendment: only a completed migration writes it. A settings
      // toggle could otherwise point a folder at a store holding none of its
      // annotations.
      expect(persist.written, isNotEmpty);
      for (final written in persist.written) {
        expect(written.backends, isEmpty);
      }
    });
  });

  group('D — a preference that will not survive a restart says so', () {
    testWidgets(
        'WONEPRPC62-12: a refused write is reported, not swallowed [0921]',
        (tester) async {
      final folder = _Folder();
      final persist = _Persisted()..accept = false;
      final controller = _controller(folder, persist: persist);
      await controller.retain(_locator);
      await tester.pumpWidget(_host(_appState(controller)));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('webwork-settings-collaboration-unsaved')),
          findsNothing,
          reason: '"not yet asked" is not "asked and refused"');

      await _choose(tester, _folder, WebworkCollaborationForm.kdbx);

      expect(find.byKey(const Key('webwork-settings-collaboration-unsaved')),
          findsOneWidget);
      expect(controller.settings.formFor(_folder),
          WebworkCollaborationForm.kdbx,
          reason: 'applied before it is written: the preference is live and '
              'the warning is about the restart, not about the edit');
    });

    testWidgets(
        'WONEPRPC62-13: a write that landed reports nothing [0921]',
        (tester) async {
      final folder = _Folder();
      final controller = _controller(folder, persist: _Persisted());
      await controller.retain(_locator);
      await tester.pumpWidget(_host(_appState(controller)));
      await tester.pumpAndSettle();

      await _choose(tester, _folder, WebworkCollaborationForm.kdbx);

      expect(find.byKey(const Key('webwork-settings-collaboration-unsaved')),
          findsNothing);
    });

    testWidgets(
        'WONEPRPC62-14: with no settings binding at all the same warning '
        'shows, because the consequence is the same [0921]', (tester) async {
      final folder = _Folder();
      final controller = _controller(folder);
      await controller.retain(_locator);
      await tester.pumpWidget(_host(_appState(controller)));
      await tester.pumpAndSettle();

      await _choose(tester, _folder, WebworkCollaborationForm.kdbx);

      expect(find.byKey(const Key('webwork-settings-collaboration-unsaved')),
          findsOneWidget,
          reason: '"nowhere to write" and "the write was refused" differ in '
              'cause and not at all in consequence');
    });
  });
}
