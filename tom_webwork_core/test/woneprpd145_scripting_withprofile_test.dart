/// woneprpd145 — a stored `scripting` set holds exactly what it withholds.
///
/// `withProfile` reduces a narrowing against the built-in defaults before it
/// is stored, so what a settings file says is what the layer does: a `true`
/// withholds nothing, a capability a profile lacks cannot be withheld further,
/// and a timeout at or above the default shortens nothing.
library;

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

void main() {
  test('WONEPRPD145-1: only real narrowing is stored', () {
    final set = ScriptingPermissionSet.empty.withProfile(
      ScriptProfile.agent,
      const WebworkScriptPermissionsNarrowing(
        dcliBridges: false, // the agent profile has none to withhold
        agentsApi: true, // true withholds nothing
        allowSave: false, // nothing to withhold either
        timeout: Duration(seconds: 5), // shorter than the 10 s default
      ),
    );
    expect(
      set.forProfile(ScriptProfile.agent),
      const WebworkScriptPermissionsNarrowing(timeout: Duration(seconds: 5)),
    );
    expect(set.encode(), contains('timeoutMs: 5000'));
    expect(set.encode(), isNot(contains('agentsApi')));
  });

  test('WONEPRPD145-2: a profile that withholds nothing is dropped', () {
    final set = ScriptingPermissionSet.empty
        .withProfile(
          ScriptProfile.full,
          const WebworkScriptPermissionsNarrowing(dcliBridges: false),
        )
        .withProfile(
          ScriptProfile.full,
          const WebworkScriptPermissionsNarrowing(timeout: Duration(minutes: 5)),
        );
    expect(
      set.isEmpty,
      isTrue,
      reason: 'a timeout above the default shortens nothing',
    );
    expect(set, ScriptingPermissionSet.empty);
  });

  test('WONEPRPD145-3: the stored set resolves as the section shows it', () {
    final set = ScriptingPermissionSet.empty.withProfile(
      ScriptProfile.full,
      const WebworkScriptPermissionsNarrowing(
        dcliBridges: false,
        timeout: Duration(seconds: 12),
      ),
    );
    final resolution = webworkResolveScriptPermissions(
      profile: ScriptProfile.full,
      settings: set,
    );
    expect(resolution.ceiling.dcliBridges, isFalse);
    expect(resolution.ceiling.agentsApi, isTrue);
    expect(resolution.ceiling.timeout, const Duration(seconds: 12));
    expect(
      ScriptingPermissionSet.decode(set.encode()),
      set,
      reason: 'and it round-trips through the settings fragment',
    );
  });
}
