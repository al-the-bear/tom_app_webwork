/// woneqrb10 — D4 §5 / W15: the Locations group is edited from Settings —
/// Add through the host's place picker, Rename per row — and a default or
/// per-file key may be a key file.
///
/// Add and Rename write through `WebworkLocationBrowser.registerLocation`,
/// so the Explorer's LOCATIONS and the picker show the result at once; Add
/// is offered only where the host is a `WebworkLocationPicker`. The Keys
/// editors are `TomKeyFields`: a passphrase, a key file through the
/// host's `TomKeyFilePicker`, or both; what is stored for the file is
/// its path (D3 §1.3), and the key controller resolves it like any other
/// material. Without a picker only the passphrase is offered.
library;

import 'package:tom_reusable_ui/tom_reusable_ui.dart';
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const _team = 'github:acme/team-notes';
const _home = '/Users/me/Documents/webwork';
const _override = '$_home/plan.webwork.kdbx';
const _keyFilePath = '/Volumes/stick/keys/master.keyx';

final _keyFile = TomKeyFile(
  locator: _keyFilePath,
  bytes: Uint8List.fromList([7, 7, 7, 7]),
);

/// A host keeping locations it cannot choose and no key file to offer.
class _Host implements WebworkShellActions, WebworkLocationBrowser {
  _Host(this.registry);

  final TomInMemoryLocationRegistry registry;

  @override
  List<TomStorageLocation> get registeredLocations => registry.locations;

  @override
  Future<void> openFrom(BuildContext context, String locator) async {}

  @override
  Future<bool> forgetLocation(BuildContext context, String locator) =>
      registry.forget(locator);

  @override
  Future<bool> registerLocation(TomStorageLocation location) =>
      registry.register(location);

  @override
  Future<void> newDocument(BuildContext context) async {}
  @override
  Future<void> openDocument(BuildContext context) async {}
  @override
  Future<void> saveDocumentAs(BuildContext context, {String? locator}) async {}
  @override
  Future<void> importICalendar(BuildContext context) async {}
  @override
  Future<void> exportICalendar(BuildContext context) async {}
  @override
  Future<void> printSection(BuildContext context, {String? sectionId}) async {}
  @override
  Future<void> copyWithFormatting(BuildContext context,
      {String? sectionId}) async {}
}

/// A host that can also choose a place and a key file.
class _PickingHost extends _Host
    implements WebworkLocationPicker, TomKeyFilePicker {
  _PickingHost(super.registry);

  TomStorageLocation? place;
  int placePicks = 0;
  TomKeyFile? keyFile = _keyFile;
  int keyFilePicks = 0;

  @override
  Future<TomStorageLocation?> pickLocation(BuildContext context) async {
    placePicks++;
    return place;
  }

  @override
  Future<TomKeyFile?> pickKeyFile(BuildContext context) async {
    keyFilePicks++;
    return keyFile;
  }
}

class _Rig {
  _Rig({bool picking = true}) {
    keys = WebworkKeyController(provider: provider, store: keyStore);
    registry = TomInMemoryLocationRegistry();
    unawaited(registry.register(
        const TomStorageLocation(displayName: 'Team', locator: _team)));
    host = picking ? _PickingHost(registry) : _Host(registry);
    state = WebworkAppState(
      workspace: WebworkWorkspaceController(),
      lifecycle: WebworkLifecycleController(
        keys: keys,
        backends: const [TomLocalFileSystemStorage()],
        codecs: [
          const WebworkBundleDocumentCodec(),
          WebworkKdbxDocumentCodec(keys: provider),
        ],
      ),
      keys: keys,
      actions: host,
    );
    state.addListener(() => notifications++);
  }

  final provider = TomKdbxKeyProvider();
  final keyStore = TomInMemoryKeyStore();
  late final WebworkKeyController keys;
  late final TomInMemoryLocationRegistry registry;
  late final _Host host;
  late final WebworkAppState state;
  int notifications = 0;

  _PickingHost get picking => host as _PickingHost;
}

Future<_Rig> _pump(WidgetTester tester, _Rig rig) async {
  addTearDown(rig.state.dispose);
  await tester.binding.setSurfaceSize(const Size(900, 1400));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(MaterialApp(
    home: WebworkAppScope(
      state: rig.state,
      child: const Scaffold(body: WebworkSettingsPanel()),
    ),
  ));
  await tester.pumpAndSettle();
  return rig;
}

Future<void> _tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, Key key) async {
  await tester.tap(find.byKey(key));
  await tester.pumpAndSettle();
}

String _text(WidgetTester tester, Key key) =>
    tester.widget<Text>(find.byKey(key)).data!;

String _field(WidgetTester tester, Key key) =>
    tester.widget<TextField>(find.byKey(key)).controller!.text;

void main() {
  testWidgets(
      'WONEQRB10-1: Add runs the host\'s place picker, asks for a name '
      'prefilled with the host\'s, registers through the registry and lists '
      'the row; a dismissed picker adds nothing [1005]', (tester) async {
    final rig = await _pump(tester, _Rig());
    final host = rig.picking;

    // Dismissed: no name dialog, nothing registered.
    await _tapVisible(
        tester, find.byKey(const Key('webwork-settings-location-add')));
    expect(host.placePicks, 1);
    expect(find.byKey(const Key('webwork-location-name-dialog')), findsNothing);
    expect(rig.registry.locations, hasLength(1));

    host.place = const TomStorageLocation(
        displayName: 'acme/notes', locator: 'github:acme/notes');
    await _tapVisible(
        tester, find.byKey(const Key('webwork-settings-location-add')));
    expect(find.byKey(const Key('webwork-location-name-dialog')),
        findsOneWidget);
    expect(_text(tester, const Key('webwork-location-name-locator')),
        'github:acme/notes');
    expect(_field(tester, const Key('webwork-location-name')), 'acme/notes',
        reason: 'the host\'s name is the default, the user\'s to change');

    await tester.enterText(
        find.byKey(const Key('webwork-location-name')), 'Notes');
    final before = rig.notifications;
    await _tap(tester, const Key('webwork-location-name-confirm'));

    expect(
      rig.registry.locations,
      contains(const TomStorageLocation(
          displayName: 'Notes', locator: 'github:acme/notes')),
      reason: 'THE POINT: registered through TomLocationRegistry',
    );
    expect(
        find.byKey(const Key('webwork-settings-location-github:acme/notes')),
        findsOneWidget);
    expect(find.text('Notes'), findsOneWidget);
    expect(rig.notifications, greaterThan(before),
        reason: 'the Explorer\'s LOCATIONS and the picker are told');
    // The in-session registry persists nothing, and the section says so.
    expect(find.byKey(const Key('webwork-settings-locations-unsaved')),
        findsOneWidget);
  });

  testWidgets(
      'WONEQRB10-2: a row\'s display name is edited in place and written '
      'through the registry; an empty name is refused; the device tab '
      'renames nothing [1005]', (tester) async {
    final rig = await _pump(tester, _Rig());

    await _tapVisible(tester,
        find.byKey(const Key('webwork-settings-location-rename-$_team')));
    expect(_field(tester, const Key('webwork-location-name')), 'Team');

    await tester.enterText(find.byKey(const Key('webwork-location-name')), ' ');
    await _tap(tester, const Key('webwork-location-name-confirm'));
    expect(find.text('Enter a name.'), findsOneWidget);
    expect(rig.registry.locations.single.displayName, 'Team');

    await tester.enterText(
        find.byKey(const Key('webwork-location-name')), 'Team notes');
    final before = rig.notifications;
    await _tap(tester, const Key('webwork-location-name-confirm'));

    expect(rig.registry.locations.single,
        const TomStorageLocation(displayName: 'Team notes', locator: _team),
        reason: 'THE POINT: the name is written through the registry, keyed '
            'by locator');
    expect(find.text('Team notes'), findsOneWidget);
    expect(find.text('Team'), findsNothing);
    expect(rig.notifications, greaterThan(before));

    await tester.tap(find.byKey(const Key('webwork-settings-tab-device')));
    await tester.pumpAndSettle();
    expect(
        find.byKey(const Key('webwork-settings-device-location-$_team')),
        findsOneWidget);
    expect(
        find.byKey(
            const Key('webwork-settings-device-location-rename-$_team')),
        findsNothing,
        reason: 'the device tab lists what this machine kept; the group is '
            'edited on its own tab');
    expect(find.byKey(const Key('webwork-settings-device-location-add')),
        findsNothing);
  });

  testWidgets(
      'WONEQRB10-3: without the host capability there is no Add and no '
      'Choose for a key file — rename and the passphrase remain [1005]',
      (tester) async {
    await _pump(tester, _Rig(picking: false));

    expect(find.byKey(const Key('webwork-settings-location-add')),
        findsNothing);
    expect(find.byKey(const Key('webwork-settings-location-rename-$_team')),
        findsOneWidget);

    await _tapVisible(
        tester, find.byKey(const Key('webwork-settings-key-set-documents')));
    expect(find.byKey(const Key('webwork-settings-key-dialog')),
        findsOneWidget);
    expect(find.byKey(const Key('webwork-settings-key-passphrase')),
        findsOneWidget);
    expect(find.byKey(const Key('webwork-settings-key-keyfile')),
        findsNothing);
    expect(find.byKey(const Key('webwork-settings-key-remember')),
        findsNothing, reason: 'a default is kept by definition');

    await _tap(tester, const Key('webwork-settings-key-confirm'));
    expect(find.text('Enter a passphrase.'), findsOneWidget);
  });

  testWidgets(
      'WONEQRB10-4: a key file alone is a default key — stored as its path, '
      'registered resolvable, named by file on the row; with a passphrase '
      'too the passphrase is still typed twice [1005]', (tester) async {
    final rig = await _pump(tester, _Rig());
    final host = rig.picking;

    await _tapVisible(
        tester, find.byKey(const Key('webwork-settings-key-set-documents')));
    expect(_text(tester, const Key('webwork-settings-key-keyfile-name')),
        'none');
    await _tap(tester, const Key('webwork-settings-key-keyfile'));
    expect(host.keyFilePicks, 1);
    expect(_text(tester, const Key('webwork-settings-key-keyfile-name')),
        'master.keyx');
    await _tap(tester, const Key('webwork-settings-key-confirm'));
    expect(find.byKey(const Key('webwork-settings-key-dialog')), findsNothing,
        reason: 'a key file with no passphrase is a complete key');

    final stored = (await rig.keyStore.loadDefaultKey())!;
    expect(stored.keyFileLocator, _keyFilePath,
        reason: 'THE POINT: D3 §1.3 — the file is stored as its path');
    expect(stored.passphrase, isNull);
    expect(stored.isResolvable, isTrue);
    expect(rig.keys.provider.hasDefault, isTrue,
        reason: 'resolvable through the key controller');
    expect(rig.keys.collaborationProvider.hasDefault, isTrue,
        reason: 'sidecars follow the document default');
    expect(_text(tester, const Key('webwork-settings-key-documents-shape')),
        'Key file master.keyx');
    expect(find.textContaining(_keyFilePath), findsNothing,
        reason: 'the row names the file, not where it is');

    // A fresh controller over the same store hydrates it.
    final again = WebworkKeyController(
        provider: TomKdbxKeyProvider(), store: rig.keyStore);
    await again.hydrate();
    expect(again.provider.hasDefault, isTrue);

    // Both, for the collaboration default: the passphrase is checked twice.
    await _tapVisible(tester,
        find.byKey(const Key('webwork-settings-key-set-collaboration')));
    await _tap(tester, const Key('webwork-settings-key-keyfile'));
    await tester.enterText(
        find.byKey(const Key('webwork-settings-key-passphrase')), 'xq9-hush');
    await tester.enterText(
        find.byKey(const Key('webwork-settings-key-repeat')), 'xq9-hsuh');
    await _tap(tester, const Key('webwork-settings-key-confirm'));
    expect(find.text('The two passphrases differ.'), findsOneWidget);
    await tester.enterText(
        find.byKey(const Key('webwork-settings-key-repeat')), 'xq9-hush');
    await _tap(tester, const Key('webwork-settings-key-confirm'));

    final collaboration = (await rig.keyStore.loadCollaborationDefaultKey())!;
    expect(collaboration.passphrase, 'xq9-hush');
    expect(collaboration.keyFileLocator, _keyFilePath);
    expect(
        _text(tester, const Key('webwork-settings-key-collaboration-shape')),
        '$webworkMaskedSecret · key file master.keyx');
    expect(find.textContaining('xq9'), findsNothing);
  });

  testWidgets(
      'WONEQRB10-5: the per-file override editor takes a key file too, and '
      'writes the override in memory and in the store [1005]',
      (tester) async {
    final rig = _Rig();
    await rig.keyStore.saveOverride(
        _override, const TomKeyMaterial(passphrase: 'p'));
    await rig.keys.hydrate();
    await _pump(tester, rig);
    expect(_text(tester,
            const Key('webwork-settings-key-override-$_override-shape')),
        webworkMaskedSecret);

    await _tapVisible(tester,
        find.byKey(const Key('webwork-settings-key-override-change-$_override')));
    expect(find.text('Key for plan.webwork.kdbx'), findsOneWidget);
    expect(find.byKey(const Key('webwork-settings-key-remember')),
        findsNothing, reason: 'a listed key is remembered by definition');
    await _tap(tester, const Key('webwork-settings-key-keyfile'));
    await tester.enterText(
        find.byKey(const Key('webwork-settings-key-passphrase')), 'q');
    await tester.enterText(
        find.byKey(const Key('webwork-settings-key-repeat')), 'q');
    await _tap(tester, const Key('webwork-settings-key-confirm'));

    final stored = (await rig.keyStore.loadOverrides())[_override]!;
    expect(stored.passphrase, 'q');
    expect(stored.keyFileLocator, _keyFilePath);
    expect(rig.keys.provider.hasOverrideFor(_override), isTrue);
    expect(rig.keys.collaborationProvider.hasOverrideFor(_override), isTrue);
    expect(_text(tester,
            const Key('webwork-settings-key-override-$_override-shape')),
        '$webworkMaskedSecret · key file master.keyx');
  });

  test('WONEQRB10-6: a GitHub place parses to the location a document there '
      'would register — branch dropped, named owner/repo[/folder] [1005]', () {
    expect(
      webworkGitHubPlaceLocation('github:acme/notes'),
      const TomStorageLocation(
          displayName: 'acme/notes', locator: 'github:acme/notes'),
    );
    expect(
      webworkGitHubPlaceLocation(' github:acme/notes@main/docs/2026/ '),
      const TomStorageLocation(
          displayName: 'acme/notes/docs/2026',
          locator: 'github:acme/notes/docs/2026'),
    );
    expect(
      webworkGitHubPlaceLocation('github:acme/notes/docs'),
      webworkGitHubFolderLocation('github:acme/notes/docs/plan.webwork'),
      reason: 'the same location an open registers',
    );
    for (final bad in const [
      'github:',
      'github:acme',
      'github:acme/',
      'github:/notes',
      'github:acme/notes@',
      'github:acme//docs',
      '/Users/me/notes',
    ]) {
      expect(webworkGitHubPlaceLocation(bad), isNull, reason: bad);
    }
  });
}
