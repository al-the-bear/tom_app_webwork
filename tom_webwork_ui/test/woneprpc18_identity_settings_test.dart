/// woneprpc18 — the D3 §1.2 `identity` group, where a person sets it.
///
/// The group existed, the container read and wrote it, and the annotation
/// controller stamped it on everything the §8.1 panel authored. What was
/// missing is the one thing that makes it a *setting* rather than a constant:
/// somewhere to say who you are. Without it every installation writes the
/// sentinel and every annotation in a shared folder is attributed to `unknown`.
///
/// Two properties are worth more than the plumbing. The section edits **both**
/// fields, because they are not interchangeable and the difference is invisible
/// everywhere else — the id travels into every envelope and a rename must not
/// touch it. And a refused write is *reported*, because D3 §1.3 permits no
/// plaintext settings copy, so on a build with no key the identity is live and
/// will not survive a restart — which the user is entitled to know now rather
/// than discover next launch.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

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

/// The app state, with the identities each test needs and a record of what the
/// host was asked to persist.
({WebworkAppState app, List<TomIdentity> written}) _state({
  TomIdentity identity = TomIdentity.unknown,
  bool persistSucceeds = true,
  bool withAnnotations = true,
}) {
  final written = <TomIdentity>[];
  final keys = WebworkKeyController(
    provider: WebworkKeyProvider(),
    store: TomInMemoryKeyStore(),
  );
  final app = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: const [TomLocalFileSystemStorage()],
    ),
    keys: keys,
    annotations: !withAnnotations
        ? null
        : WebworkAnnotationController(
            settings: WebworkCollaborationSettings(),
            identity: identity,
            createStore: (scope, backend, form) =>
                WebworkAnnotationStoreResult(_Store(scope)),
            persistIdentity: (next) async {
              written.add(next);
              return persistSucceeds;
            },
          ),
  );
  return (app: app, written: written);
}

Widget _host(WebworkAppState app) => MaterialApp(
      home: WebworkAppScope(
        state: app,
        child: const Scaffold(
          body: SafeArea(child: WebworkSettingsPanel()),
        ),
      ),
    );

Future<void> _fill(WidgetTester tester, String id, String name) async {
  await tester.enterText(
      find.byKey(const Key('webwork-settings-identity-id')), id);
  await tester.enterText(
      find.byKey(const Key('webwork-settings-identity-name')), name);
  await tester.tap(find.byKey(const Key('webwork-settings-identity-apply')));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('WONEPRPC18-10: the group is in the panel, showing what is set',
      (tester) async {
    final built = _state(
      identity: const TomIdentity(displayName: 'Alexis K', authorId: 'alexis'),
    );
    addTearDown(built.app.dispose);
    await tester.pumpWidget(_host(built.app));

    expect(find.byKey(const Key('webwork-settings-identity')), findsOneWidget);
    expect(
      tester
          .widget<TextField>(
              find.byKey(const Key('webwork-settings-identity-id')))
          .controller!
          .text,
      'alexis',
    );
    expect(
      tester
          .widget<TextField>(
              find.byKey(const Key('webwork-settings-identity-name')))
          .controller!
          .text,
      'Alexis K',
    );
  });

  testWidgets('WONEPRPC18-11: an unset identity shows an EMPTY id, not the '
      'sentinel', (tester) async {
    final built = _state();
    addTearDown(built.app.dispose);
    await tester.pumpWidget(_host(built.app));

    // `unknown` is a value the *model* needs, not one to put in front of a
    // person as though they had chosen it — a field pre-filled with "unknown"
    // is one a user edits around rather than fills in.
    expect(
      tester
          .widget<TextField>(
              find.byKey(const Key('webwork-settings-identity-id')))
          .controller!
          .text,
      isEmpty,
    );
  });

  testWidgets('WONEPRPC18-12: applying both fields adopts and persists them',
      (tester) async {
    final built = _state();
    addTearDown(built.app.dispose);
    await tester.pumpWidget(_host(built.app));

    await _fill(tester, 'alexis', 'Alexis K');

    expect(built.written.single.authorId, 'alexis');
    expect(built.written.single.displayName, 'Alexis K');
    // Adopted, so the *next* annotation is attributed without a restart.
    expect(built.app.annotations!.author, 'alexis');
    // The panel is a list and three of its sections are off stage on this
    // surface, where a finder cannot see them. The section this is about is
    // on stage, so its missing notice is missing and not merely unseen.
    expect(find.byKey(const Key('webwork-settings-identity-id')),
        findsOneWidget);
    expect(find.byKey(const Key('webwork-settings-identity-unsaved')),
        findsNothing);
  });

  testWidgets('WONEPRPC18-13: an empty id falls back to the sentinel rather '
      'than storing a blank', (tester) async {
    final built = _state();
    addTearDown(built.app.dispose);
    await tester.pumpWidget(_host(built.app));

    await _fill(tester, '   ', 'Nameless');

    // D11 §1.2 makes `author` REQUIRED, and the group's own default is a
    // sentinel. An empty string beside it would give a §7.2 merge two
    // spellings of one fact to disagree about.
    expect(built.written.single.authorId, TomIdentity.unknownAuthorId);
    expect(built.app.annotations!.author, TomIdentity.unknownAuthorId);
  });

  testWidgets('WONEPRPC18-14: a refused write is applied and SAID, not '
      'swallowed', (tester) async {
    final built = _state(persistSucceeds: false);
    addTearDown(built.app.dispose);
    await tester.pumpWidget(_host(built.app));

    await _fill(tester, 'alexis', 'Alexis K');

    // The value is in effect — declining to attribute the next annotation to
    // somebody who has just said who they are would be the worse answer — and
    // the warning says it will not survive a restart.
    expect(built.app.annotations!.author, 'alexis');
    expect(find.byKey(const Key('webwork-settings-identity-unsaved')),
        findsOneWidget);
  });

  testWidgets('WONEPRPD22-1: the field says where the name is shown, and '
      'that annotations show the id', (tester) async {
    final built = _state();
    addTearDown(built.app.dispose);
    await tester.pumpWidget(_host(built.app));

    final field = tester.widget<TextField>(
        find.byKey(const Key('webwork-settings-identity-name')));
    expect(field.decoration!.helperText, webworkDisplayNameHelp);
    expect(webworkDisplayNameHelp, contains('shown only here'));
    expect(webworkDisplayNameHelp, contains("author's id"));
    // The sentence is no use cut off: it is given the lines it needs.
    expect(field.decoration!.helperMaxLines, greaterThanOrEqualTo(3));
  });

  testWidgets('WONEPRPD22-2: setting a display name changes nobody\'s '
      'author, the user\'s own included', (tester) async {
    final built = _state();
    addTearDown(built.app.dispose);
    await tester.pumpWidget(_host(built.app));

    await _fill(tester, 'alexis', 'Alexis K');

    expect(built.app.annotations!.identity.displayName, 'Alexis K');
    expect(built.app.annotations!.author, 'alexis',
        reason: 'what is stamped, and therefore what is shown, is the id');
  });

  testWidgets('WONEPRPC18-15: no annotation controller, no identity section',
      (tester) async {
    final built = _state(withAnnotations: false);
    addTearDown(built.app.dispose);
    await tester.pumpWidget(_host(built.app));

    // Absent rather than disabled: with nothing to attribute and nowhere to
    // keep the answer, a control would be asking a question that has no
    // consumer.
    expect(find.byKey(const Key('webwork-settings-identity')), findsNothing);
    expect(find.byKey(const Key('webwork-settings-panel')), findsOneWidget);
  });
}
