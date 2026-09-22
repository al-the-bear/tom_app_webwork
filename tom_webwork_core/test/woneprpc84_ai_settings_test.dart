/// woneprpc84 — the D3 §1.2 `ai` group.
///
/// The group exists because its one wave-1 key cannot be a free-text field.
/// `hostedWorkspace` names a VS Code window's reported workspace identity, and
/// that value is not derivable from anything a user can see: this workspace's
/// folder is `tom_agent_container` and it answers `webwork`. So the group's job
/// is to hold a value the *settings UI* discovered, and its contract has to
/// survive that value going stale — the editor is frequently closed when
/// settings are edited.
library;

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

void main() {
  group('woneprpc84 the ai settings group', () {
    test('C84-1: an absent group and an unpinned group are the same thing', () {
      // "States nothing" and "states the defaults" must not diverge, or a
      // machine that never opened the panel behaves differently from one that
      // opened it and changed nothing.
      expect(WebworkAiSettings.decode(null), WebworkAiSettings.defaults);
      expect(WebworkAiSettings.decode(''), WebworkAiSettings.defaults);
      expect(WebworkAiSettings.decode('   \n'), WebworkAiSettings.defaults);
      expect(WebworkAiSettings.defaults.hostedWorkspace, isNull);
    });

    test('C84-2: a pin round-trips through the fragment', () {
      const settings = WebworkAiSettings(hostedWorkspace: 'webwork');
      final fragment = settings.encode();
      expect(fragment, contains('webwork'));
      expect(WebworkAiSettings.decode(fragment), settings);
    });

    test('C84-3: an unpinned group encodes to nothing at all', () {
      // Not `hostedWorkspace: null`. An empty fragment is what the store reads
      // back as "the group states nothing", so writing a null key would make
      // the round trip depend on the encoder emitting a key the decoder then
      // has to special-case.
      expect(WebworkAiSettings.defaults.encode(), isEmpty);
      expect(WebworkAiSettings.defaults.toMap(), isEmpty);
    });

    test('C84-4: a blank pin is unpinned, not a workspace named ""', () {
      // A field cleared in the UI and a field never set must reach the
      // transport as the same instruction.
      expect(
        WebworkAiSettings.decode('hostedWorkspace: ""').hostedWorkspace,
        isNull,
      );
      expect(
        WebworkAiSettings.decode('hostedWorkspace: "   "').hostedWorkspace,
        isNull,
      );
      expect(
        WebworkAiSettings.decode('hostedWorkspace: null').hostedWorkspace,
        isNull,
      );
    });

    test('C84-5: surrounding whitespace is stripped from a pin', () {
      expect(
        WebworkAiSettings.decode('hostedWorkspace: "  webwork  "')
            .hostedWorkspace,
        'webwork',
      );
    });

    test('C84-6: an unknown key is refused rather than ignored', () {
      // The same rule the other fragment groups keep: a typo must not read as
      // a default, because the user believes they set something.
      expect(
        () => WebworkAiSettings.decode('hostedWorksapce: webwork'),
        throwsA(isA<WebworkFormatException>()),
      );
    });

    test('C84-7: a non-mapping fragment and a non-string pin are refused', () {
      expect(
        () => WebworkAiSettings.decode('- a\n- b'),
        throwsA(isA<WebworkFormatException>()),
      );
      expect(
        () => WebworkAiSettings.decode('hostedWorkspace: 42'),
        throwsA(isA<WebworkFormatException>()),
      );
    });

    test('C84-8: copyWith can UNPIN, which `??` could not express', () {
      // The sentinel earns its place here: null is a meaningful value, so
      // "unpin" and "leave it alone" are different requests.
      const pinned = WebworkAiSettings(hostedWorkspace: 'webwork');
      expect(pinned.copyWith().hostedWorkspace, 'webwork');
      expect(pinned.copyWith(hostedWorkspace: 'other').hostedWorkspace, 'other');
      expect(pinned.copyWith(hostedWorkspace: null).hostedWorkspace, isNull);
    });

    test('C84-9: a candidate carries its port, because identities collide', () {
      // Two windows on one workspace answer identically (D13 §2.3), so the
      // port is what makes two rows distinguishable in a picker.
      const a = WebworkAiWorkspaceCandidate(identity: 'webwork', port: 19900);
      const b = WebworkAiWorkspaceCandidate(identity: 'webwork', port: 19901);
      expect(a, isNot(b));
      expect(a, const WebworkAiWorkspaceCandidate(
        identity: 'webwork',
        port: 19900,
      ));
    });
  });
}
