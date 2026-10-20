/// woneqr41 items 4 and 6 — D4 §5 / W15: Settings in two D3 §1.1 scopes.
///
/// "This device" edits `device.webwork.yaml` (appearance, cache, what this
/// device kept per location, the layout reset, the log); "My settings
/// (synced)" edits the settings container (identity, preferences, Locations,
/// Tokens, Keys and the rest). Every heading says which scope it is in, a
/// device value shadowing a user value carries the override badge on both
/// sides, and no token or key value is ever on screen. D11 §2.3: the Keys
/// section sets the collaboration default key apart from the document one.
library;

import 'package:tom_reusable_ui/tom_reusable_ui.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_testkit/memory_remote.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const _team = 'github:acme/team-notes';
const _home = '/Users/me/Documents/webwork';
const _secret = 'ghp_very_secret_value';

/// A host keeping two locations, forgetting through the real D3 §6 flow.
class _Host implements WebworkShellActions, WebworkLocationBrowser {
  _Host(this.registry, this.keyStore);

  final TomInMemoryLocationRegistry registry;
  final TomKeyStore keyStore;
  final List<String> forgotten = [];

  @override
  List<TomStorageLocation> get registeredLocations => registry.locations;

  @override
  Future<void> openFrom(BuildContext context, String locator) async {}

  @override
  Future<bool> forgetLocation(BuildContext context, String locator) async {
    final done = await runWebworkForgetLocation(
      context,
      forgetting: TomLocationForgetting(
        locations: registry,
        keyStore: keyStore,
      ),
      location: locator,
    );
    if (done) forgotten.add(locator);
    return done;
  }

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

/// A keeper over a session source, recording what it was asked.
class _Keeper implements TomTokenKeeper {
  final source = TomInMemoryTokenSource([
    const TomToken(host: 'github.com', secret: _secret, account: 'me'),
  ]);
  final List<String> revoked = [];

  @override
  bool get keepsBeyondSession => true;

  @override
  Future<List<TomTokenListing>> listTokens() async => source.listings;

  @override
  Future<bool> storeToken(TomToken token) async {
    source.put(token);
    return true;
  }

  @override
  Future<bool> revokeToken(String host) async {
    source.remove(host);
    revoked.add(host);
    return true;
  }
}

class _Rig {
  _Rig({
    bool deviceFile = true,
    bool encrypted = true,
    bool withTokens = true,
    bool withLocations = true,
  }) {
    keys = WebworkKeyController(provider: provider, store: keyStore);
    final registry = TomInMemoryLocationRegistry();
    unawaited(registry.register(
        const TomStorageLocation(displayName: 'Team', locator: _team)));
    unawaited(registry.register(
        const TomStorageLocation(displayName: 'Home', locator: _home)));
    host = _Host(registry, keyStore);
    state = WebworkAppState(
      workspace: WebworkWorkspaceController(),
      lifecycle: WebworkLifecycleController(
        keys: keys,
        backends: const [TomLocalFileSystemStorage()],
        codecs: [
          const WebworkBundleDocumentCodec(),
          if (encrypted) WebworkKdbxDocumentCodec(keys: provider),
        ],
      ),
      keys: keys,
      actions: withLocations ? host : null,
      tokens: withTokens ? keeper : null,
      device: deviceFile
          ? WebworkDeviceSettingsController(
              location: '/data/device.webwork.yaml',
              persistThemeOverride: (mode) async {
                themeWrites.add(mode);
                return true;
              },
            )
          : null,
    );
  }

  final provider = TomKdbxKeyProvider();
  final keyStore = TomInMemoryKeyStore();
  late final WebworkKeyController keys;
  late final _Host host;
  final keeper = _Keeper();
  final themeWrites = <WebworkThemeMode?>[];
  late final WebworkAppState state;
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

Future<void> _tab(WidgetTester tester, String which) async {
  await tester.tap(find.byKey(Key('webwork-settings-tab-$which')));
  await tester.pumpAndSettle();
}

Future<void> _tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Finder _scopeTagIn(Key section, WebworkSettingsScope scope) => find.descendant(
      of: find.byKey(section),
      matching: find.byKey(Key('webwork-settings-scope-${scope.name}')),
    );

void main() {
  testWidgets(
      'WONEQR41-B6: two tabs, My settings first; every heading states its '
      'scope, and This device names the file it edits [1003]', (tester) async {
    await _pump(tester, _Rig());

    expect(find.byKey(const Key('webwork-settings-tab-device')), findsOneWidget);
    expect(find.byKey(const Key('webwork-settings-tab-user')), findsOneWidget);
    expect(find.byKey(const Key('webwork-settings-user')), findsOneWidget);
    for (final section in const [
      Key('webwork-settings-preferences'),
      Key('webwork-settings-locations'),
      Key('webwork-settings-tokens'),
      Key('webwork-settings-keys'),
    ]) {
      expect(_scopeTagIn(section, WebworkSettingsScope.synced), findsOneWidget,
          reason: '$section');
      expect(_scopeTagIn(section, WebworkSettingsScope.device), findsNothing);
    }

    await _tab(tester, 'device');
    expect(find.byKey(const Key('webwork-settings-device')), findsOneWidget);
    expect(find.text('/data/device.webwork.yaml'), findsOneWidget);
    expect(find.byKey(const Key('webwork-settings-device-none')), findsNothing);
    for (final section in const [
      Key('webwork-settings-appearance'),
      Key('webwork-settings-device-locations'),
      Key('webwork-settings-layout'),
    ]) {
      expect(_scopeTagIn(section, WebworkSettingsScope.device), findsOneWidget,
          reason: '$section');
      expect(_scopeTagIn(section, WebworkSettingsScope.synced), findsNothing);
    }
  });

  testWidgets(
      'WONEQR41-B7: a build with no device file says nothing on This device '
      'is kept, and offers no device theme to keep [1003]', (tester) async {
    await _pump(tester, _Rig(deviceFile: false));
    await _tab(tester, 'device');

    expect(find.byKey(const Key('webwork-settings-device-none')), findsOneWidget);
    expect(find.byKey(const Key('webwork-settings-appearance')), findsNothing);
    // The live layout can still be reset; the section says nothing is kept.
    await _tapVisible(
        tester, find.byKey(const Key('webwork-settings-layout-reset')));
    expect(
      tester.widget<Text>(
          find.byKey(const Key('webwork-settings-layout-outcome'))).data,
      contains('keeps no layout'),
    );
  });

  testWidgets(
      'WONEQR41-B8: a device theme overrides the synced one — badged on both '
      'fields, written to the device scope, and cleared back [1003]',
      (tester) async {
    final rig = await _pump(tester, _Rig());
    expect(find.byKey(const Key('webwork-settings-theme-overridden')),
        findsNothing);

    await _tab(tester, 'device');
    await _tapVisible(
        tester, find.byKey(const Key('webwork-settings-device-theme')));
    await tester.tap(find.text('Dark').last);
    await tester.pumpAndSettle();

    expect(rig.themeWrites, [WebworkThemeMode.dark]);
    expect(rig.state.device.themeOverride, WebworkThemeMode.dark);
    expect(rig.state.device.effectiveTheme(WebworkThemeMode.light),
        WebworkThemeMode.dark);
    expect(find.byKey(const Key('webwork-settings-appearance-override')),
        findsOneWidget);
    // The synced preference is untouched: a separate key, not a shared one.
    expect(rig.state.preferences.preferences.themeMode, WebworkThemeMode.system);

    await _tab(tester, 'user');
    expect(find.byKey(const Key('webwork-settings-theme-overridden')),
        findsOneWidget);

    await _tab(tester, 'device');
    await _tapVisible(
        tester, find.byKey(const Key('webwork-settings-device-theme')));
    await tester.tap(find.textContaining('My synced theme').last);
    await tester.pumpAndSettle();
    expect(rig.themeWrites, [WebworkThemeMode.dark, null]);
    expect(find.byKey(const Key('webwork-settings-appearance-override')),
        findsNothing);
  });

  testWidgets(
      'WONEQR41-B9: the layout reset clears the four layout keys from the '
      'device file and resets the live layout [1003]', (tester) async {
    final rig = _Rig();
    final workspace = rig.state.workspace;
    final document = WebworkDocument.of(
      rootId: 'r',
      sections: [
        WebworkSection(id: 'r', headline: 'R', type: WebworkSectionType.container),
        WebworkSection(id: 's', headline: 'S', type: WebworkSectionType.container),
      ],
    );
    workspace.openDocument(
        WebworkOpenDocument(locator: 'mem:/a.webwork', document: document));
    workspace.openSection(locator: 'mem:/a.webwork', sectionId: 'r');
    workspace.openSection(
        locator: 'mem:/a.webwork', sectionId: 's', split: true);
    workspace
      ..setSidePanelWidth(400)
      ..setOverlayCorner(WebworkOverlayCorner.topLeft)
      ..setOverlayArrangement(WebworkOverlayArrangement.row);
    expect(workspace.panes, hasLength(2));

    // The real device file, holding all four keys and one that is not layout.
    final device = TomDeviceSettings(
      locator: 'mem:/device.webwork.yaml',
      storage: MemoryStorage(MemoryRemote()),
    );
    await device.load();
    device
      ..sidePanelWidth = 400
      ..workspaceLayout = workspace.layout.encode()
      ..overlayClusterCorner = 'topLeft'
      ..overlayClusterArrangement = 'row'
      ..cacheQuotaBytes = 1 << 20;
    await device.save();
    var writes = 0;
    rig.state.layoutPersistence
      ..write = (layout) async {
        writes++;
        return true;
      }
      ..clear = () async {
        device.clearLayout();
        await device.save();
        return true;
      }
      ..arm();

    await _pump(tester, rig);
    await _tab(tester, 'device');
    await _tapVisible(
        tester, find.byKey(const Key('webwork-settings-layout-reset')));

    expect(workspace.panes, hasLength(1));
    expect(workspace.panes.single.sectionTabs.map((t) => t.sectionId), ['r', 's']);
    expect(workspace.documents.keys, ['mem:/a.webwork'],
        reason: 'nothing is closed');
    expect(workspace.sidePanelWidth,
        WebworkWorkspaceController.defaultSidePanelWidth);
    expect(workspace.overlayCorner, WebworkOverlayCorner.bottomRight);
    expect(workspace.overlayArrangement, WebworkOverlayArrangement.column);

    final reread = TomDeviceSettings(
      locator: device.locator,
      storage: device.storage,
    );
    await reread.load();
    for (final key in WebworkDeviceKeys.layoutKeys) {
      expect(reread[key], isNull, reason: key);
    }
    expect(reread.cacheQuotaBytes, 1 << 20);
    expect(
      tester.widget<Text>(
          find.byKey(const Key('webwork-settings-layout-outcome'))).data,
      contains('next start'),
    );
    // The reset arrangement counts as written: nothing is written back.
    await tester.pump(const Duration(seconds: 2));
    expect(writes, 0);
    rig.state.layoutPersistence.dispose();
  });

  testWidgets(
      'WONEQR41-B10: Locations lists the group and forgets through the host\'s '
      'D3 §6 flow, from either tab [1003]', (tester) async {
    final rig = await _pump(tester, _Rig());
    expect(find.byKey(const Key('webwork-settings-location-$_team')),
        findsOneWidget);

    // Keep: the confirmation's default action changes nothing.
    await _tapVisible(tester,
        find.byKey(const Key('webwork-settings-location-forget-$_team')));
    expect(find.byKey(const Key('webwork-forget-location-dialog')),
        findsOneWidget);
    await tester.tap(find.byKey(const Key('webwork-forget-location-cancel')));
    await tester.pumpAndSettle();
    expect(rig.host.forgotten, isEmpty);

    await _tapVisible(tester,
        find.byKey(const Key('webwork-settings-location-forget-$_team')));
    await tester.tap(find.byKey(const Key('webwork-forget-location-confirm')));
    await tester.pumpAndSettle();
    expect(rig.host.forgotten, [_team]);
    expect(find.byKey(const Key('webwork-settings-location-$_team')),
        findsNothing);

    await _tab(tester, 'device');
    expect(find.byKey(const Key('webwork-settings-device-location-$_team')),
        findsNothing, reason: 'one list behind both tabs');
    await _tapVisible(
        tester,
        find.byKey(
            const Key('webwork-settings-device-location-forget-$_home')));
    await tester.tap(find.byKey(const Key('webwork-forget-location-confirm')));
    await tester.pumpAndSettle();
    expect(rig.host.forgotten, [_team, _home]);
    expect(find.byKey(const Key('webwork-settings-device-locations-empty')),
        findsOneWidget);
  });

  testWidgets(
      'WONEQR41-B11: Tokens are listed masked, replaced and added through an '
      'empty field, and revoked after a question — no value is ever shown '
      '[1003]', (tester) async {
    final rig = await _pump(tester, _Rig());
    expect(find.byKey(const Key('webwork-settings-token-github.com')),
        findsOneWidget);
    expect(find.textContaining(_secret), findsNothing);
    expect(find.textContaining(webworkMaskedSecret), findsWidgets);

    // Replace: the field starts empty.
    await _tapVisible(tester,
        find.byKey(const Key('webwork-settings-token-replace-github.com')));
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('tom-token-secret')))
          .controller!
          .text,
      isEmpty,
    );
    await tester.enterText(
        find.byKey(const Key('tom-token-secret')), 'ghp_new');
    await tester.tap(find.byKey(const Key('tom-token-confirm')));
    await tester.pumpAndSettle();
    expect((await rig.keeper.source.tokenFor('github.com'))!.secret, 'ghp_new');
    expect(find.textContaining('ghp_new'), findsNothing);

    // Add: the host is asked for too.
    await _tapVisible(
        tester, find.byKey(const Key('webwork-settings-token-add')));
    await tester.enterText(
        find.byKey(const Key('tom-token-host')), 'gitlab.com');
    await tester.enterText(
        find.byKey(const Key('tom-token-secret')), 'glp_x');
    await tester.tap(find.byKey(const Key('tom-token-confirm')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('webwork-settings-token-gitlab.com')),
        findsOneWidget);

    // Revoke: Cancel keeps it, Revoke removes it.
    await _tapVisible(tester,
        find.byKey(const Key('webwork-settings-token-revoke-github.com')));
    await tester.tap(find.byKey(const Key('webwork-settings-confirm-cancel')));
    await tester.pumpAndSettle();
    expect(rig.keeper.revoked, isEmpty);
    await _tapVisible(tester,
        find.byKey(const Key('webwork-settings-token-revoke-github.com')));
    await tester.tap(find.byKey(const Key('webwork-settings-confirm')));
    await tester.pumpAndSettle();
    expect(rig.keeper.revoked, ['github.com']);
    expect(find.byKey(const Key('webwork-settings-token-github.com')),
        findsNothing);
  });

  testWidgets(
      'WONEQR41-B12: Keys sets the document default and — separately, D11 '
      '§2.3 — the collaboration default, lists per-file keys and removes them, '
      'and never shows a value [1003]', (tester) async {
    final rig = _Rig();
    await rig.keyStore.saveOverride(
        '$_home/plan.webwork.kdbx', const TomKeyMaterial(passphrase: 'p'));
    await _pump(tester, rig);
    expect(find.byKey(const Key('webwork-settings-key-documents')),
        findsOneWidget);
    expect(find.byKey(const Key('webwork-settings-key-remove-documents')),
        findsNothing, reason: 'nothing to remove before one is set');

    // A mistyped repeat is refused where it was typed.
    await _tapVisible(
        tester, find.byKey(const Key('webwork-settings-key-set-documents')));
    await tester.enterText(
        find.byKey(const Key('webwork-settings-key-passphrase')), 'doc-key');
    await tester.enterText(
        find.byKey(const Key('webwork-settings-key-repeat')), 'doc-kye');
    await tester.tap(find.byKey(const Key('webwork-settings-key-confirm')));
    await tester.pumpAndSettle();
    expect(find.text('The two passphrases differ.'), findsOneWidget);
    await tester.enterText(
        find.byKey(const Key('webwork-settings-key-repeat')), 'doc-key');
    await tester.tap(find.byKey(const Key('webwork-settings-key-confirm')));
    await tester.pumpAndSettle();

    await _tapVisible(tester,
        find.byKey(const Key('webwork-settings-key-set-collaboration')));
    await tester.enterText(
        find.byKey(const Key('webwork-settings-key-passphrase')), 'collab-key');
    await tester.enterText(
        find.byKey(const Key('webwork-settings-key-repeat')), 'collab-key');
    await tester.tap(find.byKey(const Key('webwork-settings-key-confirm')));
    await tester.pumpAndSettle();

    expect((await rig.keyStore.loadDefaultKey())!.passphrase, 'doc-key');
    expect((await rig.keyStore.loadCollaborationDefaultKey())!.passphrase,
        'collab-key');
    expect(rig.keys.provider.hasDefault, isTrue);
    expect(rig.keys.collaborationProvider.hasDefault, isTrue);
    expect(find.textContaining('doc-key'), findsNothing);
    expect(find.textContaining('collab-key'), findsNothing);
    for (final which in const ['documents', 'collaboration']) {
      expect(
        find.descendant(
          of: find.byKey(Key('webwork-settings-key-set-$which')),
          matching: find.text('Change'),
        ),
        findsOneWidget,
      );
    }

    // The collaboration default goes on its own; the document one stays.
    await _tapVisible(tester,
        find.byKey(const Key('webwork-settings-key-remove-collaboration')));
    await tester.tap(find.byKey(const Key('webwork-settings-confirm')));
    await tester.pumpAndSettle();
    expect(await rig.keyStore.loadCollaborationDefaultKey(), isNull);
    expect((await rig.keyStore.loadDefaultKey())!.passphrase, 'doc-key');
    expect(rig.keys.collaborationProvider.hasDefault, isTrue,
        reason: 'sidecars follow the document default again');

    // A per-file key is listed by file and removed in memory and on disk.
    const override = '$_home/plan.webwork.kdbx';
    expect(find.byKey(const Key('webwork-settings-key-override-$override')),
        findsOneWidget);
    await _tapVisible(tester,
        find.byKey(const Key('webwork-settings-key-override-remove-$override')));
    await tester.tap(find.byKey(const Key('webwork-settings-confirm')));
    await tester.pumpAndSettle();
    expect(await rig.keyStore.loadOverrides(), isEmpty);
    expect(find.byKey(const Key('webwork-settings-key-overrides-empty')),
        findsOneWidget);

    // And the document default can be removed too.
    await _tapVisible(tester,
        find.byKey(const Key('webwork-settings-key-remove-documents')));
    await tester.tap(find.byKey(const Key('webwork-settings-confirm')));
    await tester.pumpAndSettle();
    expect(await rig.keyStore.loadDefaultKey(), isNull);
    expect(rig.keys.provider.hasDefault, isFalse);
    expect(rig.keys.collaborationProvider.hasDefault, isFalse);
  });

  testWidgets(
      'WONEQR41-B13: a section with nothing to configure on this build is '
      'absent — Keys without an encrypted codec, Tokens without a keeper, '
      'Locations without a location browser [1003]', (tester) async {
    await _pump(
      tester,
      _Rig(encrypted: false, withTokens: false, withLocations: false),
    );
    expect(find.byKey(const Key('webwork-settings-keys')), findsNothing);
    expect(find.byKey(const Key('webwork-settings-tokens')), findsNothing);
    expect(find.byKey(const Key('webwork-settings-locations')), findsNothing);
    expect(find.byKey(const Key('webwork-settings-preferences')),
        findsOneWidget);
  });

  testWidgets(
      'WONEQR41-B14: a refused layout write is tried again on the next flush '
      'rather than taken as written [1003]', (tester) async {
    final workspace = WebworkWorkspaceController();
    final persistence = WebworkLayoutPersistence(workspace);
    final landed = [false, true];
    final widths = <double?>[];
    persistence
      ..write = (layout) async {
        widths.add(layout.sidePanelWidth);
        return landed.removeAt(0);
      }
      ..arm();

    workspace.setSidePanelWidth(300);
    expect(await persistence.flush(), isFalse);
    // Nothing changed since — but the refused write was not "written".
    expect(await persistence.flush(), isTrue);
    expect(widths, [300, 300]);
    persistence.dispose();
  });
}
