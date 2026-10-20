/// woneprpd109 — the D13 §4.2 AND is three layers: global, folder, document.
///
/// The folder layer is D13 §9's `ai.folderEnabled`, keyed by storage location
/// and resolved longest-prefix on a path boundary — the `collaboration`
/// group's rule, by decision, and now literally the same function. It narrows
/// only: a folder rule saying `true` never switches AI on past the global
/// switch or a document's own opt-out.
library;

import 'package:test/test.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

const _repo = 'github:o/r';
const _team = 'github:o/r/team';

final _docOn = WebworkPreferences.empty;
final _docOff = WebworkPreferences.fromMap(const {
  'ai': {'enabled': false},
});

void main() {
  group('woneprpd109 the folder layer', () {
    test('D109-01: a folder rule turns AI off with both other layers on, and '
        'is reported as its own cause [0930]', () {
      const settings = WebworkAiSettings(folderEnabled: {_team: false});
      final state = webworkAiSwitchFor(
          settings: settings, folder: _team, preferences: _docOn);
      expect(state, WebworkAiSwitch.offByFolder);
      expect(state.reason, 'AI is switched off for this folder in settings.');
      expect(
          webworkAiSwitchFor(
              settings: settings, folder: 'github:o/r/other', preferences: _docOn),
          WebworkAiSwitch.on,
          reason: 'a folder no rule covers is allowed');
    });

    test('D109-02: narrowing only — a folder rule saying true switches '
        'nothing on [0930]', () {
      expect(
          webworkAiSwitchFor(
              settings: const WebworkAiSettings(
                  enabled: false, folderEnabled: {_team: true}),
              folder: _team,
              preferences: _docOn),
          WebworkAiSwitch.offBySettings);
      expect(
          webworkAiSwitchFor(
              settings: const WebworkAiSettings(folderEnabled: {_team: true}),
              folder: _team,
              preferences: _docOff),
          WebworkAiSwitch.offByDocument,
          reason: 'a document from anyone\'s repository keeps its own opt-out');
    });

    test('D109-03: the longest covering location wins [0930]', () {
      const settings =
          WebworkAiSettings(folderEnabled: {_repo: false, _team: true});
      expect(settings.enabledForFolder('github:o/r/team/specs'), isTrue);
      expect(settings.enabledForFolder('github:o/r/other'), isFalse);
      expect(settings.enabledForFolder(_repo), isFalse);
    });

    test('D109-04: a rule covers a folder on a path boundary only [0930]', () {
      const settings = WebworkAiSettings(folderEnabled: {_team: false});
      expect(settings.enabledForFolder('github:o/r/teammates'), isTrue,
          reason: '"team" is not an ancestor of "teammates"');
      expect(tomLocationCovers('github:', 'github:o/r'), isTrue);
      expect(tomLocationCovers('/docs/', '/docs/a'), isTrue);
      expect(tomLocationCovers('/docs', '/docsx'), isFalse);
    });

    test('D109-05: the rules round-trip, and a malformed one is refused '
        '[0930]', () {
      const settings =
          WebworkAiSettings(folderEnabled: {_team: false, _repo: true});
      expect(WebworkAiSettings.decode(settings.encode()), settings);
      expect(const WebworkAiSettings().encode(), '',
          reason: 'no rules writes nothing');
      expect(
          () => WebworkAiSettings.decode('folderEnabled:\n  x: maybe\n'),
          throwsA(isA<WebworkFormatException>()));
      expect(() => WebworkAiSettings.decode('folderEnabled: [a]\n'),
          throwsA(isA<WebworkFormatException>()));
    });

    test('D109-06: the collaboration group resolves on the same boundary '
        '[0930]', () {
      final collab = WebworkCollaborationSettings(
        backends: {_team: WebworkAnnotationBackend.sidecar},
      );
      expect(collab.backendFor('github:o/r/team/specs'),
          WebworkAnnotationBackend.sidecar);
      expect(collab.backendFor('github:o/r/teammates'), isNull,
          reason: 'a plain startsWith used to answer sidecar here');
    });
  });
}
