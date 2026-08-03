/// Where D3 §1.2 settings groups **bind** to the settings container.
///
/// One extension member per group, each of them two lines over
/// [WebworkKdbxSettingsStore.readFragment] / `writeFragment`. That shape is the
/// seam-S23 claim made structural: adding a group is adding a member here (or a
/// consumer of your own elsewhere), never an edit to the store — which is why
/// the store carries no group name, no group enum and no validation table.
///
/// The group's *meaning* is not here either. [WebworkSyncSettings] is plain
/// Dart with no `kdbx` import, so a plaintext-only build reads and writes the
/// same settings from the same fragment without linking this file at all. All
/// this adds is where the fragment is parked.
library;

import '../collaboration/collaboration_settings.dart';
import '../sync/sync_settings.dart';
import 'kdbx_settings_store.dart';

extension WebworkSettingsGroups on WebworkKdbxSettingsStore {
  /// The D3 §1.2 `sync` group (D28 §11). An absent group is the defaults —
  /// settings are advisory, and "states nothing" must behave exactly like
  /// "states the defaults".
  WebworkSyncSettings get syncSettings => WebworkSyncSettings.decode(
        readFragment(WebworkSyncSettings.groupName),
        location: 'settings.${WebworkSyncSettings.groupName}',
      );

  /// Replaces the `sync` group. An all-defaults value encodes to the empty
  /// fragment, which the store stores as *no entry* — so the defaults have one
  /// on-disk representation rather than two.
  set syncSettings(WebworkSyncSettings settings) =>
      writeFragment(WebworkSyncSettings.groupName, settings.encode());

  /// The D3 §1.2 `collaboration` group (D11 §4.2) — which container form a
  /// folder's collaboration file takes when one is first created.
  WebworkCollaborationSettings get collaborationSettings =>
      WebworkCollaborationSettings.decode(
        readFragment(WebworkCollaborationSettings.groupName),
        location: 'settings.${WebworkCollaborationSettings.groupName}',
      );

  set collaborationSettings(WebworkCollaborationSettings settings) =>
      writeFragment(WebworkCollaborationSettings.groupName, settings.encode());
}
