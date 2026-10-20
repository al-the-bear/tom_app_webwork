/// woneprpc14 — the D11 §4.2 conversion as a surface.
///
/// §4.2 says the container form is changed only by an explicit folder action.
/// "Explicit" is a claim about the *user's* act, not about the API's, so it has
/// to be true of what is on screen: the action has to be findable, it has to
/// say what it will destroy before it destroys it, and it has to be absent
/// where it cannot apply.
///
/// That last one carries most of these tests. There are three reasons the
/// control might not be usable and they are not interchangeable: the build has
/// no converter (absent), the backend keeps no collaboration file (absent), and
/// the folder holds both files (present, refusing, with the reason). Rendering
/// the first two as a disabled button would invite a user to hunt for the
/// setting that enables them; rendering the third as absent would hide the one
/// state they can actually fix.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const _folder = '/docs';
const _scope = WebworkAnnotationScope(_folder);
const _locator = '$_folder/handbook.webwork.kdbx';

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

class _Folder {
  _Folder({this.bothPresent = false});

  /// Mutated by [convert], so the rebuilt store reports the new form — which is
  /// what the panel reads back.
  WebworkCollaborationForm form = WebworkCollaborationForm.yaml;
  bool bothPresent;

  /// Raised by the first conversion only, so a test can drive the W11 prompt
  /// and then see the retry succeed.
  bool demandKeyOnce = false;

  final List<WebworkCollaborationForm> requested = [];

  WebworkAnnotationStoreResult store(
    WebworkAnnotationScope scope,
    WebworkAnnotationBackend backend,
    WebworkCollaborationForm? configured,
  ) {
    if (backend == WebworkAnnotationBackend.githubIssues) {
      return WebworkAnnotationStoreResult(_Store(scope));
    }
    return WebworkAnnotationStoreResult(
      _Store(scope),
      container: WebworkCollaborationChoice(
        form: form,
        discovery: WebworkCollaborationDiscovery(
          scope: scope,
          present:
              bothPresent ? WebworkCollaborationForm.values.toSet() : {form},
        ),
      ),
    );
  }

  Future<WebworkCollaborationForm> convert(
    WebworkAnnotationScope scope,
    WebworkCollaborationForm target,
  ) async {
    requested.add(target);
    if (demandKeyOnce) {
      demandKeyOnce = false;
      throw TomKeyRequiredException(
        target.locatorIn(scope.folder),
        'no collaboration key is configured',
      );
    }
    form = target;
    return target;
  }
}

WebworkAnnotationController _controller(
  _Folder folder, {
  bool withConverter = true,
}) =>
    WebworkAnnotationController(
      settings: WebworkCollaborationSettings(),
      createStore: folder.store,
      convertContainer: withConverter ? folder.convert : null,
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

Widget _host(
  WebworkAppState app,
  WebworkAnnotationController controller, {
  WebworkAnnotationScope scope = _scope,
}) =>
    MaterialApp(
      home: WebworkAppScope(
        state: app,
        child: Scaffold(
          body: WebworkBackendMigrationPanel(
            controller: controller,
            scope: scope,
            heldSections: () => const {},
          ),
        ),
      ),
    );

/// Pumps until [ready] holds, or gives up.
///
/// `pumpAndSettle` drives *widget* work and returns; a conversion is a chain of
/// non-widget awaits — a store flush, the factory's re-open, the converter
/// itself — and each one needs the test body to yield again. So one
/// `pumpAndSettle` returns with the conversion suspended partway through and
/// the panel showing the momentary "no store" state, which is a true frame and
/// not the one being asserted about.
///
/// Bounded, so a conversion that genuinely never completes fails the assertion
/// that follows rather than hanging the suite.
Future<void> _pumpUntil(WidgetTester tester, bool Function() ready) async {
  for (var attempt = 0; attempt < 20 && !ready(); attempt++) {
    await tester.pumpAndSettle();
  }
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('WONEPRPC14-20: the action names the current form and what '
      'converting removes', (tester) async {
    final folder = _Folder();
    final controller = _controller(folder);
    await controller.retain(_locator);
    await tester.pumpWidget(_host(_appState(controller), controller));

    expect(find.text('Container format'), findsOneWidget);
    expect(
      find.textContaining(WebworkCollaborationFiles.yaml),
      findsWidgets,
      reason: 'the user has to recognise the file on disk',
    );
    // The one part a second run cannot undo has to be on screen before the
    // button, not only in the confirmation.
    expect(find.textContaining('removes'), findsOneWidget);
    expect(find.byKey(const Key('webwork-convert-run')), findsOneWidget);
    controller.dispose();
  });

  testWidgets('WONEPRPC14-21: confirming runs it and reports what happened',
      (tester) async {
    final folder = _Folder();
    final controller = _controller(folder);
    await controller.retain(_locator);
    await tester.pumpWidget(_host(_appState(controller), controller));

    await tester.tap(find.byKey(const Key('webwork-convert-run')));
    await tester.pumpAndSettle();
    // The confirmation is where the removal is stated, because unlike a §5
    // migration there is nothing to inspect afterwards.
    expect(
      find.textContaining(WebworkCollaborationFiles.yaml),
      findsWidgets,
    );
    await tester.tap(find.byKey(const Key('webwork-convert-confirm')));
    await _pumpUntil(tester, () => folder.requested.isNotEmpty);

    expect(folder.requested, [WebworkCollaborationForm.kdbx]);
    expect(find.byKey(const Key('webwork-convert-done')), findsOneWidget);
    expect(
      controller.collaborationFormOf(_scope),
      WebworkCollaborationForm.kdbx,
    );
    controller.dispose();
  });

  testWidgets('WONEPRPC14-22: cancelling the confirmation runs nothing',
      (tester) async {
    final folder = _Folder();
    final controller = _controller(folder);
    await controller.retain(_locator);
    await tester.pumpWidget(_host(_appState(controller), controller));

    await tester.tap(find.byKey(const Key('webwork-convert-run')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('webwork-convert-cancel')));
    await tester.pumpAndSettle();

    expect(folder.requested, isEmpty);
    expect(find.byKey(const Key('webwork-convert-done')), findsNothing);
    controller.dispose();
  });

  testWidgets('WONEPRPC14-23: a missing key is asked for, and the conversion '
      'retries with it', (tester) async {
    final folder = _Folder()..demandKeyOnce = true;
    final controller = _controller(folder);
    await controller.retain(_locator);
    await tester.pumpWidget(_host(_appState(controller), controller));

    await tester.tap(find.byKey(const Key('webwork-convert-run')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('webwork-convert-confirm')));
    await _pumpUntil(
      tester,
      () => find.byKey(const Key('webwork-key-passphrase')).evaluate().isNotEmpty,
    );

    // A folder that has never held an encrypted sidecar has no collaboration
    // key configured, so the *first* attempt at the encrypted form always
    // lands here. Sending the user off to the settings panel instead would
    // make the ordinary case the broken one.
    expect(find.byKey(const Key('webwork-key-passphrase')), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('webwork-key-passphrase')),
      'open sesame',
    );
    await tester.tap(find.byKey(const Key('webwork-key-confirm')));
    await _pumpUntil(tester, () => folder.requested.length > 1);

    expect(folder.requested,
        [WebworkCollaborationForm.kdbx, WebworkCollaborationForm.kdbx]);
    expect(find.byKey(const Key('webwork-convert-done')), findsOneWidget);
    controller.dispose();
  });

  testWidgets('WONEPRPC14-24: a folder holding BOTH files refuses, and says '
      'which one to remove', (tester) async {
    final folder = _Folder(bothPresent: true);
    final controller = _controller(folder);
    await controller.retain(_locator);
    await tester.pumpWidget(_host(_appState(controller), controller));

    expect(find.byKey(const Key('webwork-convert-blocked')), findsOneWidget);
    expect(find.byKey(const Key('webwork-convert-run')), findsNothing,
        reason: 'present and refusing — not offered and then failing');
    controller.dispose();
  });

  testWidgets('WONEPRPC14-25: a build with no converter does not offer it at '
      'all', (tester) async {
    final folder = _Folder();
    final controller = _controller(folder, withConverter: false);
    await controller.retain(_locator);
    await tester.pumpWidget(_host(_appState(controller), controller));

    expect(find.text('Container format'), findsNothing);
    expect(find.byKey(const Key('webwork-convert-run')), findsNothing);
    // The §5 half is untouched — the two axes fail independently.
    expect(find.text('Annotations'), findsOneWidget);
    controller.dispose();
  });

  testWidgets('WONEPRPC14-26: a backend with no collaboration file does not '
      'offer it either', (tester) async {
    final folder = _Folder();
    final controller = _controller(folder);
    const document = 'github:acme/docs/handbook.webwork.kdbx';
    await controller.retain(document);
    await tester.pumpWidget(_host(
      _appState(controller),
      controller,
      scope: WebworkAnnotationScope.forDocument(document),
    ));

    expect(find.text('Container format'), findsNothing);
    expect(find.text('Annotations'), findsOneWidget,
        reason: 'the §5 switch still applies — it is a different question');
    controller.dispose();
  });
}
