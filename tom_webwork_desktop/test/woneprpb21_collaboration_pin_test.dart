/// woneprpb21 — the app end of the D11 §5 switch: the pin has to be **written**.
///
/// The migration itself lives in `tom_webwork_ui`, and it is complete without
/// this: it copies, it swaps the live store, it reports. What it cannot do is
/// decide where user settings live — D3 §1.1 makes that a deployment decision,
/// so the shell asks its host through a callback and this app answers with the
/// app-support container.
///
/// Which makes the wiring load-bearing rather than incidental. Without it every
/// migration is silently temporary: `webworkResolveAnnotationBackend` reads the
/// `collaboration` group at each open, so the next launch would put the folder
/// back on the backend it migrated *away* from — and the operator may by then
/// have retired that store, which is the one act of the whole flow that is not
/// reversible.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_desktop/tom_webwork_desktop.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

const _folder = 'github:al-the-bear/docs';

void main() {
  late Directory dir;
  late String locator;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('woneprpb21_pin');
    locator = '${dir.path}/$webworkSettingsFileName';
  });

  tearDown(() async {
    if (dir.existsSync()) await dir.delete(recursive: true);
  });

  WebworkAppSettings settingsWith(TomKdbxKeyProvider keys) => WebworkAppSettings(
        TomKdbxSettingsContainer(
          locator: locator,
          storage: const TomLocalFileSystemStorage(),
          keys: keys, namespace: webworkSettingsNamespace,
        ),
      );

  TomKdbxKeyProvider keyed() => TomKdbxKeyProvider(
        defaultKey: Credentials(ProtectedValue.fromString('open sesame')),
      );

  test('a pinned backend survives a restart', () async {
    final keys = keyed();
    final written = settingsWith(keys);
    expect(
      await written.persistCollaboration(
        WebworkCollaborationSettings()
            .withBackend(_folder, WebworkAnnotationBackend.githubIssues),
      ),
      isTrue,
    );

    // A second object over the same locator — the next launch, as far as the
    // container is concerned.
    final reopened = settingsWith(keys);
    await reopened.hydrate();
    expect(
      reopened.collaboration.backendFor(_folder),
      WebworkAnnotationBackend.githubIssues,
    );
  });

  test('the sync group is not clobbered by a collaboration write', () async {
    // Both groups share one container, and each `persist*` writes the whole
    // file. A write that rebuilt the store instead of amending it would drop
    // the other group — which nothing would notice until a cadence silently
    // reverted to the default days later.
    final keys = keyed();
    final settings = settingsWith(keys);
    await settings.persistSync(
      WebworkSyncSettings.defaults.copyWith(pollInterval: const Duration(minutes: 7)),
    );
    await settings.persistCollaboration(
      WebworkCollaborationSettings()
          .withBackend(_folder, WebworkAnnotationBackend.sidecar),
    );

    final reopened = settingsWith(keys);
    await reopened.hydrate();
    expect(reopened.sync.pollInterval, const Duration(minutes: 7));
    expect(
      reopened.collaboration.backendFor(_folder),
      WebworkAnnotationBackend.sidecar,
    );
  });

  test('WONEPRPC62-15: a pinned container form survives a restart [0921]',
      () async {
    // The other half of the group, and the half that had no writer at all
    // until woneprpc62: D11 §4.2 says discovery is overridden by "an explicit
    // preference", and nothing in the product could express one.
    final keys = keyed();
    final written = settingsWith(keys);
    expect(
      await written.persistCollaboration(WebworkCollaborationSettings()
          .withForm(_folder, WebworkCollaborationForm.kdbx)),
      isTrue,
    );

    final reopened = settingsWith(keys);
    await reopened.hydrate();
    expect(reopened.collaboration.formFor(_folder),
        WebworkCollaborationForm.kdbx);
  });

  test(
      'WONEPRPC62-16: clearing it survives too — a cleared pin must not come '
      'back [0921]', () async {
    final keys = keyed();
    final written = settingsWith(keys);
    await written.persistCollaboration(WebworkCollaborationSettings()
        .withForm(_folder, WebworkCollaborationForm.kdbx));
    await written.persistCollaboration(
        written.collaboration.withForm(_folder, null));

    final reopened = settingsWith(keys);
    await reopened.hydrate();
    expect(reopened.collaboration.formFor(_folder), isNull,
        reason: '"no preference" is stored as absence; a fragment that kept a '
            'stale key would resurrect a setting the user cleared');
  });

  test(
      'WONEPRPC62-17: the form and backend pins on one location are '
      'independent [0921]', () async {
    // Two maps, two questions. A GitHub-hosted folder pinned to the sidecar
    // backend still has to choose a sidecar form, and an editor that rebuilt
    // one map from the other would drop whichever was written first.
    final keys = keyed();
    final written = settingsWith(keys);
    await written.persistCollaboration(WebworkCollaborationSettings()
        .withBackend(_folder, WebworkAnnotationBackend.sidecar));
    await written.persistCollaboration(written.collaboration
        .withForm(_folder, WebworkCollaborationForm.yaml));

    final reopened = settingsWith(keys);
    await reopened.hydrate();
    expect(reopened.collaboration.backendFor(_folder),
        WebworkAnnotationBackend.sidecar);
    expect(reopened.collaboration.formFor(_folder),
        WebworkCollaborationForm.yaml);
  });

  test('with no key there is nowhere to write it, and it says so', () async {
    // D3 §1.3 forbids a plaintext copy of the container, so before a P8 key
    // exists the pin genuinely cannot be stored. The migration is still live —
    // refusing it would strand the folder — so the in-memory value moves and
    // the *return* is what the panel turns into "will not survive a restart".
    final settings = settingsWith(TomKdbxKeyProvider());
    final next = WebworkCollaborationSettings()
        .withBackend(_folder, WebworkAnnotationBackend.sidecar);

    expect(await settings.persistCollaboration(next), isFalse);
    expect(
      settings.collaboration.backendFor(_folder),
      WebworkAnnotationBackend.sidecar,
    );
    expect(File(locator).existsSync(), isFalse);
  });
}
