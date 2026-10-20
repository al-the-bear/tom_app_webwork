/// Where D3 §1.2 settings groups **bind** to the settings container.
///
/// One member (or get/set pair) per group, each of them two lines over
/// [WebworkKdbxSettingsStore.readFragment] / `writeFragment`, or a two-line
/// hand-off to the group's own consumer class. That shape is the seam-S23 claim
/// made structural: adding a group is adding a member here (or a consumer of
/// your own elsewhere), never an edit to the store — which is why the store
/// carries no group name, no group enum and no validation table.
///
/// This file is therefore **the registry a reader looks at**, and the store is
/// not. The distinction matters: a list of groups has to exist somewhere or
/// nobody can find them, and the seam's claim is only that the *store* is not
/// that place. A group that skips this file entirely and is used through its
/// own consumer — `tokens`, `keys`, `locations` — is equally legitimate, which
/// is why the three of them appear below as accessors returning their consumer
/// rather than as fragment pairs.
///
/// The group's *meaning* is not here either. [WebworkSyncSettings] is plain
/// Dart with no `kdbx` import, so a plaintext-only build reads and writes the
/// same settings from the same fragment without linking this file at all. All
/// this adds is where the fragment is parked.
library;

import '../collaboration/collaboration_settings.dart';
import '../settings/scripting_settings.dart';
import '../settings/agent_tool_settings.dart';
import '../settings/ai_settings.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import '../settings/publishing_settings.dart';
import '../settings/roaming_preferences.dart';
import '../sync/sync_settings.dart';
import 'kdbx_identity_store.dart';
import 'kdbx_key_store.dart';
import 'kdbx_location_store.dart';
import 'kdbx_settings_store.dart';
import 'kdbx_token_store.dart';

extension WebworkSettingsGroups on WebworkKdbxSettingsStore {
  /// The D3 §1.2 `tokens` group (§1.3 secrets).
  WebworkKdbxTokenStore get tokenStore => WebworkKdbxTokenStore(this);

  /// The D3 §1.2 `keys` group — P8's default keys and per-file overrides.
  ///
  /// Built without a key-file backend, so material naming a key file comes back
  /// unresolved. A caller that wants the bytes constructs
  /// [WebworkKdbxKeyStore] with its own storage.
  WebworkKdbxKeyStore get keyStore => WebworkKdbxKeyStore(this);

  /// The D3 §1.2 `locations` group — the registered storage locations.
  WebworkKdbxLocationStore get locationStore => WebworkKdbxLocationStore(this);

  /// The D3 §1.2 `identity` group — who authored content is attributed to.
  TomIdentity get identity => WebworkKdbxIdentityStore(this).read();

  set identity(TomIdentity value) =>
      WebworkKdbxIdentityStore(this).write(value);

  /// The D3 §1.2 `ai` group (D13 §9) — which AI backend this machine uses.
  WebworkAiSettings get aiSettings => WebworkAiSettings.decode(
        readFragment(WebworkAiSettings.groupName),
        location: 'settings.${WebworkAiSettings.groupName}',
      );

  set aiSettings(WebworkAiSettings settings) =>
      writeFragment(WebworkAiSettings.groupName, settings.encode());

  /// The D35 §10 `agentTools` group — a tool-driven script run's budgets.
  /// Carries no consent: `allowScriptExecution` is per invocation, and a
  /// fragment holding it is refused.
  WebworkAgentToolSettings get agentToolSettings =>
      WebworkAgentToolSettings.decode(
        readFragment(WebworkAgentToolSettings.groupName),
        location: 'settings.${WebworkAgentToolSettings.groupName}',
      );

  set agentToolSettings(WebworkAgentToolSettings settings) =>
      writeFragment(WebworkAgentToolSettings.groupName, settings.encode());

  /// The D3 §1.2 roaming `preferences` group — the choices that follow the
  /// user between devices.
  WebworkRoamingPreferences get roamingPreferences =>
      WebworkRoamingPreferences.decode(
        readFragment(WebworkRoamingPreferences.groupName),
        location: 'settings.${WebworkRoamingPreferences.groupName}',
      );

  set roamingPreferences(WebworkRoamingPreferences preferences) =>
      writeFragment(WebworkRoamingPreferences.groupName, preferences.encode());

  /// The D3 §1.2 `scripting` group (D32 §4.3.2) — the settings-layer ceiling
  /// a document may narrow further, never widen.
  ScriptingPermissionSet get scriptingSettings => ScriptingPermissionSet.decode(
        readFragment(ScriptingPermissionSet.groupName),
        location: 'settings.${ScriptingPermissionSet.groupName}',
      );

  set scriptingSettings(ScriptingPermissionSet permissions) =>
      writeFragment(ScriptingPermissionSet.groupName, permissions.encode());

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

  /// The D3 §1.2 `publishing` group (D29 §9.3) — which iframe hosts a
  /// `web_embed` may show. Absent is [WebworkPublishingSettings.defaults].
  WebworkPublishingSettings get publishingSettings =>
      WebworkPublishingSettings.decode(
        readFragment(WebworkPublishingSettings.groupName),
        location: 'settings.${WebworkPublishingSettings.groupName}',
      );

  set publishingSettings(WebworkPublishingSettings settings) =>
      writeFragment(WebworkPublishingSettings.groupName, settings.encode());
}
